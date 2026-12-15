import AppKit
import Combine
import QuartzCore
import SwiftUI

/// Owns the floating notch panel, its hover state machine, and the spring-driven
/// window resize animation.
///
/// The visible island is rendered by SwiftUI, but its footprint is a real AppKit
/// window. Animating the window frame (rather than scaling a fixed-size view)
/// keeps hit testing honest and avoids a large invisible click-blocking area.
@MainActor
final class NotchWindowController: NSObject {
    private let model: AppModel
    private var layout: NotchLayout
    private let panel: NotchPanel
    private let hostingView: FirstMouseHostingView<NotchRootView>

    private var pointerMonitor: Any?
    private var localPointerMonitor: Any?
    private var hoverDeadline: Task<Void, Never>?
    private var leaveDeadline: Task<Void, Never>?
    private let pointerThrottle = PointerThrottle()
    private var fallbackTimer: Timer?
    private var frameLink: CADisplayLink?
    /// Frame statistics of the animation in flight, reported when it settles so a
    /// stutter can be read back as numbers instead of a feeling.
    private var animationFrames = 0
    private var animationLateGaps = 0
    private var animationWorstGap: CFTimeInterval = 0
    private var animationWorstGapFrame = 0
    private var animationWorstCost: CFTimeInterval = 0
    /// What the main run loop was doing when a frame arrived late. A hole between
    /// two display-link callbacks can only be our own drawing, our timers, or a
    /// blocking source, and this says which without an Instruments session.
    private var runLoopObserver: CFRunLoopObserver?
    private var lastActivityLabel = "none"
    private var lastActivityAt: CFTimeInterval = 0
    /// Held for the length of an animation so the system does not treat these
    /// few hundred milliseconds as background work.
    private var animationActivity: NSObjectProtocol?
    /// When the animation in flight started, so the log can report how long it
    /// really took instead of what the spring was aiming for.
    private var animationStartedAt: CFTimeInterval = 0
    private var cancellables: Set<AnyCancellable> = []

    private var currentWindowSize: CGSize
    private(set) var targetWindowSize: CGSize
    private var velocity = CGSize.zero
    private var lastAnimationTick: CFTimeInterval = 0
    private var isAnimatingExpansion = false

    private var outsideSince: Date?
    private var hoveredSince: Date?
    private var lastCollapsedAt = Date.distantPast
    private var suppressHoverUntilPointerExit = false

    /// The menu bar is nowhere near the notch, so an expansion started there
    /// would collapse before the pointer could arrive. Keep it open until the
    /// pointer has visited the panel once.
    private var awaitsPointerEntry = false

    private var isCrowdingHiding = false
    private var crowdingDecisionTask: Task<Void, Never>?
    private var occlusionObserver: NSObjectProtocol?
    private var pendingCrowdingShouldHide: Bool?
    private var targetExpanded = false
    private var hasStarted = false
    private var peekTask: Task<Void, Never>?

    #if DEBUG
    /// Snapshot automation needs the panel to stay open while the image is
    /// written, which no longer has a user-facing "pin" to lean on.
    var debugHoldExpansion = false

    /// Simulated pointer position, so the hover state machine can be exercised
    /// without moving the user's cursor.
    var debugPointerLocation: CGPoint?

    func debugPollPointer() {
        pollPointer()
    }

    /// Holds the track peek open so a snapshot can capture it.
    func debugShowPeek(_ track: NowPlayingTrack) {
        model.beginPeek(track)
        targetWindowSize = layout.peekWindowSize
        isAnimatingExpansion = true
        startFrameAnimation()
    }

    /// Same hold, for the AI announcement tab.
    func debugShowAgentPeek(_ agent: AgentActivity) {
        model.beginAgentPeek(agent)
        targetWindowSize = layout.peekWindowSize
        isAnimatingExpansion = true
        startFrameAnimation()
    }
    #endif

