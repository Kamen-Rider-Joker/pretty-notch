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
    private var lastPointerCheck: CFTimeInterval = 0
    private var fallbackTimer: Timer?
    private var frameLink: CADisplayLink?
    /// Frame statistics of the animation in flight, reported when it settles so a
    /// stutter can be read back as numbers instead of a feeling.
    private var animationFrames = 0
    private var animationLateGaps = 0
    private var animationWorstGap: CFTimeInterval = 0
    private var animationWorstGapFrame = 0
    private var animationWorstCost: CFTimeInterval = 0
    /// Held for the length of an animation so the system does not treat these
    /// few hundred milliseconds as background work.
    private var animationActivity: NSObjectProtocol?
    /// The spring is stepped at the display's rate when this Mac can keep up, and
    /// at half of it when it cannot. Resizing a window with a live SwiftUI tree
    /// costs a few ms a frame: inside the 8.3 ms budget of a 120 Hz display on a
    /// quiet machine, and outside it in the second after a space switch or an app
    /// activation; a steady 60 fps reads smoother than 120 fps with holes in it.
    private var animationRate: AnimationRate = .full
    private var cleanAnimations = 0
    /// The rate this animation actually ran at, and when it started. The rate is
    /// re-decided when the animation settles, so reporting the live value would
    /// describe the next animation instead of the one just measured.
    private var animationStartRate: AnimationRate = .full
    private var animationStartedAt: CFTimeInterval = 0

    private enum AnimationRate {
        case full
        case half

        /// Shortest gap between two stepped frames, in seconds.
        var interval: CFTimeInterval {
            switch self {
            case .full: return 1.0 / 120.0
            case .half: return 1.0 / 60.0
            }
        }

        var title: String {
            switch self {
            case .full: return "full"
            case .half: return "half"
            }
        }
    }
    private var cancellables: Set<AnyCancellable> = []

    private var currentWindowSize: CGSize
    private var targetWindowSize: CGSize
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
        startPointerTracking()
    }

    func stop() {
        cancelCrowdingDecision()
        stopPointerTracking()
        stopFrameAnimation()
        cancellables.removeAll()
        panel.orderOut(nil)
    }

    // MARK: - Track peek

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
        guard !targetExpanded, !model.isExpanded, !isCrowdingHiding else { return }
        guard !layout.collapsedHotZone.contains(NSEvent.mouseLocation) else { return }

        model.beginPeek(track)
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
        guard model.peekingTrack != nil else { return }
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
            .sink { [weak self] _ in
                self?.updateExpandedHeightForTrack()
            }
            .store(in: &cancellables)
    }

    private func updateExpandedHeightForTrack() {
        guard targetExpanded else { return }

        let size = layout.expandedWindowSize(showingNowPlaying: model.track != nil)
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

    /// A menu bar that briefly fills and clears must not blink the compact bar, so
    /// hiding waits a full second and swallows an app switch's transient.
    ///
    /// Showing is the half the user is waiting for: a new desktop, a closed menu,
    /// a quit app. The monitor's hysteresis has already agreed twice by then, so
    /// it only needs enough time to let the frame settle.
    private static let hideDelay: TimeInterval = 1.0
    private static let showDelay: TimeInterval = 0.25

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
            : (model.peekingTrack != nil ? layout.peekWindowSize : layout.collapsedWindowSize)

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

        // Moves arrive at the screen's refresh rate; the geometry checks only need
        // to keep up with human intent.
        let now = CACurrentMediaTime()
        guard now - lastPointerCheck > 1.0 / 30.0 else { return }
        lastPointerCheck = now
        pollPointer()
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
        animationStartRate = animationRate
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
        // unevenly, which is what reads as a stutter. The frame rate range lets
        // the system settle a little under 120 when the frame budget is tight
        // instead of dropping every other frame.
        let link = hostingView.displayLink(
            target: self,
            selector: #selector(stepFrameAnimation(_:))
        )
        // halve the rate by only asking for 60 when stepping down, and by
        // ignoring every other callback if the system keeps sending 120.
        let preferred: Float = animationRate == .half ? 60 : 120
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: 60,
            maximum: preferred,
            preferred: preferred
        )
        link.add(to: .main, forMode: .common)
        frameLink = link
    }

    @objc private func stepFrameAnimation(_ link: CADisplayLink) {
        // targetTimestamp is when this frame is shown, so consecutive deltas are
        // exactly the intervals the display used.
        let now = link.targetTimestamp

        // At half rate every other vsync is skipped. The window keeps its place in
        // the spring's timeline because the skipped frame does not advance it.
        if animationRate == .half, now - lastAnimationTick < 1.0 / 90.0 {
            return
        }

        let gap = now - lastAnimationTick
        if gap > animationWorstGap {
            animationWorstGap = gap
            animationWorstGapFrame = animationFrames
        }
        // The first callback is not a frame budget. The expanded layout is built
        // before the link starts, so a 15-30 ms gap there is that layout, not a
        // hole in the animation. Counting it latched the rate at half for good:
        // every single animation opened with one "late" frame, which reset the
        // clean run the step-back-up was waiting for.
        if animationFrames > 0 && gap > animationRate.interval * 1.45 {
            animationLateGaps += 1
        }
        let dt = min(max(gap, 1.0 / 1000.0), 1.0 / 30.0)
        lastAnimationTick = now
        animationFrames += 1

        // Expansion is a reveal, not a snap. The old 200/18.5 spring spent 80 % of
        // the travel in its first six frames and then crept for another 0.6 s,
        // which reads as a jump cut followed by a stall: that was the stutter, and
        // no amount of frame rate fixed it. Stiffness 90 at a damping ratio of 0.9
        // spreads the travel over ~25 frames and still settles inside 0.7 s.
        let widthStiffness = isAnimatingExpansion ? 90.0 : 200.0
        let widthDamping = isAnimatingExpansion ? 17.0 : 28.3
        let heightStiffness = isAnimatingExpansion ? 78.0 : 170.0
        let heightDamping = isAnimatingExpansion ? 15.8 : 26.1

        let widthError = targetWindowSize.width - currentWindowSize.width
        let heightError = targetWindowSize.height - currentWindowSize.height

        // Spring force is stiffness * error, where error is target - current.
        velocity.width += (widthStiffness * widthError - widthDamping * velocity.width) * dt
        velocity.height += (heightStiffness * heightError - heightDamping * velocity.height) * dt
        currentWindowSize.width += velocity.width * dt
        currentWindowSize.height += velocity.height * dt

        // Half a point, not a fifth: the tail of the curve spends another 400 ms
        // covering a distance the pixel grid cannot even show, and holding the
        // display link and its activity token open that long buys nothing.
        let widthSettled = abs(widthError) < 0.5 && abs(velocity.width) < 4.0
        let heightSettled = abs(heightError) < 0.5 && abs(velocity.height) < 4.0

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
            // A steady 60 fps only beats 120 when the 120 really does have holes
            // in it, so the step down needs three genuine holes and the step back
            // up two clean animations — otherwise one bad animation pinned the
            // island at half rate for the rest of the session, on the charger too.
            // More than one frame in twenty, not two holes: an 80-frame animation
            // picks up a stray late vsync from nothing in particular, and judging
            // on the count alone made the rate flip on every other animation.
            if animationLateGaps > 2 && animationLateGaps * 20 > animationFrames {
                animationRate = .half
                cleanAnimations = 0
            } else if animationLateGaps == 0 {
                cleanAnimations += 1
                if animationRate == .half && cleanAnimations >= 3 {
                    animationRate = .full
                    cleanAnimations = 0
                }
            } else {
                cleanAnimations = 0
            }

            Diagnostics.record(
                "spring",
                "settled rate=" + animationStartRate.title
                    + " ms=" + String(format: "%.0f", (CACurrentMediaTime() - animationStartedAt) * 1000)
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
