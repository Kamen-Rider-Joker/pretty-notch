import AppKit
import Foundation

/// Opt-in, on-device log of the menu bar and island decisions.
///
/// Off by default and never uploaded. It exists so a timing problem that only
/// shows up in real use — the island staying collapsed on a roomy desktop, a
/// cover flicker, a panel that never springs back — can be reproduced and read
/// back as a list of triggers, measurements and window moves. Every line is
/// stamped with the wall clock (matching what the user remembers) and with the
/// seconds since launch, which is what makes the gaps between two events
/// measurable.
@MainActor
enum Diagnostics {
    static var fileURL: URL {
        let library =
            FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library", isDirectory: true)
        return
            library
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("PrettyNotch", isDirectory: true)
            .appendingPathComponent("diagnostics.log", isDirectory: false)
    }

    private(set) static var isEnabled = false

    private static let launchUptime = ProcessInfo.processInfo.systemUptime
    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    /// A session that runs into the megabytes is a session nobody will read; the
    /// previous file is kept as .1 so the newest run is always complete.
    private static let maximumBytes: UInt64 = 2 * 1024 * 1024

    private static var handle: FileHandle?

    // MARK: - Lifecycle

    static func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled

        if enabled {
            open()
        } else {
            record("session", "logging stopped")
            try? handle?.close()
            handle = nil
        }
    }

    private static func open() {
        let url = fileURL
        let manager = FileManager.default
        try? manager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        rotateIfNeeded()

        if !manager.fileExists(atPath: url.path) {
            manager.createFile(atPath: url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: url)
        try? handle?.seekToEnd()

        record("session", "logging started")
        record("session", environment())
    }

    private static func rotateIfNeeded() {
        let url = fileURL
        guard
            let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64,
            size > maximumBytes
        else { return }

        let archive = url.deletingPathExtension().appendingPathExtension("1.log")
        try? FileManager.default.removeItem(at: archive)
        try? FileManager.default.moveItem(at: url, to: archive)
    }

    /// Everything that is expensive to reconstruct later: the geometry the verdict
    /// is compared against, and the settings that change it.
    private static func environment() -> String {
        let layout = NotchLayout.current()
        let screen = layout.screenFrame
        let island = layout.visibleScreenRect(expanded: false)
        let version =
            Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let system = ProcessInfo.processInfo.operatingSystemVersionString

        return [
            "app=" + version + "(" + build + ")",
            "macOS=" + system,
            "screen=" + points(screen.width) + "x" + points(screen.height),
            "notch=" + points(layout.notchWidth) + "x" + points(layout.notchHeight),
            "island=" + points(island.width) + "x" + points(island.height),
            "islandX=" + points(island.minX) + "…" + points(island.maxX),
            "collapsedWindow=" + points(layout.collapsedWindowSize.width),
            "crowdedWindow=" + points(layout.crowdedWindowSize.width),
            "expandedWindow=" + points(layout.expandedWindowSize(showingNowPlaying: true).width),
            "accessibility=" + String(AXIsProcessTrusted()),
            "displays=" + String(NSScreen.screens.count),
        ].joined(separator: " ")
    }

    // MARK: - Writing

    static func record(_ category: String, _ message: @autoclosure () -> String) {
        guard isEnabled, let handle else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - launchUptime
        let line = String(
            format: "%@ %8.2f [%@] %@\n",
            stamp.string(from: Date()),
            max(0, elapsed),
            category,
            message()
        )
        guard let data = line.data(using: .utf8) else { return }
        try? handle.write(contentsOf: data)
    }

    static func revealInFinder() {
        let url = fileURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
        }
    }

    static func points(_ value: CGFloat) -> String {
        String(format: "%.0f", value)
    }

    static func points(_ value: CGFloat?) -> String {
        value.map(points) ?? "nil"
    }
}
