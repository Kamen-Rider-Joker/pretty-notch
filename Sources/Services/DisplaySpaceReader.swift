import Darwin
import Foundation

/// One instance per screen configuration, confined to the Space timer's serial queue.
final class DisplaySpaceReader {
    enum Update: Equatable, Sendable {
        case unavailable
        case baseline([UInt64])
        case unchanged
        case changed([UInt64], [UInt64])
    }

    private let copyDisplays: () -> Unmanaged<CFArray>?
    private let currentSpace: ((String) -> UInt64)?
    private var identifiers: [String] = []
    private var last: [UInt64]?

    init(copyDisplays: @escaping () -> Unmanaged<CFArray>?, currentSpace: ((String) -> UInt64)?) {
        self.copyDisplays = copyDisplays
        self.currentSpace = currentSpace
    }

    /// Only deliver changes, initial state and failures to the main thread.
    /// The timer coalesces overdue ticks instead of building a backlog of reads.
    func startPolling(
        on queue: DispatchQueue,
        deliver: @escaping @MainActor (Update) -> Void
    ) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(500), leeway: .milliseconds(150))
        timer.setEventHandler { [self] in
            let update = autoreleasepool { poll() }
            guard update != .unchanged else { return }
            DispatchQueue.main.async { deliver(update) }
        }
        timer.resume()
        return timer
    }

    func poll() -> Update {
        guard let spaces = readCurrentSpaces() ?? refreshDisplays() else { return .unavailable }
        guard last != spaces else { return .unchanged }
        defer { last = spaces }
        guard let last else { return .baseline(spaces) }
        return .changed(last, spaces)
    }

    private func readCurrentSpaces() -> [UInt64]? {
        guard let currentSpace, !identifiers.isEmpty else { return nil }
        var spaces: [UInt64] = []
        spaces.reserveCapacity(identifiers.count)
        for identifier in identifiers {
            let space = currentSpace(identifier)
            // A display may have detached before AppKit notifies the monitor.
            guard space != 0 else { return nil }
            spaces.append(space)
        }
        return spaces
    }

    private func refreshDisplays() -> [UInt64]? {
        identifiers.removeAll()
        // The dynamically loaded Copy function returns a +1 array. Transfer it
        // to ARC even if the cast fails. Never keep the full Space tree alive.
        guard let rows = copyDisplays()?.takeRetainedValue() as? [[String: Any]], !rows.isEmpty else {
            return nil
        }

        var displays: [(id: String, space: UInt64)] = []
        for row in rows {
            guard let space = row["Current Space"] as? [String: Any],
                let id = space["ManagedSpaceID"] as? NSNumber, id.uint64Value != 0
            else { return nil }
            displays.append((row["Display Identifier"] as? String ?? "", id.uint64Value))
        }
        // An older system may supply valid Spaces without usable display IDs.
        // Keep comparing full snapshots in that case.
        let keys = displays.map(\.id)
        if !keys.contains(""), Set(keys).count == keys.count {
            displays.sort { $0.id < $1.id }
            identifiers = displays.map(\.id)
        }
        return displays.map(\.space)
    }

    // Resolve symbols only once, including across wake and display changes.
    private typealias Connection = @convention(c) () -> UInt32
    private typealias CopyDisplays = @convention(c) (UInt32) -> Unmanaged<CFArray>?
    private typealias CurrentSpace = @convention(c) (UInt32, CFString) -> UInt64

    static let makeSystemReader: (() -> DisplaySpaceReader)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
            let connectionSymbol = dlsym(handle, "CGSMainConnectionID"),
            let copySymbol = dlsym(handle, "CGSCopyManagedDisplaySpaces")
        else { return nil }
        let connection = unsafeBitCast(connectionSymbol, to: Connection.self)
        let copy = unsafeBitCast(copySymbol, to: CopyDisplays.self)
        var lookup: ((String) -> UInt64)?
        if let symbol = dlsym(handle, "SLSManagedDisplayGetCurrentSpace") {
            let current = unsafeBitCast(symbol, to: CurrentSpace.self)
            lookup = { current(connection(), $0 as CFString) }
        }
        return { DisplaySpaceReader(copyDisplays: { copy(connection()) }, currentSpace: lookup) }
    }()
}
