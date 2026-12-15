#if DEBUG
import AppKit

/// Development-only fixtures and snapshot automation.
///
/// None of this code is compiled into Release builds; it exists so the transparent
/// panel can be reviewed without screen-recording permissions.
enum DebugSupport {
    static var snapshotPath: String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--snapshot"),
            arguments.indices.contains(index + 1)
        else { return nil }
        return arguments[index + 1]
    }

    static var settingsSnapshotPath: String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--snapshot-settings"),
            arguments.indices.contains(index + 1)
        else { return nil }
        return arguments[index + 1]
    }

    static var wantsExpandedSnapshot: Bool {
        CommandLine.arguments.contains("--expanded")
    }

    static var wantsPeekSnapshot: Bool {
        CommandLine.arguments.contains("--peek")
    }

    static var wantsDemoTrack: Bool {
        CommandLine.arguments.contains("--demo-track")
    }

    /// Feeds the collapsed wing a running turn, so the AI badge can be judged
    /// without waiting for a real tool to start.
    static var wantsAgentDemo: Bool {
        CommandLine.arguments.contains("--agent-demo")
    }

    /// Holds the AI announcement tab open for a snapshot.
    static var wantsAgentPeek: Bool {
        CommandLine.arguments.contains("--peek-agent")
    }

    /// Points the agent watcher at a scratch home, so the transcript reader can be
    /// driven end to end without touching the real one.
    static var agentHome: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--agent-home"),
            arguments.indices.contains(index + 1)
        else { return nil }
        return URL(fileURLWithPath: arguments[index + 1])
    }

    /// Three turns at once, so the right wing's rotation can be watched.
    static var wantsAgentDemoMulti: Bool {
        CommandLine.arguments.contains("--agent-demo-multi")
    }

    static var wantsNoNowPlaying: Bool {
        CommandLine.arguments.contains("--no-now-playing")
    }

    static var shouldQuitAfterSnapshot: Bool {
        CommandLine.arguments.contains("--quit-after-snapshot")
    }

    /// Prints one line per menu-bar crowding probe so the polling cadence and
    /// its suspension across display sleep can be checked from the console.
    static var wantsTickLog: Bool {
        CommandLine.arguments.contains("--log-ticks")
    }

    /// Replays the display sleep/wake notifications in-process, so the suspend
    /// path can be verified without blanking the user's screen.
    static var wantsSleepCycle: Bool {
        CommandLine.arguments.contains("--sleep-cycle")
    }

    /// Exercises the new-song announcement: the same song under a different
    /// identity must stay quiet, a genuinely different title must peek.
    static var wantsPeekTest: Bool {
        CommandLine.arguments.contains("--peek-test")
    }

    /// Prints every published track with its identity, so identity churn from
    /// the real players can be observed instead of guessed at.
    static var wantsTrackLog: Bool {
        CommandLine.arguments.contains("--log-tracks")
    }

    /// Renders the metric numbers as a seven-segment readout, so the face can be
    /// judged in place before it turns into a setting.
    static var wantsSegmentDigits: Bool {
        CommandLine.arguments.contains("--segment-digits")
    }

    /// The demo track under another id, which is exactly what the fallback
    /// readers produce for a song that never changed.
    static func demoTrack(withID id: String) -> NowPlayingTrack {
        let track = makeDemoTrack()
        return NowPlayingTrack(
            id: id,
            title: track.title,
            artist: track.artist,
            album: track.album,
            duration: track.duration,
            elapsedAtReference: track.elapsedAtReference,
            referenceDate: track.referenceDate,
            playbackRate: track.playbackRate,
            artwork: track.artwork,
            tint: track.tint,
            sourceBundleID: track.sourceBundleID,
            sourceName: track.sourceName
        )
    }

    /// Forces dark appearance for a snapshot so the dark palette can be reviewed
    /// without flipping the whole system appearance.
    static var wantsDarkSnapshot: Bool {
        CommandLine.arguments.contains("--dark")
    }

    /// A second fixture, used to exercise the new-track peek without a player.
    static func makeSecondDemoTrack() -> NowPlayingTrack {
        NowPlayingTrack(
            id: "pretty-notch-demo-track-2",
            title: "Afterglow",
            artist: "Aurora Lane",
            album: "Neon Horizon",
            duration: 203,
            elapsedAtReference: 4,
            referenceDate: Date(),
            playbackRate: 1,
            artwork: makeDemoArtwork(),
            tint: NSColor(srgbRed: 0.55, green: 0.62, blue: 0.98, alpha: 1),
            sourceBundleID: "com.apple.Music",
            sourceName: "Music"
        )
    }

    static func makeDemoTrack() -> NowPlayingTrack {
        NowPlayingTrack(
            id: "pretty-notch-demo-track",
            title: "Midnight Drive",
            artist: "Aurora Lane",
            album: "Neon Horizon",
            duration: 236,
            elapsedAtReference: 78,
            referenceDate: Date(),
            playbackRate: 1,
            artwork: makeDemoArtwork(),
            tint: NSColor(srgbRed: 0.94, green: 0.46, blue: 0.58, alpha: 1),
            sourceBundleID: "com.apple.Music",
            sourceName: "Music"
        )
    }

    /// A turn that started four seconds ago, used by both AI snapshot flags.
    static func makeDemoAgent() -> AgentActivity {
        AgentActivity(
            id: "demo:dsh",
            kind: agentDemoKind,
            title: "pretty-notch",
            startedAt: Date().addingTimeInterval(-4),
            updatedAt: Date()
        )
    }

    /// `--agent-kind claude` (or `chatgpt`) previews another brand mark.
    private static var agentDemoKind: AgentKind {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--agent-kind"),
            arguments.indices.contains(index + 1)
        else { return .dsh }
        return AgentKind(raw: arguments[index + 1])
    }

    /// One turn per tool, oldest first, so the right wing cycles through all
    /// three marks and names.
    static func makeDemoAgents() -> [AgentActivity] {
        let now = Date()
        return [
            AgentActivity(
                id: "demo:dsh",
                kind: .dsh,
                title: "pretty-notch",
                startedAt: now.addingTimeInterval(-30),
                updatedAt: now
            ),
            AgentActivity(
                id: "demo:chatgpt",
                kind: .chatgpt,
                title: "ad-ssp",
                startedAt: now.addingTimeInterval(-20),
                updatedAt: now
            ),
            AgentActivity(
                id: "demo:claude",
                kind: .claude,
                title: "api",
                startedAt: now.addingTimeInterval(-10),
                updatedAt: now
            ),
        ]
    }

    private static func makeDemoArtwork() -> NSImage {
        let size = NSSize(width: 600, height: 600)
        let image = NSImage(size: size)

        image.lockFocus()
        defer { image.unlockFocus() }

        let background = NSGradient(colors: [
            NSColor(srgbRed: 0.10, green: 0.09, blue: 0.24, alpha: 1),
            NSColor(srgbRed: 0.55, green: 0.18, blue: 0.46, alpha: 1),
            NSColor(srgbRed: 0.98, green: 0.50, blue: 0.34, alpha: 1),
        ])
        background?.draw(in: NSRect(origin: .zero, size: size), angle: -52)

        NSColor.white.withAlphaComponent(0.16).setFill()
        NSBezierPath(ovalIn: NSRect(x: 245, y: 150, width: 310, height: 310)).fill()

        NSColor(srgbRed: 1.0, green: 0.83, blue: 0.52, alpha: 0.94).setFill()
        NSBezierPath(ovalIn: NSRect(x: 300, y: 235, width: 160, height: 160)).fill()

        NSColor.black.withAlphaComponent(0.25).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 600, height: 190)).fill()

        let title = "NEON HORIZON" as NSString
        title.draw(
            at: NSPoint(x: 42, y: 56),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 30, weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.86),
                .kern: 4,
            ]
        )

        return image
    }
}
#endif
