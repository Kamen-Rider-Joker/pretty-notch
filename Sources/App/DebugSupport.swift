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