    init(model: AppModel) {
        let layout = NotchLayout.current()
        self.model = model
        self.layout = layout
        self.currentWindowSize = layout.collapsedWindowSize
        self.targetWindowSize = layout.collapsedWindowSize

        let panel = NotchPanel(
            contentRect: layout.frame(forWindowSize: layout.collapsedWindowSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.panel = panel
        self.hostingView = FirstMouseHostingView(rootView: NotchRootView(model: model))

        super.init()

        configurePanel()
        model.updateLayout(layout)
        observeModel()
        observeScreenChanges()

        observeOcclusion()

    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
    }

    // MARK: - Lifecycle

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        Diagnostics.record(
            "island",
            "start collapsed=" + Diagnostics.points(layout.collapsedWindowSize.width)
                + " crowded=" + Diagnostics.points(layout.crowdedWindowSize.width)
        )
        panel.setFrame(layout.frame(forWindowSize: currentWindowSize), display: false)
        panel.orderFrontRegardless()
        // A window number only exists once the panel is on screen, and the private
        // space can only take windows that already exist.
        SkyLightSpace.adopt(panel)
        startPointerTracking()
    }

    func stop() {
        cancelCrowdingDecision()
        peekTask?.cancel()
        stopPointerTracking()
        stopFrameAnimation()
        cancellables.removeAll()
        panel.orderOut(nil)
    }

    // MARK: - Announcement peek

    /// Unfurls the neck just enough to announce a new track, then tucks it away
    /// again. Hovering the notch or opening the panel wins over the peek.
    func peek(_ track: NowPlayingTrack) {
        #if DEBUG
        if DebugSupport.wantsPeekTest {
            print(
                "PEEK_ENTRY targetExpanded=\(targetExpanded) expanded=\(model.isExpanded)"
                    + " crowdingHiding=\(isCrowdingHiding)"
                    + " inHot=\(layout.collapsedHotZone.contains(NSEvent.mouseLocation))"
            )
        }
        #endif
        guard canUnfurlPeek() else { return }
        model.beginPeek(track)
        unfurlPeek()
    }

    /// The same tab, for a local AI tool that just picked up a new turn.
    func peek(agent: AgentActivity) {
        #if DEBUG
        if CommandLine.arguments.contains("--log-agents") {
            print(
                "AGENT_PEEK can=" + String(canUnfurlPeek())
                    + " expanded=" + String(model.isExpanded)
                    + " targetExpanded=" + String(targetExpanded)
                    + " crowdingHiding=" + String(isCrowdingHiding)
                    + " hot=" + String(layout.collapsedHotZone.contains(NSEvent.mouseLocation))
            )
        }
        #endif
        guard canUnfurlPeek() else { return }
        model.beginAgentPeek(agent)
        unfurlPeek()
    }

    private func canUnfurlPeek() -> Bool {
        guard !targetExpanded, !model.isExpanded, !isCrowdingHiding else { return false }
        return !layout.collapsedHotZone.contains(NSEvent.mouseLocation)
    }

    private func unfurlPeek() {
        targetWindowSize = layout.peekWindowSize
        isAnimatingExpansion = true
        startFrameAnimation()
        schedulePeekEnd()
    }

    private func schedulePeekEnd() {
        peekTask?.cancel()
        peekTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard let self, !Task.isCancelled else { return }
            self.endPeek()
        }
    }

    private func endPeek() {
        guard model.peekingTrack != nil || model.peekingAgent != nil else { return }
        cancelPeek()
        guard !targetExpanded else { return }

        targetWindowSize = layout.collapsedWindowSize
        isAnimatingExpansion = false
        startFrameAnimation()
    }

    /// Drops the peek state without touching the window size, so it can hand
    /// straight over to a full expansion.
    private func cancelPeek() {
        peekTask?.cancel()
        peekTask = nil
        model.endPeek()
    }

    // MARK: - Expansion

    /// Expands from the menu bar, where the pointer never crosses the hot zone.
    func expandFromMenu() {
        awaitsPointerEntry = true
        expand()
    }

    func expand() {
        hoveredSince = nil
        suppressHoverUntilPointerExit = false
        guard !targetExpanded else { return }
        cancelPeek()
        cancelHoverDeadline()
        cancelLeaveDeadline()

        cancelCrowdingDecision()
        isCrowdingHiding = false
        panel.ignoresMouseEvents = false

        targetExpanded = true
        model.isExpanded = true
        outsideSince = nil
        isAnimatingExpansion = true
        targetWindowSize = layout.expandedWindowSize(showingNowPlaying: model.track != nil)

        // Lay the expanded tree out before the window starts moving. Building it
        // inside the first frames of the animation shows up as a hitch, and on
        // battery the same layout runs at lower clocks, which is what turns that
        // hitch into a visible stutter at the start of the expand.
        let layoutStarted = CACurrentMediaTime()
        hostingView.needsLayout = true
        hostingView.layoutSubtreeIfNeeded()
        let layoutCost = CACurrentMediaTime() - layoutStarted

        Diagnostics.record(
            "island",
            "expand target=" + Diagnostics.points(targetWindowSize.width) + "x"
                + Diagnostics.points(targetWindowSize.height)
                + " layoutCost=" + String(format: "%.1f", layoutCost * 1000) + "ms"
        )

        startFrameAnimation()
    }

