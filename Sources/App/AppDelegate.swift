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
    private var agentMonitor: AgentActivityMonitor!
    private var notchController: NotchWindowController!
    private var menuBarController: MenuBarController!
    private var settingsWindowController: SettingsWindowController?
    private var cancellables: Set<AnyCancellable> = []
    /// Last *title + artist* announced with a peek, and the announcement that is
    /// still waiting to fire.
    ///
    /// Track ids are not stable: the bundled adapter, the AppleScript fallback
    /// and the QQ Music reader each mint their own, and MediaRemote's
    /// `contentItemIdentifier` can be missing for a frame or two. Comparing ids
    /// therefore unfurled the neck for a song that never changed, so the
    /// decision is made on the text the user actually sees.
    private var lastAnnouncedTrackKey: String?
    private var pendingPeek: DispatchWorkItem?
    /// At most one AI announcement every few seconds: a burst of tool calls can
    /// start several turns at once, and the tab is a nudge, not a log.
    private var lastAgentAnnouncement = Date.distantPast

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
        Diagnostics.setEnabled(model.diagnosticsLogging)
        Diagnostics.record("session", "launch")
        systemMonitor = SystemMonitor()
        menuBarSpaceMonitor = MenuBarSpaceMonitor()
        nowPlayingService = NowPlayingService()
        inputMethodMonitor = InputMethodMonitor()
        lyricsService = LyricsService()
        #if DEBUG
        agentMonitor = DebugSupport.agentHome.map { AgentActivityMonitor(home: $0) } ?? AgentActivityMonitor()
        #else
        agentMonitor = AgentActivityMonitor()
        #endif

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
        agentMonitor.onTasksChanged = { [weak self] activities in
            self?.model.updateAgentActivities(activities)
        }
        agentMonitor.onTaskStarted = { [weak self] activity in
            self?.announceAgentStart(activity)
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

        model.$showAgentActivity
            .combineLatest(model.$enabledAgentKinds)
            .dropFirst()
            .sink { [weak self] isEnabled, kinds in
                self?.agentMonitor.monitor(isEnabled ? kinds : [])
            }
            .store(in: &cancellables)

        model.$track
            .removeDuplicates { $0?.id == $1?.id }
            .sink { [weak self] track in
                guard let self else { return }
                #if DEBUG
                if DebugSupport.wantsTrackLog {
                    let id = track?.id ?? "nil"
                    let text = track.map { $0.title + "|" + $0.artist } ?? "nil"
                    let source = track?.sourceName ?? "nil"
                    print("TRACK id=" + id + " text=" + text + " source=" + source)
                }
                #endif
                self.refreshLyrics(for: track)
                self.announceTrackChange(track)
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
        let wantsAgentFixture = DebugSupport.wantsAgentDemo || DebugSupport.wantsAgentDemoMulti
        agentMonitor.monitor(model.showAgentActivity && !wantsAgentFixture ? model.enabledAgentKinds : [])
        #else
        agentMonitor.monitor(model.showAgentActivity ? model.enabledAgentKinds : [])
        #endif

        // The crowding check reads the menu bar through Accessibility, and macOS
        // never grants that inline and forgets a denial, so asking on every launch
        // is a nag. Ask once per build; the panel and Settings keep their own way in.
        if model.hideWhenMenuBarCrowded && !model.accessibilityGranted {
            requestAccessibilityOnce()
        }

        #if DEBUG
        runDebugSnapshotIfRequested()
        if CommandLine.arguments.contains("--hover-test") {
            runHoverTest()
        }
        if DebugSupport.wantsSleepCycle {
            runSleepCycle()
        }
        if DebugSupport.wantsPeekTest {
            runPeekTest()
        }
        if CommandLine.arguments.contains("--test-playback") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.nowPlayingService.togglePlayPause()
            }
        }
        #endif
    }

    #if DEBUG
    /// Exercises the hover state machine with a simulated pointer, so the
    /// event-driven tracking can be verified without moving the user's cursor.
    private func runHoverTest() {
        let hot = model.layout.collapsedHotZone
        let inside = CGPoint(x: hot.midX, y: hot.midY)
        let outside = CGPoint(x: hot.midX, y: hot.midY + 500)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            self.notchController.debugPointerLocation = inside
            self.notchController.debugPollPointer()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            guard let self else { return }
            print("HOVER_TEST expanded=\(self.model.isExpanded)")
            self.notchController.debugPointerLocation = outside
            self.notchController.debugPollPointer()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.8) { [weak self] in
            guard let self else { return }
            print("HOVER_TEST collapsed=\(!self.model.isExpanded)")
            NSApp.terminate(nil)
        }
    }

    /// Same song under a second identity, then a different song: only the second
    /// step may unfurl the neck.
    private func runPeekTest() {
        model.updateNowPlaying(DebugSupport.makeDemoTrack())
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            self.model.updateNowPlaying(DebugSupport.demoTrack(withID: "peek-test-other-id"))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            print("PEEK_TEST identity-flip peeked=\(self.model.peekingTrack != nil)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            self.model.updateNowPlaying(DebugSupport.makeSecondDemoTrack())
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) {
            let hot = self.model.layout.collapsedHotZone
            let pointer = NSEvent.mouseLocation
            print(
                "PEEK_TEST at-3.6 peeked=\(self.model.peekingTrack != nil)"
                    + " expanded=\(self.model.isExpanded) hot=\(hot) pointer=\(pointer)"
                    + " in-hot=\(hot.contains(pointer))"
            )
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) {
            let peeked = self.model.peekingTrack
            let title = peeked?.title ?? "-"
            print("PEEK_TEST new-song peeked=\(peeked != nil) title=\(title)")
            NSApp.terminate(nil)
        }
    }

    /// Posts the same notifications the system sends when the display sleeps and
    /// wakes, so the suspend/resume path can be exercised without turning the
    /// user's screen off.
    private func runSleepCycle() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 14) {
            print("SLEEP_CYCLE sleep t=\(String(format: "%.2f", ProcessInfo.processInfo.systemUptime))")
            NSWorkspace.shared.notificationCenter.post(
                name: NSWorkspace.screensDidSleepNotification,
                object: nil
            )
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 26) {
            print("SLEEP_CYCLE wake t=\(String(format: "%.2f", ProcessInfo.processInfo.systemUptime))")
            NSWorkspace.shared.notificationCenter.post(
                name: NSWorkspace.screensDidWakeNotification,
                object: nil
            )
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 40) {
            print("SLEEP_CYCLE done")
            NSApp.terminate(nil)
        }
    }

    private func runDebugSnapshotIfRequested() {
        // Fixtures apply with or without a snapshot path, so the panel can also
        // be watched by hand (`--demo-track`) while its animations run.
        if DebugSupport.wantsDarkSnapshot {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        if DebugSupport.wantsDemoTrack {
            model.updateNowPlaying(DebugSupport.makeDemoTrack())
        }
        if DebugSupport.wantsExpandedSnapshot {
            notchController.debugHoldExpansion = true
            notchController.expand()
        }
        if CommandLine.arguments.contains("--demo-next") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.model.updateNowPlaying(DebugSupport.makeSecondDemoTrack())
            }
        }
        if DebugSupport.wantsPeekSnapshot {
            // After the launch-time occlusion pass, which would otherwise bloom
            // the window back to its collapsed size.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, let track = self.model.track else { return }
                self.notchController.debugShowPeek(track)
            }
        }
        if DebugSupport.wantsAgentDemoMulti {
            model.updateAgentActivities(DebugSupport.makeDemoAgents())
        } else if DebugSupport.wantsAgentDemo {
            model.updateAgentActivities([DebugSupport.makeDemoAgent()])
        }
        if CommandLine.arguments.contains("--agent-finish") {
            // Ends the demo turn late enough that the snapshot catches the check.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.8) { [weak self] in
                self?.model.updateAgentActivities([])
            }
        }
        if DebugSupport.wantsAgentPeek {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                self.notchController.debugShowAgentPeek(DebugSupport.makeDemoAgent())
            }
        }

        let notchSnapshotPath = DebugSupport.snapshotPath
        let settingsSnapshotPath = DebugSupport.settingsSnapshotPath
        guard notchSnapshotPath != nil || settingsSnapshotPath != nil else { return }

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
        agentMonitor?.monitor([])
        notchController?.stop()
        Diagnostics.setEnabled(false)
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
            self?.notchController.expandFromMenu()
        }
        menuBarController.onCollapse = { [weak self] in
            self?.notchController.collapse(force: true)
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

    /// Unfurls the neck only when the song the user is looking at changes.
    ///
    /// Two things can make an unchanged song look new: the id flipping between
    /// readers, and a reader publishing a half-filled snapshot that it corrects
    /// a moment later. So the comparison uses title + artist, an empty title is
    /// ignored outright, and the peek waits for the new song to still be the
    /// current one before it fires — a flap back to the old song cancels it.
    private func announceTrackChange(_ track: NowPlayingTrack?) {
        guard let track, !track.title.isEmpty else { return }

        let key = track.title + "|" + track.artist
        #if DEBUG
        if DebugSupport.wantsPeekTest {
            print("ANNOUNCE key=" + key + " previous=" + (lastAnnouncedTrackKey ?? "nil"))
        }
        #endif
        guard key != lastAnnouncedTrackKey else { return }

        let previous = lastAnnouncedTrackKey
        lastAnnouncedTrackKey = key
        pendingPeek?.cancel()
        pendingPeek = nil

        // The first track after launch has nothing to be compared against.
        guard previous != nil else { return }

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.lastAnnouncedTrackKey == key else { return }
            self.pendingPeek = nil
            self.notchController.peek(track)
        }
        pendingPeek = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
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

    /// Unfurls the neck once when an AI tool picks up a new turn, the same
    /// gesture that announces a new song. Hover, an open panel, a crowded menu
    /// bar or a recent announcement all win over it, so it never competes.
    private func announceAgentStart(_ activity: AgentActivity) {
        guard model.showAgentActivity, model.enabledAgentKinds.contains(activity.kind) else {
            return
        }
        guard Date().timeIntervalSince(lastAgentAnnouncement) > 12 else { return }
        lastAgentAnnouncement = Date()
        #if DEBUG
        if CommandLine.arguments.contains("--log-agents") {
            print("AGENT_ANNOUNCE kind=\(activity.kind.rawValue) title=\(activity.title)")
        }
        #endif
        Diagnostics.record(
            "agent",
            "start " + activity.kind.rawValue + " title=" + activity.title
        )
        notchController.peek(agent: activity)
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

    /// shortcut: one prompt per build number, upgrade if the pane stops being reachable
    private func requestAccessibilityOnce() {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        let key = "accessibilityPromptedBuild"
        guard UserDefaults.standard.string(forKey: key) != build else { return }
        UserDefaults.standard.set(build, forKey: key)
        menuBarSpaceMonitor.requestAccessibility()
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
            .applicationVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5",
            .credits: credits,
        ])
        NSApp.activate(ignoringOtherApps: true)
    }
}
