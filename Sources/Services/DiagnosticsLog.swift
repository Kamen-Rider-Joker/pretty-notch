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

    private static let writer = DiagnosticLogWriter(url: fileURL)

    static func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        if enabled {
            isEnabled = true
            record("session", "logging started")
            record("session", environment())
        } else {
            record("session", "logging stopped")
            isEnabled = false
            writer.close()
        }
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
        guard isEnabled else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - launchUptime
        let line = String(
            format: "%@ %8.2f [%@] %@\n",
            stamp.string(from: Date()),
            max(0, elapsed),
            category,
            message()
        )
        guard let data = line.data(using: .utf8) else { return }
        writer.append(data)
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

/// Writes and rotation are ordered on one queue. Only disabling logging or
/// terminating the app waits for already submitted writes.
final class DiagnosticLogWriter {
    private let queue = DispatchQueue(label: "com.prettynotch.diagnostics", qos: .utility)
    private let url: URL
    private let maximumBytes: UInt64
    private var handle: FileHandle?
    private var bytes: UInt64 = 0

    init(url: URL, maximumBytes: UInt64 = 2 * 1024 * 1024) {
        self.url = url
        self.maximumBytes = maximumBytes
    }

    func append(_ data: Data) {
        guard data.count <= maximumBytes else { return }
        queue.async { [self] in
            do {
                if handle == nil { try open() }
                if bytes + UInt64(data.count) > maximumBytes {
                    try handle?.close()
                    handle = nil
                    let archive = url.deletingPathExtension().appendingPathExtension("1.log")
                    let manager = FileManager.default
                    if manager.fileExists(atPath: archive.path) {
                        try manager.removeItem(at: archive)
                    }
                    try manager.moveItem(at: url, to: archive)
                    try open()
                }
                try handle?.write(contentsOf: data)
                bytes += UInt64(data.count)
            } catch {
                try? handle?.close()
                handle = nil
            }
        }
    }

    private func open() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !manager.fileExists(atPath: url.path) {
            manager.createFile(atPath: url.path, contents: nil)
        }
        let file = try FileHandle(forWritingTo: url)
        bytes = try file.seekToEnd()
        handle = file
    }

    func close() {
        queue.sync {
            try? handle?.close()
            handle = nil
        }
    }
}