    func collapse(force: Bool = false) {
        if force {
            // The pointer is usually still over the close button after a forced
            // collapse. Wait for it to leave before hover can reopen the panel.
            suppressHoverUntilPointerExit = true
        }
        guard targetExpanded || currentWindowSize != layout.collapsedWindowSize else { return }

        cancelPeek()
        cancelLeaveDeadline()
        cancelHoverDeadline()
        targetExpanded = false
        awaitsPointerEntry = false
        model.isExpanded = false
        outsideSince = nil
        lastCollapsedAt = Date()
        isAnimatingExpansion = false
        targetWindowSize = layout.collapsedWindowSize
        Diagnostics.record("island", "collapse force=" + String(force))
        updateCrowdingVisibility(expanded: false)
        startFrameAnimation()
    }

    /// Closes the island without animating, used before a settings window appears
    /// so the panel never sits on top of it.
    func collapseImmediately() {
        guard targetExpanded || model.isExpanded || currentWindowSize != layout.collapsedWindowSize else {
            return
        }

        cancelPeek()
        targetExpanded = false
        awaitsPointerEntry = false
        model.isExpanded = false
        outsideSince = nil
        lastCollapsedAt = Date()
        isAnimatingExpansion = false
        stopFrameAnimation()
        velocity = .zero
        currentWindowSize = layout.collapsedWindowSize
        targetWindowSize = currentWindowSize
        applyWindowSize(currentWindowSize)
        suppressHoverUntilPointerExit = true
        updateCrowdingVisibility(expanded: false)
    }

    // MARK: - Configuration

    private func configurePanel() {
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.worksWhenModal = true
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.identifier = NSUserInterfaceItemIdentifier("pretty-notch-panel")

        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        panel.contentView = hostingView
    }

