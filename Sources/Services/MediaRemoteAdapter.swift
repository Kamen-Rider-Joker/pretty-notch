import Foundation

/// Runs the bundled MediaRemoteAdapter through /usr/bin/perl.
///
/// macOS 15.4 stopped serving MediaRemote to ordinary apps. Perl is entitled by
/// the system to load the private framework, so the adapter lets the app read the
/// real Now Playing session (including QQ Music) without Accessibility or
/// Automation access. The helper is only a resource: it is never linked into the app.
enum MediaRemoteAdapter {
    struct Snapshot: Sendable {
        let title: String
        let artist: String
        let album: String
        let bundleIdentifier: String
        let duration: Double
        let elapsed: Double
        let playbackRate: Double
        let isPlaying: Bool
        let timestamp: Date

        /// Cache key for the artwork, tint, lyrics and the SwiftUI identity.
        ///
        /// Built from what the user sees rather than MediaRemote's
        /// `contentItemIdentifier`: QQ Music mints a fresh identifier every time
        /// it re-announces the same now-playing item, and keying on it dropped
        /// every cached derivative. The card blinked back to its placeholder
        /// cover with a different accent tint, then fetched the artwork again.
        var identity: String {
            Self.identity(
                bundleIdentifier: bundleIdentifier,
                title: title,
                artist: artist,
                album: album
            )
        }

        static func identity(
            bundleIdentifier: String,
            title: String,
            artist: String,
            album: String
        ) -> String {
            [bundleIdentifier, title, artist, album].joined(separator: "|")
        }
    }

    struct Artwork: Sendable {
        let trackID: String
        let data: Data
    }

    struct Paths: Sendable {
        let script: URL
        let framework: URL
    }

    private static let lock = NSLock()
    private static var cachedPaths: Paths?
    private static var prepareFailed = false

    /// Returns the current Now Playing snapshot, or nil when nothing is playing.
    static func fetch() -> Snapshot? {
        guard let paths = prepare() else { return nil }
        guard let data = run(paths, arguments: ["get", "--no-artwork"]) else { return nil }
        guard data.count > 2,
            let object = try? JSONSerialization.jsonObject(with: data),
            let info = object as? [String: Any]
        else { return nil }
        return parse(info)
    }

    /// Fetches one cover on demand. The streaming helper deliberately runs with
    /// `--no-artwork` so playback changes stay tiny; this read is only done once
    /// per track and the decoded image is cached by the caller.
    static func fetchArtwork() -> Artwork? {
        guard let paths = prepare() else { return nil }
        guard let data = run(paths, arguments: ["get"]), data.count > 2,
            let object = try? JSONSerialization.jsonObject(with: data),
            let info = object as? [String: Any]
        else { return nil }

        let title = string(info["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let artist = string(info["artist"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let album = string(info["album"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleID = string(info["bundleIdentifier"])
        let trackID = Snapshot.identity(
            bundleIdentifier: bundleID,
            title: title,
            artist: artist,
            album: album
        )
        let encoded = string(info["artworkData"])
        guard !trackID.isEmpty, !encoded.isEmpty,
            let imageData = Data(base64Encoded: encoded)
        else { return nil }

        return Artwork(trackID: trackID, data: imageData)
    }

    /// Sends a MediaRemote command (0 play, 1 pause, 4 next, 5 previous).
    @discardableResult
    static func send(_ command: UInt32) -> Bool {
        guard let paths = prepare() else { return false }
        guard let data = run(paths, arguments: ["send", String(command)]),
            let output = String(data: data, encoding: .utf8)
        else { return false }
        return !output.lowercased().contains("error")
    }

    // MARK: - Process

    static func prepareForStream() -> Paths? {
        prepare()
    }

    private static func prepare() -> Paths? {
        lock.lock()
        defer { lock.unlock() }
        if let cachedPaths { return cachedPaths }
        if prepareFailed { return nil }

        guard
            let script = Bundle.main.url(
                forResource: "mediaremote-adapter",
                withExtension: "pl"
            ),
            let binary = Bundle.main.url(
                forResource: "MediaRemoteAdapter",
                withExtension: "bin"
            )
        else {
            prepareFailed = true
            return nil
        }

        do {
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let framework =
                support
                .appendingPathComponent("PrettyNotch", isDirectory: true)
                .appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true)
            try FileManager.default.createDirectory(
                at: framework,
                withIntermediateDirectories: true
            )
            let installedBinary = framework.appendingPathComponent("MediaRemoteAdapter")
            let sourceSize = (try? binary.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let installedSize =
                (try? installedBinary.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
            if installedSize != sourceSize {
                try? FileManager.default.removeItem(at: installedBinary)
                try FileManager.default.copyItem(at: binary, to: installedBinary)
            }

            let paths = Paths(script: script, framework: framework)
            cachedPaths = paths
            return paths
        } catch {
            prepareFailed = true
            return nil
        }
    }

    private static func run(_ paths: Paths, arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [paths.script.path, paths.framework.path] + arguments

        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = Pipe()

        do {
            try process.run()
        } catch {
            return nil
        }

        let watchdog = DispatchWorkItem {
            if process.isRunning {
                process.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2, execute: watchdog)

        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()

        guard process.terminationStatus == 0 else { return nil }
        return data
    }

    // MARK: - Payload

    static func snapshot(from info: [String: Any]) -> Snapshot? {
        parse(info)
    }

    private static func parse(_ info: [String: Any]) -> Snapshot? {
        let title = string(info["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let artist = string(info["artist"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let album = string(info["album"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleID = string(info["bundleIdentifier"])
        let duration = max(0, number(info["duration"]) ?? 0)
        let elapsed = max(0, number(info["elapsedTime"]) ?? 0)
        let playingFlag = bool(info["playing"]) ?? false
        let playbackRate = max(0, number(info["playbackRate"]) ?? (playingFlag ? 1 : 0))
        let isPlaying = bool(info["playing"]) ?? (playbackRate > 0)
        let timestamp = date(info["timestamp"]) ?? Date()

        return Snapshot(
            title: title,
            artist: artist,
            album: album,
            bundleIdentifier: bundleID,
            duration: duration,
            elapsed: elapsed,
            playbackRate: playbackRate,
            isPlaying: isPlaying,
            timestamp: timestamp
        )
    }

    private static func string(_ raw: Any?) -> String {
        if let value = raw as? String { return value }
        if let value = raw as? NSString { return value as String }
        return ""
    }

    private static func number(_ raw: Any?) -> Double? {
        if let value = raw as? NSNumber { return value.doubleValue }
        if let value = raw as? Double { return value }
        if let value = raw as? Int { return Double(value) }
        return nil
    }

    private static func bool(_ raw: Any?) -> Bool? {
        if let value = raw as? NSNumber { return value.boolValue }
        if let value = raw as? Bool { return value }
        return nil
    }

    private static func date(_ raw: Any?) -> Date? {
        guard let text = raw as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}
