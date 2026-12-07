import AppKit
import Combine

/// Owns the app's long-lived services and wires them together.
///
/// The delegate acts as the composition root. UI objects only know about AppModel
/// and small action closures, which keeps the panel, menu bar, and settings window
/// independently testable and prevents retain cycles.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private var systemMonitor: SystemMonitor!
    private var menuBarSpaceMonitor: MenuBarSpaceMonitor!
    private var nowPlayingService: NowPlayingService!
    private var inputMethodMonitor: InputMethodMonitor!
    private var lyricsService: LyricsService!
    private var notchController: NotchWindowController!
    private var menuBarController: MenuBarController!
    private var settingsWindowController: SettingsWindowController?
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if !CommandLine.arguments.contains("--regular") {
            NSApp.setActivationPolicy(.accessory)
        }
        #else
        NSApp.setActivationPolicy(.accessory)
        #endif

        // Load the compiled icon directly. NSWorkspace can keep serving a
        // Launch Services-cached icon for the bundle after the artwork changes.
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
            let icon = NSImage(contentsOf: iconURL)
        {
            NSApp.applicationIconImage = icon
        } else {
            NSApp.applicationIconImage = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        }

        model = AppModel()
        systemMonitor = SystemMonitor()
        menuBarSpaceMonitor = MenuBarSpaceMonitor()
        nowPlayingService = NowPlayingService()
        inputMethodMonitor = InputMethodMonitor()
        lyricsService = LyricsService()

        configureActions()

        notchController = NotchWindowController(model: model)
        notchController.start()

        menuBarController = MenuBarController(model: model)
        configureMenuBarActions()

        systemMonitor.onSample = { [weak self] sample in
            self?.model.apply(sample)
        }
        nowPlayingService.onTrackChanged = { [weak self] track in
            self?.model.updateNowPlaying(track)
        }
        lyricsService.onLyricsChanged = { [weak self] trackID, lyrics in
            guard let self, self.model.track?.id == trackID else { return }
            self.model.updateLyrics(lyrics)
        }
        nowPlayingService.onAvailabilityChanged = { [weak self] isAvailable in
            self?.model.updateMusicAvailability(isAvailable)
        }
        nowPlayingService.onPermissionDeniedChanged = { [weak self] isDenied in
            self?.model.updateMusicPermissionDenied(isDenied)
        }
        inputMethodMonitor.onChange = { [weak self] method in
            self?.model.updateInputMethod(method)
        }
        menuBarSpaceMonitor.onCrowdingChanged = { [weak self] isCrowded in
            self?.model.updateMenuBarCrowding(isCrowded)
        }
        menuBarSpaceMonitor.onAccessibilityChanged = { [weak self] isGranted in
            self?.model.updateAccessibilityGranted(isGranted)
        }

        model.$refreshRate
            .dropFirst()
            .sink { [weak self] rate in
                self?.systemMonitor.setInterval(rate.seconds)
            }
            .store(in: &cancellables)

        model.$track
            .removeDuplicates { $0?.id == $1?.id }
            .sink { [weak self] track in
                self?.refreshLyrics(for: track)
            }
            .store(in: &cancellables)

        #if DEBUG
        // A demo track would be immediately cleared by the real MediaRemote poll.
        if !DebugSupport.wantsDemoTrack && !DebugSupport.wantsNoNowPlaying {
            nowPlayingService.start()
        }
        #else
        nowPlayingService.start()
        #endif
        systemMonitor.start(interval: model.refreshRate.seconds)
        inputMethodMonitor.start()
        menuBarSpaceMonitor.setEnabled(model.hideWhenMenuBarCrowded)
        menuBarSpaceMonitor.start()

        #if DEBUG
        runDebugSnapshotIfRequested()
        if CommandLine.arguments.contains("--test-playback") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.nowPlayingService.togglePlayPause()
            }
        }
        #endif
    }

    #if DEBUG
    private func runDebugSnapshotIfRequested() {
        let notchSnapshotPath = DebugSupport.snapshotPath
        let settingsSnapshotPath = DebugSupport.settingsSnapshotPath
        guard notchSnapshotPath != nil || settingsSnapshotPath != nil else { return }

        if DebugSupport.wantsDemoTrack {
            model.updateNowPlaying(DebugSupport.makeDemoTrack())
        }
        if DebugSupport.wantsExpandedSnapshot {
            model.isPinned = true
            notchController.expand()
        }
        if settingsSnapshotPath != nil {
            openSettings()
        }

        if let settingsSnapshotPath {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.settingsWindowController?.writeSnapshot(
                    to: URL(fileURLWithPath: settingsSnapshotPath)
                )
            }
        }

        if let notchSnapshotPath {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.5) { [weak self] in
                self?.notchController.writeSnapshot(to: URL(fileURLWithPath: notchSnapshotPath))
            }
        }

        if DebugSupport.shouldQuitAfterSnapshot {
            DispatchQueue.main.asyncAfter(deadline: .now() + 7.0) {
                NSApp.terminate(nil)
            }
        }
    }
    #endif

    func applicationWillTerminate(_ notification: Notification) {
        systemMonitor?.stop()
        inputMethodMonitor?.stop()
        menuBarSpaceMonitor?.stop()
        lyricsService?.cancel()
        nowPlayingService?.stop()
        notchController?.stop()
        cancellables.removeAll()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: - Wiring

    private func configureActions() {
        model.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
        model.onCollapseRequested = { [weak self] in
            self?.notchController.collapse(force: true)
        }
        model.onPlayPause = { [weak self] in
            self?.nowPlayingService.togglePlayPause()
        }
        model.onNextTrack = { [weak self] in
            self?.nowPlayingService.nextTrack()
        }
        model.onPreviousTrack = { [weak self] in
            self?.nowPlayingService.previousTrack()
        }
        model.onRetryMusicAccess = { [weak self] in
            self?.nowPlayingService.retryAccess()
        }
        model.onMenuBarAwarenessChanged = { [weak self] in
            guard let self else { return }
            self.menuBarSpaceMonitor.setEnabled(self.model.hideWhenMenuBarCrowded)
        }
        model.onRequestAccessibility = { [weak self] in
            self?.menuBarSpaceMonitor.requestAccessibility()
        }
        model.onOpenAccessibilitySettings = { [weak self] in
            self?.openAccessibilitySettings()
        }
        model.onLyricsPreferenceChanged = { [weak self] in
            guard let self else { return }
            self.refreshLyrics(for: self.model.track)
        }
    }

    private func configureMenuBarActions() {
        menuBarController.onExpand = { [weak self] in
            guard let self else { return }
            self.model.isPinned = true
            self.notchController.expand()
        }
        menuBarController.onCollapse = { [weak self] in
            guard let self else { return }
            self.model.isPinned = false
            self.notchController.collapse(force: true)
        }
        menuBarController.onTogglePin = { [weak self] in
            guard let self else { return }
            self.model.isPinned.toggle()
            if self.model.isPinned {
                self.notchController.expand()
            }
        }
        menuBarController.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
        menuBarController.onShowAbout = { [weak self] in
            self?.showAboutPanel()
        }
        menuBarController.onQuit = {
            NSApp.terminate(nil)
        }
    }

    // MARK: - Windows

    private func openSettings() {
        // Never leave the island covering the settings window while it opens.
        notchController?.collapseImmediately()
        if settingsWindowController == nil {
            let controller = SettingsWindowController(model: model)
            controller.onClose = { [weak self] in
                self?.settingsWindowController = nil
            }
            settingsWindowController = controller
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
    }

    private func refreshLyrics(for track: NowPlayingTrack?) {
        guard model.showLyrics, let track else {
            lyricsService.cancel()
            model.updateLyrics(nil)
            return
        }

        model.updateLyrics(nil)
        lyricsService.load(for: track)
    }

    private func openAccessibilitySettings() {
        guard
            let url = URL(
                string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            )
        else { return }
        NSWorkspace.shared.open(url)
    }

    private func showAboutPanel() {
        let credits = NSAttributedString(
            string: "为刘海屏打造的实时系统与音乐伴侣\n原生 SwiftUI · 低功耗采样",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Pretty Notch",
            .applicationVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
            .credits: credits,
        ])
        NSApp.activate(ignoringOtherApps: true)
    }
}
