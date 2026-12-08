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

    private var interactionTimer: Timer?
    private var animationTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []

    private var currentWindowSize: CGSize
    private var targetWindowSize: CGSize
    private var velocity = CGSize.zero
    private var lastAnimationTick: CFTimeInterval = 0
    private var isAnimatingExpansion = false

    private var outsideSince: Date?
    private var lastCollapsedAt = Date.distantPast
    private var suppressHoverUntilPointerExit = false
    private var isOrderedOutForCrowding = false
    private var isCrowdingHiding = false
    private var crowdingDecisionTask: Task<Void, Never>?
    private var pendingCrowdingShouldHide: Bool?
    private var targetExpanded = false
    private var hasStarted = false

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
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Lifecycle

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        panel.setFrame(layout.frame(forWindowSize: currentWindowSize), display: false)
        panel.orderFrontRegardless()

        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pollPointer()
            }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        interactionTimer = timer
    }

    func stop() {
        cancelCrowdingDecision()
        interactionTimer?.invalidate()
        interactionTimer = nil
        animationTimer?.invalidate()
        animationTimer = nil
        cancellables.removeAll()
        panel.orderOut(nil)
    }

    // MARK: - Expansion

    func expand() {
        suppressHoverUntilPointerExit = false
        guard !targetExpanded else { return }

        cancelCrowdingDecision()
        isCrowdingHiding = false
        panel.ignoresMouseEvents = false

        if isOrderedOutForCrowding {
            isOrderedOutForCrowding = false
            currentWindowSize = layout.crowdedWindowSize
            panel.setFrame(layout.frame(forWindowSize: currentWindowSize), display: false)
            panel.orderFrontRegardless()
        }

        targetExpanded = true
        model.isExpanded = true
        outsideSince = nil
        isAnimatingExpansion = true
        targetWindowSize = layout.expandedWindowSize(showingNowPlaying: model.track != nil)
        startFrameAnimation()
    }

    func collapse(force: Bool = false) {
        if force {
            model.isPinned = false
            // The pointer is usually still over the close button after a forced
            // collapse. Wait for it to leave before hover can reopen the panel.
            suppressHoverUntilPointerExit = true
        }
        guard force || !model.isPinned else { return }
        guard targetExpanded || currentWindowSize != layout.collapsedWindowSize else { return }

        targetExpanded = false
        model.isExpanded = false
        outsideSince = nil
        lastCollapsedAt = Date()
        isAnimatingExpansion = false
        targetWindowSize = layout.collapsedWindowSize
        updateCrowdingVisibility(expanded: false)
        startFrameAnimation()
    }

    /// Closes the island without animating, used before a settings window appears
    /// so the panel never sits on top of it.
    func collapseImmediately() {
        model.isPinned = false
        guard targetExpanded || model.isExpanded || currentWindowSize != layout.collapsedWindowSize else {
            return
        }

        targetExpanded = false
        model.isExpanded = false
        outsideSince = nil
        lastCollapsedAt = Date()
        isAnimatingExpansion = false
        animationTimer?.invalidate()
        animationTimer = nil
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
        model.$isPinned
            .dropFirst()
            .sink { [weak self] isPinned in
                guard let self, isPinned else { return }
                self.expand()
            }
            .store(in: &cancellables)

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
        let currentlyHidden = isOrderedOutForCrowding || isCrowdingHiding

        guard shouldHide != currentlyHidden else {
            cancelCrowdingDecision()
            return
        }
        scheduleCrowdingDecision(shouldHide: shouldHide)
    }

    /// Waits 1 s before reacting, so a menu bar that briefly fills and clears
    /// does not make the compact bar flicker in and out.
    private func scheduleCrowdingDecision(shouldHide: Bool) {
        if crowdingDecisionTask != nil, pendingCrowdingShouldHide == shouldHide {
            return
        }

        crowdingDecisionTask?.cancel()
        pendingCrowdingShouldHide = shouldHide
        crowdingDecisionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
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
        guard expected == shouldHide else { return }

        if shouldHide {
            panel.ignoresMouseEvents = true
            guard !isOrderedOutForCrowding else { return }
            guard !isCrowdingHiding || targetWindowSize != layout.crowdedWindowSize else { return }

            isCrowdingHiding = true
            targetWindowSize = layout.crowdedWindowSize
            startFrameAnimation()
        } else {
            guard !targetExpanded, !model.isExpanded else { return }
            panel.ignoresMouseEvents = false
            guard isOrderedOutForCrowding || isCrowdingHiding else { return }

            isCrowdingHiding = false
            if isOrderedOutForCrowding {
                isOrderedOutForCrowding = false
                currentWindowSize = layout.crowdedWindowSize
                panel.setFrame(layout.frame(forWindowSize: currentWindowSize), display: false)
                panel.orderFrontRegardless()
            }

            targetWindowSize = layout.collapsedWindowSize
            startFrameAnimation()
        }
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

        cancelCrowdingDecision()
        animationTimer?.invalidate()
        animationTimer = nil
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

    private func pollPointer() {
        let location = NSEvent.mouseLocation
        let now = Date()

        if model.isPinned {
            if !targetExpanded {
                expand()
            }
            return
        }

        if targetExpanded {
            let hotZone = layout.expandedHotZone(showingNowPlaying: model.track != nil)
            if hotZone.contains(location) {
                outsideSince = nil
            } else {
                if outsideSince == nil {
                    outsideSince = now
                }
                if let outsideSince, now.timeIntervalSince(outsideSince) > 0.38 {
                    collapse()
                }
            }
        } else {
            guard model.hoverToExpand else { return }

            if suppressHoverUntilPointerExit {
                if layout.collapsedHotZone.contains(location) {
                    return
                }
                suppressHoverUntilPointerExit = false
            }

            guard now.timeIntervalSince(lastCollapsedAt) > 0.45 else { return }
            if layout.collapsedHotZone.contains(location) {
                expand()
            }
        }
    }

    // MARK: - Spring animation

    private func startFrameAnimation() {
        if model.reduceMotion {
            settleFrameAnimation()
            return
        }

        guard animationTimer == nil else {
            lastAnimationTick = CACurrentMediaTime()
            return
        }

        lastAnimationTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stepFrameAnimation()
            }
        }
        timer.tolerance = 0.001
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func stepFrameAnimation() {
        let now = CACurrentMediaTime()
        let dt = min(max(now - lastAnimationTick, 1.0 / 1000.0), 1.0 / 30.0)
        lastAnimationTick = now

        // Expansion gets a touch of overshoot; collapse uses near-critical damping
        // so the panel disappears without wobbling over the menu bar.
        let widthStiffness = isAnimatingExpansion ? 300.0 : 430.0
        let widthDamping = isAnimatingExpansion ? 27.0 : 44.0
        let heightStiffness = isAnimatingExpansion ? 250.0 : 380.0
        let heightDamping = isAnimatingExpansion ? 25.0 : 41.0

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

        applyWindowSize(currentWindowSize)
    }

    private func settleFrameAnimation() {
        currentWindowSize = targetWindowSize
        velocity = .zero
        applyWindowSize(currentWindowSize)
        animationTimer?.invalidate()
        animationTimer = nil

        if isCrowdingHiding {
            isCrowdingHiding = false
            isOrderedOutForCrowding = true
            panel.orderOut(nil)
        }
    }

    private func applyWindowSize(_ size: CGSize) {
        panel.setFrame(layout.frame(forWindowSize: size), display: true)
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
