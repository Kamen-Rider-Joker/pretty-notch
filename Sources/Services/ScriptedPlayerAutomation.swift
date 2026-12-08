import AppKit

/// A supported player that can be queried through Apple Events.
struct ScriptedPlayer: Equatable {
    enum Kind: String {
        case music
        case spotify
        case quickTime
    }

    let bundleID: String
    let displayName: String
    let kind: Kind

    static let supported: [ScriptedPlayer] = [
        ScriptedPlayer(bundleID: "com.apple.Music", displayName: "Music", kind: .music),
        ScriptedPlayer(bundleID: "com.spotify.client", displayName: "Spotify", kind: .spotify),
        ScriptedPlayer(bundleID: "com.apple.QuickTimePlayerX", displayName: "QuickTime", kind: .quickTime),
    ]

    static func running() -> [ScriptedPlayer] {
        let runningBundleIDs = Set(
            NSWorkspace.shared.runningApplications
                .filter { !$0.isTerminated }
                .compactMap { $0.bundleIdentifier }
        )
        return supported.filter { runningBundleIDs.contains($0.bundleID) }
    }

    static func player(for bundleID: String?) -> ScriptedPlayer? {
        guard let bundleID else { return nil }
        return supported.first { $0.bundleID == bundleID }
    }
}

/// A lightly typed result from an AppleScript player query.
struct ScriptedTrack {
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let elapsed: TimeInterval
    let isPlaying: Bool
    let player: ScriptedPlayer
}

enum ScriptedPlaybackCommand {
    case play
    case pause
    case next
    case previous
}

/// Runs Apple Events on a single serial queue.
///
/// MediaRemote is restricted to Apple-signed host processes on macOS 15.4 and
/// later. This fallback uses public automation APIs for the three players most
/// people use with a notch utility. AppleScript instances are reused, and all
/// execution is serialized on one queue, which is required for thread safety.
///
/// The class is marked `@unchecked Sendable` because ownership is confined to
/// `NowPlayingService.automationQueue`; no other executor touches its state.
final class ScriptedPlayerAutomation: @unchecked Sendable {
    private let separator = "\u{1E}"
    private var scripts: [String: NSAppleScript] = [:]
    private var commandScripts: [String: NSAppleScript] = [:]

    struct FetchResult {
        let track: ScriptedTrack?
        let permissionDenied: Bool
    }

    func fetch(from players: [ScriptedPlayer]) -> FetchResult {
        var pausedTrack: ScriptedTrack?
        var permissionDenied = false

        for player in players {
            let result = query(player)
            if result.permissionDenied {
                permissionDenied = true
                continue
            }
            guard let track = result.track else { continue }
            if track.isPlaying {
                return FetchResult(track: track, permissionDenied: permissionDenied)
            }
            if pausedTrack == nil {
                pausedTrack = track
            }
        }

        return FetchResult(track: pausedTrack, permissionDenied: permissionDenied)
    }

    @discardableResult
    func send(_ command: ScriptedPlaybackCommand, to player: ScriptedPlayer) -> Bool {
        guard let source = commandSource(command, for: player) else { return false }
        let key = "\(player.bundleID)-\(command)"
        let script: NSAppleScript

        if let cached = commandScripts[key] {
            script = cached
        } else if let compiled = NSAppleScript(source: source) {
            commandScripts[key] = compiled
            script = compiled
        } else {
            return false
        }

        var error: NSDictionary?
        _ = script.executeAndReturnError(&error)
        return error == nil
    }

    // MARK: - Query

    private struct QueryResult {
        let track: ScriptedTrack?
        let permissionDenied: Bool
    }

    private func query(_ player: ScriptedPlayer) -> QueryResult {
        guard let source = querySource(for: player) else {
            return QueryResult(track: nil, permissionDenied: false)
        }
        let script: NSAppleScript

        if let cached = scripts[player.bundleID] {
            script = cached
        } else if let compiled = NSAppleScript(source: source) {
            scripts[player.bundleID] = compiled
            script = compiled
        } else {
            return QueryResult(track: nil, permissionDenied: false)
        }

        var error: NSDictionary?
        let descriptor = script.executeAndReturnError(&error)

        if let error {
            let code = (error["NSAppleScriptErrorNumber"] as? NSNumber)?.intValue ?? 0
            let denied = code == -1743 || code == -1744
            return QueryResult(track: nil, permissionDenied: denied)
        }

        let output = descriptor.stringValue ?? ""
        return QueryResult(track: parse(output, player: player), permissionDenied: false)
    }