    private func observeModel() {
        model.$isMenuBarCrowded
            .dropFirst()
            .sink { [weak self] isCrowded in
                self?.updateCrowdingVisibility(crowded: isCrowded)
            }
            .store(in: &cancellables)

        model.$isExpanded
            .dropFirst()
            .sink { [weak self] isExpanded in
                self?.updateCrowdingVisibility(expanded: isExpanded)
            }
            .store(in: &cancellables)

        model.$track
            .map { $0 != nil }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] hasTrack in
                self?.updateExpandedHeightForTrack(hasTrack)
            }
            .store(in: &cancellables)
    }

    private func updateExpandedHeightForTrack(_ hasTrack: Bool) {
        guard targetExpanded else { return }

        let size = layout.expandedWindowSize(showingNowPlaying: hasTrack)
        guard abs(size.height - targetWindowSize.height) > 0.5 else { return }

        targetWindowSize = size
        isAnimatingExpansion = size.height > currentWindowSize.height
        startFrameAnimation()
    }

    /// Hides only the compact overlay. Hover tracking stays alive, so moving to the
    /// native notch can still summon the expanded panel when the menu bar is busy.
    private func updateCrowdingVisibility(crowded: Bool? = nil, expanded: Bool? = nil) {
        let isCrowded = crowded ?? model.isMenuBarCrowded
        let isOpen = targetExpanded || (expanded ?? model.isExpanded)
        let shouldHide = isCrowded && !isOpen
        // The flag records intent and the frame records reality; either one means
        // the compact bar is off screen. Deriving it from both keeps a desync from
        // stranding the island at notch width with nothing left to move it back.
        let currentlyHidden = isCrowdingHiding || targetWindowSize == layout.crowdedWindowSize

        Diagnostics.record(
            "island",
            "visibility crowded=" + String(isCrowded) + " open=" + String(isOpen)
                + " shouldHide=" + String(shouldHide) + " hidden=" + String(currentlyHidden)
        )

        guard shouldHide != currentlyHidden else {
            cancelCrowdingDecision()
            return
        }
        scheduleCrowdingDecision(shouldHide: shouldHide)
    }

    /// Long enough for the frame to settle, and no longer. Hiding used to wait a
    /// full second here to swallow an app switch's transient, on top of a monitor
    /// that had no hysteresis of its own: a switch that really needed the island
    /// gone could take three and a half seconds, and the island first collapsed
    /// to its normal width and only disappeared later, which read as two separate
    /// events. The monitor now requires two reads to agree, so this is only the
    /// animation's own settling time.
    private static let hideDelay: TimeInterval = 0.3

    /// Hiding is critical, showing is cosmetic, so the two are priced differently.
    ///
    /// The island covers status items, which is why it hides within a third of a
    /// second. Bringing the strip back is a bonus nobody is waiting for, and it is
    /// the half that flickers: alternate between a crowded app and a roomy one —
    /// even slowly — and an immediate restore makes the island open and close on
    /// every switch, forever. A restore that needs five seconds of *continuous*
    /// roominess never happens in that pattern, because the next crowded verdict
    /// cancels it, so alternating produces exactly one move instead of two per
    /// switch. Hovering the notch still brings the panel back at once, because
    /// that is a deliberate action rather than a side effect of switching.
    private static let showDelay: TimeInterval = 5.0

    private func scheduleCrowdingDecision(shouldHide: Bool) {
        if crowdingDecisionTask != nil, pendingCrowdingShouldHide == shouldHide {
            return
        }

        crowdingDecisionTask?.cancel()
        pendingCrowdingShouldHide = shouldHide
        let delay = shouldHide ? Self.hideDelay : Self.showDelay
        Diagnostics.record(
            "island",
            "decision scheduled hide=" + String(shouldHide)
                + " delay=" + String(format: "%.2f", delay)
        )
        crowdingDecisionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.crowdingDecisionTask = nil
            guard let pending = self.pendingCrowdingShouldHide else { return }
            self.pendingCrowdingShouldHide = nil
            self.applyCrowdingVisibility(shouldHide: pending)
        }
    }

    private func cancelCrowdingDecision() {
        crowdingDecisionTask?.cancel()
        crowdingDecisionTask = nil
        pendingCrowdingShouldHide = nil
    }

    private func applyCrowdingVisibility(shouldHide: Bool) {
        let expected = model.isMenuBarCrowded && !(targetExpanded || model.isExpanded)
        Diagnostics.record(
            "island",
            "apply hide=" + String(shouldHide) + " expected=" + String(expected)
                + " crowded=" + String(model.isMenuBarCrowded)
                + " expanded=" + String(model.isExpanded)
        )
        guard expected == shouldHide else { return }

        if shouldHide {
            cancelPeek()
            panel.ignoresMouseEvents = true
            guard !isCrowdingHiding || targetWindowSize != layout.crowdedWindowSize else { return }

            isCrowdingHiding = true
            targetWindowSize = layout.crowdedWindowSize
            Diagnostics.record(
                "island",
                "retract to " + Diagnostics.points(layout.crowdedWindowSize.width)
            )
            startFrameAnimation()
        } else {
            guard !targetExpanded, !model.isExpanded else { return }
            panel.ignoresMouseEvents = false
            guard isCrowdingHiding || targetWindowSize == layout.crowdedWindowSize else {
                return
            }

            isCrowdingHiding = false
            targetWindowSize = layout.collapsedWindowSize
            Diagnostics.record(
                "island",
                "restore to " + Diagnostics.points(layout.collapsedWindowSize.width)
            )
            startFrameAnimation()
        }
    }

    /// Notices when the panel is covered for a long while (lock, sleep, display
    /// off) so it can spring back when it returns.
    private func observeOcclusion() {
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleOcclusionChange()
            }
        }
    }

    private var occludedAt: Date?

    private func handleOcclusionChange() {
        guard panel.occlusionState.contains(.visible) else {
            occludedAt = Date()
            return
        }

        let hidden = occludedAt.map { Date().timeIntervalSince($0) } ?? 0
        occludedAt = nil

        // A Dock click cuts to the other desktop: the panel is gone for a frame
        // or two and comes back at full size, which reads as a pop. A swipe keeps
        // it out of the compositor for the whole slide animation (~0.6-0.9 s), and
        // a long absence means the display went away. Only the cut and the long
        // absence get the spring entrance, so sliding between desktops stays
        // exactly as it was.
        guard hidden < 0.3 || hidden > 1.5 else { return }
        playAppearAnimation()
    }

    /// Blooms back out of the hardware notch instead of snapping in at full size,
    /// using the same under-damped spring as a hover expand.
    private func playAppearAnimation() {
        guard hasStarted, !isCrowdingHiding else { return }

        let target =
            targetExpanded
            ? layout.expandedWindowSize(showingNowPlaying: model.track != nil)
            : (model.peekingTrack != nil || model.peekingAgent != nil
                ? layout.peekWindowSize
                : layout.collapsedWindowSize)

        guard !model.reduceMotion else {
            currentWindowSize = target
            targetWindowSize = target
            applyWindowSize(target)
            return
        }

        currentWindowSize = layout.crowdedWindowSize
        targetWindowSize = target
        velocity = .zero
        applyWindowSize(currentWindowSize)
        isAnimatingExpansion = true
        startFrameAnimation()
    }

    private func observeScreenChanges() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    @objc private func screenParametersDidChange() {
        layout = NotchLayout.current()
        model.updateLayout(layout)
        Diagnostics.record(
            "screen",
            "parameters changed screen=" + Diagnostics.points(layout.screenFrame.width) + "x"
                + Diagnostics.points(layout.screenFrame.height)
                + " notch=" + Diagnostics.points(layout.notchWidth)
        )

        cancelCrowdingDecision()
        stopFrameAnimation()
        velocity = .zero
        isCrowdingHiding = false

        let size =
            targetExpanded
            ? layout.expandedWindowSize(showingNowPlaying: model.track != nil)
            : layout.collapsedWindowSize
        currentWindowSize = size
        targetWindowSize = size
        panel.setFrame(layout.frame(forWindowSize: size), display: true)
        updateCrowdingVisibility()
    }

    // MARK: - Pointer tracking

    /// Pointer tracking is event driven: a global monitor sees moves anywhere on
    /// the desktop and a local one covers the panel itself. Nothing polls while
    /// the mouse rests, which is what keeps the app from waking ten times a second.
    private func startPointerTracking() {
        let mask: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        ]

        pointerMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }
        localPointerMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.pointerMoved()
            return event
        }

        // A refused global monitor (hardened input policy, some remote sessions)
        // would leave hover dead. Fall back to the old 10 Hz poll in that case.
        guard pointerMonitor == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollPointer() }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        fallbackTimer = timer
    }

    private func stopPointerTracking() {
        if let pointerMonitor {
            NSEvent.removeMonitor(pointerMonitor)
            self.pointerMonitor = nil
        }
        if let localPointerMonitor {
            NSEvent.removeMonitor(localPointerMonitor)
            self.localPointerMonitor = nil
        }
        pointerThrottle.cancel()
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        hoverDeadline?.cancel()
        hoverDeadline = nil
        leaveDeadline?.cancel()
        leaveDeadline = nil
    }

    private func pointerMoved() {
        #if DEBUG
        if debugHoldExpansion { return }
        #endif

        pointerThrottle.submit { [weak self] in self?.pollPointer() }
    }

    private var pointerLocation: CGPoint {
        #if DEBUG
        if let debugPointerLocation { return debugPointerLocation }
        #endif
        return NSEvent.mouseLocation
    }

    private func pollPointer() {
        let location = pointerLocation
        let now = Date()

        if targetExpanded {
            hoveredSince = nil
            cancelHoverDeadline()
            let hotZone = layout.expandedHotZone(showingNowPlaying: model.track != nil)
            if hotZone.contains(location) {
                outsideSince = nil
                awaitsPointerEntry = false
                cancelLeaveDeadline()
            } else if awaitsPointerEntry {
                outsideSince = nil
                cancelLeaveDeadline()
            } else {
                if outsideSince == nil {
                    outsideSince = now
                }
                if let outsideSince, now.timeIntervalSince(outsideSince) > 0.38 {
                    collapse()
                } else {
                    scheduleLeaveDeadline(after: 0.4)
                }
            }
        } else {
            guard model.hoverToExpand else {
                hoveredSince = nil
                cancelHoverDeadline()
                return
            }

            if suppressHoverUntilPointerExit {
                if layout.collapsedHotZone.contains(location) {
                    return
                }
                suppressHoverUntilPointerExit = false
            }

            // Dragging a window or a file across the top edge is never a request
            // to open the panel, and it is the noisiest source of false positives.
            guard now.timeIntervalSince(lastCollapsedAt) > 0.45, NSEvent.pressedMouseButtons == 0
            else {
                hoveredSince = nil
                cancelHoverDeadline()
                return
            }

            guard layout.collapsedHotZone.contains(location) else {
                hoveredSince = nil
                cancelHoverDeadline()
                return
            }

            // Require the pointer to settle in the hot zone for the configured
            // dwell time, so crossing the menu bar on the way elsewhere is inert.
            let since = hoveredSince ?? now
            hoveredSince = since
            let remaining = model.hoverDelay.seconds - now.timeIntervalSince(since)
            if remaining <= 0 {
                expand()
            } else {
                scheduleHoverDeadline(after: remaining)
            }
        }
    }

    /// The pointer can come to rest inside the hot zone, so the dwell deadline is
    /// a one-shot wake-up instead of a repeating poll.
    private func scheduleHoverDeadline(after seconds: TimeInterval) {
        guard hoverDeadline == nil, seconds > 0 else { return }
        hoverDeadline = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.hoverDeadline = nil
            self.pollPointer()
        }
    }

    private func cancelHoverDeadline() {
        hoverDeadline?.cancel()
        hoverDeadline = nil
    }

    private func scheduleLeaveDeadline(after seconds: TimeInterval) {
        guard leaveDeadline == nil else { return }
        leaveDeadline = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.leaveDeadline = nil
            self.pollPointer()
        }
    }

    private func cancelLeaveDeadline() {
        leaveDeadline?.cancel()
        leaveDeadline = nil
    }

    // MARK: - Spring animation

    /// Tears the animation down: the display link, and the activity token that
    /// kept the run loop out of background wake-up coalescing.
    private func stopFrameAnimation() {
        removeRunLoopObserver()
        frameLink?.invalidate()
        frameLink = nil
        if let animationActivity {
            ProcessInfo.processInfo.endActivity(animationActivity)
            self.animationActivity = nil
        }
    }

    private func startFrameAnimation() {
        if model.reduceMotion {
            settleFrameAnimation()
            return
        }

        guard frameLink == nil else {
            lastAnimationTick = CACurrentMediaTime()
            return
        }

        animationStartedAt = CACurrentMediaTime()
        lastAnimationTick = animationStartedAt
        animationFrames = 0
        animationLateGaps = 0
        animationWorstGap = 0
        animationWorstGapFrame = 0
        animationWorstCost = 0

        // A menu bar accessory is a background app: its run loop is a candidate
        // for wake-up coalescing, and on battery that gets more aggressive, which
        // is exactly what a half-second animation cannot afford. The activity
        // token covers only the animation, then goes away.
        animationActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical],
            reason: "notch frame animation"
        )

        // A display link rather than a 120 Hz timer. The callback lands on the
        // display's own refresh cadence, so the spring integrates at exactly the
        // rate the screen shows. A run-loop timer is scheduled by the power
        // policy, which on battery is free to defer those wakeups by a few
        // milliseconds — the spring still follows the clock, but the frames land
        // unevenly, which is what reads as a stutter.
        let link = hostingView.displayLink(
            target: self,
            selector: #selector(stepFrameAnimation(_:))
        )
        // Asked for the top of the range every time, never a step down to 60.
        // The old automatic downgrade judged the pre-roll layout as a late frame,
        // so it never stepped back up: one ragged animation on battery pinned the
        // island at 60 fps on the charger too. The system still gets the last
        // word — a 60 Hz display simply delivers 60 — but at six of the eight
        // milliseconds available this resize does not need halving pre-emptively.
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: 60,
            maximum: 120,
            preferred: 120
        )
        link.add(to: .main, forMode: .common)
        frameLink = link
        installRunLoopObserver()
    }

    private func installRunLoopObserver() {
        guard runLoopObserver == nil else { return }
        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault,
            CFRunLoopActivity.allActivities.rawValue,
            true,
            0
        ) { [weak self] _, activity in
            guard let self else { return }
            self.lastActivityLabel = Self.label(for: activity)
            self.lastActivityAt = CACurrentMediaTime()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        runLoopObserver = observer
    }

    private func removeRunLoopObserver() {
        guard let observer = runLoopObserver else { return }
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        runLoopObserver = nil
    }

    private static func label(for activity: CFRunLoopActivity) -> String {
        if activity.contains(.beforeTimers) { return "beforeTimers" }
        if activity.contains(.beforeSources) { return "beforeSources" }
        if activity.contains(.beforeWaiting) { return "beforeWaiting" }
        if activity.contains(.afterWaiting) { return "afterWaiting" }
        if activity.contains(.entry) { return "entry" }
        if activity.contains(.exit) { return "exit" }
        return "other"
    }

    @objc private func stepFrameAnimation(_ link: CADisplayLink) {
        // targetTimestamp is when this frame is shown, so consecutive deltas are
        // exactly the intervals the display used.
        let now = link.targetTimestamp

        let gap = now - lastAnimationTick
        if gap > animationWorstGap {
            animationWorstGap = gap
            animationWorstGapFrame = animationFrames
        }
        // The first callback is not a frame budget: the expanded layout is built
        // before the link starts, so a 15-30 ms gap there is that layout, not a
        // hole in the animation.
        if animationFrames > 0 && gap > (1.0 / 120.0) * 1.45 {
            animationLateGaps += 1
            Diagnostics.record(
                "spring",
                "gap=" + String(format: "%.1f", gap * 1000) + "ms frame=" + String(animationFrames)
                    + " after=" + lastActivityLabel
                    + " idleFor=" + String(format: "%.1f", (CACurrentMediaTime() - lastActivityAt) * 1000)
                    + "ms lastCost=" + String(format: "%.1f", animationWorstCost * 1000) + "ms"
            )
        }
        let dt = min(max(gap, 1.0 / 1000.0), 1.0 / 30.0)
        lastAnimationTick = now
        animationFrames += 1

        // The spring 1.6 shipped with, restored. Two of this session's "fixes"
        // were regressions: the adaptive step down to 60 fps (gone), and a softer
        // curve that spread the travel over 25 frames, which reads as the island
        // taking its time. Expansion is meant to be quick and crisply settled.
        // Expansion wants the Dynamic Island feel: a slow, softly-settling spring
        // with a few percent of overshoot (zeta ≈ 0.65, settle ≈ 0.45 s) rather
        // than a quick snap. Collapse stays slightly overdamped so it sinks back
        // into the notch without wobbling over the menu bar.
        let widthStiffness = isAnimatingExpansion ? 200.0 : 260.0
        let widthDamping = isAnimatingExpansion ? 18.5 : 36.0
        let heightStiffness = isAnimatingExpansion ? 170.0 : 230.0
        let heightDamping = isAnimatingExpansion ? 17.0 : 33.0

        let widthError = targetWindowSize.width - currentWindowSize.width
        let heightError = targetWindowSize.height - currentWindowSize.height

        // Spring force is stiffness * error, where error is target - current.
        velocity.width += (widthStiffness * widthError - widthDamping * velocity.width) * dt
        velocity.height += (heightStiffness * heightError - heightDamping * velocity.height) * dt
        currentWindowSize.width += velocity.width * dt
        currentWindowSize.height += velocity.height * dt

        let widthSettled = abs(widthError) < 0.2 && abs(velocity.width) < 1.5
        let heightSettled = abs(heightError) < 0.2 && abs(velocity.height) < 1.5

        if widthSettled && heightSettled {
            settleFrameAnimation()
            return
        }

        let started = CACurrentMediaTime()
        applyWindowSize(currentWindowSize)
        animationWorstCost = max(animationWorstCost, CACurrentMediaTime() - started)
    }

    private func settleFrameAnimation() {
        currentWindowSize = targetWindowSize
        velocity = .zero
        applyWindowSize(currentWindowSize)
        stopFrameAnimation()

        if animationFrames > 0 {
            // The achieved rate, not the requested one: the display link asks for
            // 120 and the system decides what it can actually deliver, so the only
            // honest number to report is frames over elapsed time.
            let elapsed = max(CACurrentMediaTime() - animationStartedAt, 0.001)
            Diagnostics.record(
                "spring",
                "settled fps=" + String(format: "%.0f", Double(animationFrames) / elapsed)
                    + " ms=" + String(format: "%.0f", elapsed * 1000)
                    + " frames=" + String(animationFrames)
                    + " lateGaps=" + String(animationLateGaps)
                    + " worstGap=" + String(format: "%.1f", animationWorstGap * 1000) + "ms"
                    + "@" + String(animationWorstGapFrame)
                    + " worstCost=" + String(format: "%.1f", animationWorstCost * 1000) + "ms"
            )
            animationFrames = 0
        }

        // A crowded island retracts to the hardware notch and stays there as an
        // invisible, click-through window. Ordering it out made it pop back in a
        // frame late, which read as a flash on every app switch.
        //
        // The retracted state is deliberately not cleared here. The frame has just
        // settled at notch width, and treating that as "shown again" was the bug
        // behind an island that stayed invisible on a roomy desktop: the crowding
        // verdict cleared later, saw nothing to restore, and the panel sat at the
        // notch until an unrelated event happened to resize it.
        Diagnostics.record(
            "island",
            "settled " + Diagnostics.points(currentWindowSize.width) + "x"
                + Diagnostics.points(currentWindowSize.height)
                + " retracted=" + String(isCrowdingHiding)
        )
    }

    /// Applies a window size with the top edge pinned to the screen's top edge.
    ///
    /// The spring produces fractional sizes, and a fractional height moves the
    /// top edge by the same fraction once the window server rounds the frame: on a
    /// 2x display that is a sub-pixel sliver of menu bar along the top of the
    /// island while it animates. Snapping to whole device pixels keeps the top
    /// edge exactly on the screen edge for every frame.
    private func applyWindowSize(_ size: CGSize) {
        let scale = max(panel.backingScaleFactor, 1)
        let height = (size.height * scale).rounded() / scale
        let width = (size.width * scale).rounded() / scale
        panel.setFrame(layout.frame(forWindowSize: CGSize(width: width, height: height)), display: true)
        logTopEdgeDrift()
    }

    /// Records how far the panel's top edge sits from the screen's top edge. A gap
    /// during an animation lasts a frame or two, so it is easier to log the
    /// deviation than to catch it in a screenshot.
    private func logTopEdgeDrift() {
        guard Diagnostics.isEnabled else { return }
        let drift = layout.screenFrame.maxY - panel.frame.maxY
        guard abs(drift) > 0.05 else { return }
        Diagnostics.record(
            "island",
            "topEdgeDrift=" + String(format: "%.2f", drift) + "pt"
                + " panelTop=" + String(format: "%.2f", panel.frame.maxY)
                + " screenTop=" + String(format: "%.2f", layout.screenFrame.maxY)
        )
    }

    #if DEBUG
    /// Development-only: renders the transparent panel into a PNG for visual checks.
    func writeSnapshot(to url: URL) {
        guard let view = panel.contentView else {
            print("Snapshot failed: no content view")
            return
        }

        view.window?.displayIfNeeded()
        let scale = panel.backingScaleFactor
        let pixelWidth = max(1, Int(view.bounds.width * scale))
        let pixelHeight = max(1, Int(view.bounds.height * scale))

        guard
            let representation = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelWidth,
                pixelsHigh: pixelHeight,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        else {
            print("Snapshot failed: could not allocate bitmap")
            return
        }

        representation.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: representation)

        guard let data = representation.representation(using: .png, properties: [:]) else {
            print("Snapshot failed: could not encode PNG")
            return
        }

        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url)
            print("Snapshot written: \(url.path) (\(pixelWidth)x\(pixelHeight))")
        } catch {
            print("Snapshot failed: \(error)")
        }
    }
    #endif
}

/// Sample the live pointer immediately, then at most once per interval.
@MainActor
final class PointerThrottle {
    private var lastCheck: CFTimeInterval = 0
    private var pending: DispatchWorkItem?

    func submit(_ sample: @escaping () -> Void) {
        guard pending == nil else { return }
        let now = CACurrentMediaTime()
        let remaining = 1.0 / 30.0 - (now - lastCheck)
        if remaining <= 0 {
            lastCheck = now
            sample()
            return
        }

        // A final move across the boundary may never be followed by another
        // event. Read the current position once at the end of this interval.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            self.lastCheck = CACurrentMediaTime()
            sample()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }
}
