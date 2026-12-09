import AppKit
import SwiftUI

/// A single reusable settings window.
///
/// Keeping this outside SwiftUI's Settings scene means the menu bar item can open
/// it directly while the app remains an accessory (no Dock icon).
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    /// Lets the app release the whole SwiftUI hierarchy after the window closes.
    var onClose: (() -> Void)?

    init(model: AppModel) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 728),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )

        // The window follows its content: the cards grow and shrink with what is
        // actually on screen, so nothing is clipped or left scrolling.
        let hosting = NSHostingController(
            rootView: SettingsView(model: model) { [weak window] height in
                guard let window else { return }
                SettingsWindowController.fit(window, toContentHeight: height)
            }
        )
        window.title = "Pretty Notch 设置"
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 840, height: 728))
        window.center()
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        // Opaque window: a transparent one left the titlebar showing the desktop
        // behind the app, which read as a rendering glitch.
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor
        window.titlebarAppearsTransparent = false
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        window.standardWindowButton(.zoomButton)?.isEnabled = false

        super.init(window: window)
        window.delegate = self
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    /// Grows or shrinks the window around its top edge so the content fits.
    private static func fit(_ window: NSWindow, toContentHeight height: CGFloat) {
        guard height > 0 else { return }
        let screenHeight = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        let target = min(max(height, 420), screenHeight - 60)
        guard abs(window.contentLayoutRect.height - target) > 0.5 else { return }

        let top = window.frame.maxY
        window.setContentSize(NSSize(width: window.contentLayoutRect.width, height: target))
        var frame = window.frame
        frame.origin.y = top - frame.height
        window.setFrame(frame, display: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SettingsWindowController is created in code only")
    }

    #if DEBUG
    /// Development-only: renders the settings window for visual review.
    func writeSnapshot(to url: URL) {
        guard let view = window?.contentView else { return }
        view.window?.displayIfNeeded()

        let scale = window?.backingScaleFactor ?? 2
        let width = max(1, Int(view.bounds.width * scale))
        let height = max(1, Int(view.bounds.height * scale))
        guard
            let representation = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        else { return }

        representation.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url)
        print("Settings snapshot written: \(url.path) (\(width)x\(height))")
    }
    #endif

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
    }
}