    private func parse(_ output: String, player: ScriptedPlayer) -> ScriptedTrack? {
        guard !output.isEmpty else { return nil }
        let parts = output.components(separatedBy: separator)
        guard parts.count >= 6 else { return nil }

        let state = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let artist = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
        let album = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = number(parts[4])
        let elapsed = min(number(parts[5]), max(0, duration > 0 ? duration : .greatestFiniteMagnitude))

        return ScriptedTrack(
            title: title,
            artist: artist,
            album: album,
            duration: max(0, duration),
            elapsed: max(0, elapsed),
            isPlaying: state == "playing",
            player: player
        )
    }

    private func number(_ string: String) -> Double {
        let normalized = string.replacingOccurrences(of: ",", with: ".")
        return Double(normalized) ?? 0
    }

    // MARK: - AppleScript sources

    private func querySource(for player: ScriptedPlayer) -> String? {
        switch player.kind {
        case .music:
            return """
                with timeout of 3 seconds
                    tell application "Music"
                        set stateText to (player state as text)
                        if stateText is "stopped" then return ""
                        try
                            set t to current track
                            set trackTitle to name of t
                            set trackArtist to artist of t
                            set trackAlbum to album of t
                            set trackDuration to duration of t
                            set trackPosition to player position
                            return stateText & (ASCII character 30) & trackTitle & (ASCII character 30) & trackArtist & (ASCII character 30) & trackAlbum & (ASCII character 30) & (trackDuration as text) & (ASCII character 30) & (trackPosition as text)
                        on error
                            return ""
                        end try
                    end tell
                end timeout
                """
        case .spotify:
            return """
                with timeout of 3 seconds
                    tell application "Spotify"
                        set stateText to (player state as text)
                        if stateText is "stopped" then return ""
                        try
                            set t to current track
                            set trackTitle to name of t
                            set trackArtist to artist of t
                            set trackAlbum to album of t
                            set trackDuration to (duration of t) / 1000
                            set trackPosition to player position
                            return stateText & (ASCII character 30) & trackTitle & (ASCII character 30) & trackArtist & (ASCII character 30) & trackAlbum & (ASCII character 30) & (trackDuration as text) & (ASCII character 30) & (trackPosition as text)
                        on error
                            return ""
                        end try
                    end tell
                end timeout
                """
        case .quickTime:
            return """
                with timeout of 3 seconds
                    tell application "QuickTime Player"
                        if (count of documents) is 0 then return ""
                        try
                            set d to front document
                            if playing of d then
                                set stateText to "playing"
                            else
                                set stateText to "paused"
                            end if
                            set trackTitle to name of d
                            set trackDuration to duration of d
                            set trackPosition to current time of d
                            return stateText & (ASCII character 30) & trackTitle & (ASCII character 30) & "" & (ASCII character 30) & "" & (ASCII character 30) & (trackDuration as text) & (ASCII character 30) & (trackPosition as text)
                        on error
                            return ""
                        end try
                    end tell
                end timeout
                """
        }
    }

    private func commandSource(_ command: ScriptedPlaybackCommand, for player: ScriptedPlayer) -> String? {
        switch player.kind {
        case .music:
            let action: String
            switch command {
            case .play: action = "play"
            case .pause: action = "pause"
            case .next: action = "next track"
            case .previous: action = "previous track"
            }
            return "tell application \"Music\" to \(action)"
        case .spotify:
            let action: String
            switch command {
            case .play: action = "play"
            case .pause: action = "pause"
            case .next: action = "next track"
            case .previous: action = "previous track"
            }
            return "tell application \"Spotify\" to \(action)"
        case .quickTime:
            switch command {
            case .play:
                return "tell application \"QuickTime Player\" to play front document"
            case .pause:
                return "tell application \"QuickTime Player\" to pause front document"
            case .next, .previous:
                return nil
            }
        }
    }

    // MARK: - Placeholder artwork tint

    /// Generates a stable, saturated hue so tracks without artwork still feel distinct.
    static func tint(for identity: String) -> NSColor {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in identity.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        let hue = CGFloat(hash % 360) / 360
        return NSColor(hue: hue, saturation: 0.58, brightness: 0.92, alpha: 1)
    }
}
