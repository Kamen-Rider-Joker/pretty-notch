import AppKit
import ApplicationServices
import Darwin

/// Detects whether the menu bar has enough free space for the compact island.
///
/// The menu bar is shared by the frontmost app's menus on the left and status items
/// on the right. When either side reaches the notch, the collapsed island would
/// cover content the user still needs, so the window controller hides it and leaves
/// only the hardware notch.
///
/// Reading those frames requires Accessibility permission. Without it the monitor
/// stays inert and reports "not crowded", keeping the island visible.
@MainActor
final class MenuBarSpaceMonitor {
    /// Called on the main queue when the crowding verdict changes.
    var onCrowdingChanged: ((Bool) -> Void)?
    /// Called on the main queue when Accessibility permission changes.
    var onAccessibilityChanged: ((Bool) -> Void)?

    private let queue = DispatchQueue(
        label: "com.yong.prettynotch.menu-bar-space",
        qos: .utility
    )
    private var timer: Timer?
    // AX can be blocked on an unresponsive app. Space checks have their own
    // serial queue so neither AX nor a slow SkyLight call stalls the other.
    private let spaceQueue = DispatchQueue(label: "com.yong.prettynotch.display-spaces", qos: .utility)
    private var spaceTimer: DispatchSourceTimer?
    private var spaceGeneration = 0
    private var screenObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private var powerObservers: [NSObjectProtocol] = []
    private var verificationTask: Task<Void, Never>?
    /// The pending re-check after an app or desktop switch, so a burst of
    /// switches costs one and none of them is judged mid-transition.
    private var activationTask: Task<Void, Never>?
    private var pendingVerifyDeadline: CFTimeInterval = 0

    private var enabled = true
    private var isStarted = false
    private var isAsleep = false
    private var isQuerying = false
    private var lastCrowded = false
    /// The app the system last reported as active. A menu bar owned by anything
    /// else is a reading taken mid-switch, and acting on it is what made the
    /// island retract and then come straight back.
    private var activeApplicationPID: pid_t?
    private var lastTrusted: Bool?

    /// Gaps between the re-reads that follow a menu bar change.
    ///
    /// A desktop switch keeps the outgoing space's menu bar on screen for the
    /// first few hundred milliseconds, and the incoming app may not answer
    /// accessibility queries yet. A single read taken then records the old
    /// verdict, and the next one only comes with the ten second poll — which is
    /// what made the island linger on a new, roomy desktop. Re-reading until two
    /// verdicts agree costs one extra read in the normal case and settles as
    /// soon as the menu bar does.
    private static let verificationGaps: [TimeInterval] = [0.3, 0.45, 0.6, 0.9, 1.3, 1.8]

    /// How long the switching has to be over before anything is judged — one
    /// value for app switches and desktop switches alike.
    ///
    /// This is the anti-flicker rule: while the user is moving, nothing is read,
    /// nothing is decided and the island keeps the state it had. A judgment that
    /// was already running when the next switch arrived is aborted, because it is
    /// measuring an app that is no longer in front. Only after a period of
    /// stillness does one judgment run, about the app the user actually landed on.
    ///
    /// The price is that a crowded menu bar stays partly covered briefly
    /// after a switch. That was measured as the better trade: the island
    /// appearing and disappearing twice is far more noticeable than it lingering.
    ///
    /// The incoming app's menus, status items and desktop all land within the
    /// first second, so a read taken earlier sees the bar that is on its way out.
    /// Nothing is read or published during this window: the island keeps the
    /// state it had before the switch, and the verdict that lands afterwards is
    /// the only one that moves it. A burst of switches keeps only the last.
    private static let switchSettleDelay: TimeInterval = 1.2

    /// Inset of the first menu (the Apple menu) from the display's left edge.
    nonisolated private static let menuBarInset: CGFloat = 10

    func start() {
        guard !isStarted else { return }
        isStarted = true

        activeApplicationPID = NSWorkspace.shared.frontmostApplication?.processIdentifier

        if enabled {
            tick(reason: "launch")
            startTimers()
        }

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app =
                notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let app { self.activeApplicationPID = app.processIdentifier }
                self.scheduleVerify(
                    reason: "activate " + (app?.localizedName ?? "?"),
                    delay: Self.switchSettleDelay
                )
            }
        }

        // Not every desktop switch posts this notification, which is why the
        // fingerprint timer exists as well. When it does arrive it is the
        // earliest signal available.
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleVerify(reason: "space-notification", delay: Self.switchSettleDelay)
            }
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }

        installPowerObservers()
    }

    func stop() {
        isStarted = false
        isAsleep = false
        stopTimers()
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
            self.spaceObserver = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        for observer in powerObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        powerObservers.removeAll()
    }

    func setEnabled(_ isEnabled: Bool) {
        guard enabled != isEnabled else { return }
        enabled = isEnabled
        guard isStarted else { return }

        if isEnabled {
            tick(reason: "setting enabled")
            startTimers()
        } else {
            stopTimers()
            publish(false)
        }
    }

    private func stopTimers() {
        stopSpaceTimer()
        timer?.invalidate()
        timer = nil
        activationTask?.cancel()
        activationTask = nil
        verificationTask?.cancel()
        verificationTask = nil
    }

    private func startTimers() {
        guard timer == nil, !isAsleep else { return }
        // Status items and AX permission can change without an app/Space switch.
        // Skip a periodic check when a switch is settling or already being read.
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(reason: "periodic") }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        if AXIsProcessTrusted() { startSpaceTimer() }
    }

    private func screensChanged() {
        guard isStarted, enabled, !isAsleep else { return }
        // Discard both the cached display keys and the old comparison baseline.
        // A reconfiguration itself needs verification even if all IDs match.
        stopSpaceTimer()
        if AXIsProcessTrusted() { startSpaceTimer() }
        scheduleVerify(reason: "screens", delay: Self.switchSettleDelay)
    }

    private func startSpaceTimer() {
        guard spaceTimer == nil, isStarted, enabled, !isAsleep,
            let reader = DisplaySpaceReader.makeSystemReader?()
        else { return }
        let generation = spaceGeneration
        spaceTimer = reader.startPolling(on: spaceQueue) { [weak self] update in
            // Cancellation cannot recall an update already queued on the main thread.
            guard let self, self.spaceGeneration == generation else { return }
            switch update {
            case .unavailable:
                Diagnostics.record("space", "fingerprint unavailable")
                self.stopSpaceTimer()
            case .baseline(let spaces):
                Diagnostics.record("space", "fingerprint baseline " + String(describing: spaces))
            case .changed(let previous, let current):
                Diagnostics.record("space", "fingerprint \(previous) -> \(current)")
                self.scheduleVerify(reason: "space-fingerprint", delay: Self.switchSettleDelay)
            case .unchanged:
                break
            }
        }
    }

    private func stopSpaceTimer() {
        spaceGeneration &+= 1
        spaceTimer?.cancel()
        spaceTimer = nil
    }

    // MARK: - Sleep

    /// With the display asleep there is no menu bar to collide with, and every
    /// tick would wake both this process and the accessibility server for
    /// nothing. The metric sampler already suspends itself on the same
    /// notifications; this monitor has to follow it.
    private func installPowerObservers() {
        guard powerObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        let sleeping: [NSNotification.Name] = [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.willSleepNotification,
        ]
        let waking: [NSNotification.Name] = [
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.didWakeNotification,
        ]

        for name in sleeping {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated {
                    self?.suspendForSleep()
                }
            }
            powerObservers.append(observer)
        }
        for name in waking {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated {
                    self?.resumeFromSleep()
                }
            }
            powerObservers.append(observer)
        }
    }

    private func suspendForSleep() {
        guard isStarted, !isAsleep else { return }
        isAsleep = true
        stopTimers()
    }

    private func resumeFromSleep() {
        guard isStarted, isAsleep else { return }
        isAsleep = false
        guard enabled else { return }
        startTimers()
        verify(reason: "wake")
    }

    func requestAccessibility() {
        let options =
            [
                kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
            ] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - Sampling

    /// Sample both halves. Verification decides whether to publish the result.
    ///
    /// Returns nil when the read could not run: disabled, untrusted, or a
    /// previous read is still in flight.
    private func read(reason: String) async -> Bool? {
        #if DEBUG
        if DebugSupport.wantsTickLog {
            print("TICK crowded-check t=\(String(format: "%.2f", ProcessInfo.processInfo.systemUptime))")
        }
        #endif

        let trusted = AXIsProcessTrusted()
        // The low-frequency check also recovers from a transient failure
        // while the display server is reconfiguring.
        if trusted, spaceTimer == nil { startSpaceTimer() }
        if trusted != lastTrusted {
            lastTrusted = trusted
            if !trusted { stopSpaceTimer() }
            onAccessibilityChanged?(trusted)
            Diagnostics.record("crowd", "accessibility=" + String(trusted))
        }

        guard enabled, trusted else {
            Diagnostics.record(
                "crowd",
                "read skipped reason=" + reason + " enabled=" + String(enabled)
                    + " trusted=" + String(trusted)
            )
            publish(false)
            return nil
        }
        guard !isQuerying else {
            Diagnostics.record("crowd", "read dropped reason=" + reason + " previous read in flight")
            return nil
        }

        let layout = NotchLayout.current()
        let screenFrame = layout.screenFrame
        let panelWidth = layout.collapsedWindowSize.width
        let owningApplication = NSWorkspace.shared.menuBarOwningApplication
        let frontmost = NSWorkspace.shared.frontmostApplication
        let expectedOwner = activeApplicationPID ?? frontmost?.processIdentifier
        // The owning application keeps reporting the app you just left for a
        // moment after a switch, and reading its menu bar is how a correct
        // "this new app is crowded" became "never mind, it is roomy": the verdict
        // was dropped and the island only retracted at the next ten second poll.
        // An owner that is not the frontmost app is not a reading, it is noise.
        if let owningApplication, let expectedOwner,
            owningApplication.processIdentifier != expectedOwner
        {
            Diagnostics.record(
                "crowd",
                "read inconclusive reason=" + reason
                    + " owner=" + (owningApplication.localizedName ?? "?")
                    + " expected=" + String(expectedOwner)
            )
            return nil
        }
        let barOwner = owningApplication ?? frontmost
        let menuBarOwner = barOwner?.processIdentifier
        let ownerDescription =
            barOwner.map { ($0.localizedName ?? "?") + "/" + String($0.processIdentifier) } ?? "nil"
        let pids = statusItemProcessIDs()
        let wasCrowded = lastCrowded
        let trace = Diagnostics.isEnabled

        isQuerying = true
        let sample: (crowded: Bool, detail: String) = await withCheckedContinuation {
            (continuation: CheckedContinuation<(crowded: Bool, detail: String), Never>) in
            queue.async {
                let result = Self.measure(
                    screenFrame: screenFrame,
                    menuBarOwner: ownerDescription,
                    menuBarOwnerPID: menuBarOwner,
                    panelWidth: panelWidth,
                    statusItemPIDs: pids,
                    wasCrowded: wasCrowded,
                    trace: trace
                )
                continuation.resume(returning: result)
            }
        }
        isQuerying = false

        Diagnostics.record("crowd", "read reason=" + reason + " " + sample.detail)

        guard enabled, isStarted, !isAsleep, !Task.isCancelled else { return nil }
        return sample.crowded
    }

    /// A one-off check, used at launch, on wake and when the setting is turned on.
    /// It stands down if a switch is settling, for the same reason the old poll
    /// did: a read taken mid-switch measures the bar that is on its way out.
    private func tick(reason: String) {
        guard activationTask == nil, verificationTask == nil else {
            Diagnostics.record("crowd", "check skipped reason=" + reason + " switch in flight")
            return
        }
        scheduleVerify(reason: reason, delay: 0)
    }

    /// The notification, activation and Space poll often describe one switch.
    /// Extend one pending wait until the last signal has had time to settle.
    private func scheduleVerify(reason: String, delay: TimeInterval) {
        guard isStarted, enabled, !isAsleep else { return }
        let deadline = CACurrentMediaTime() + delay
        if activationTask != nil {
            pendingVerifyDeadline = max(pendingVerifyDeadline, deadline)
            return
        }

        if verificationTask != nil {
            Diagnostics.record("crowd", "verify aborted reason=" + reason)
            verificationTask?.cancel()
            verificationTask = nil
        }
        guard delay > 0 else {
            verify(reason: reason)
            return
        }
        pendingVerifyDeadline = deadline
        activationTask = Task { @MainActor [weak self] in
            while let deadline = self?.pendingVerifyDeadline {
                let remaining = deadline - CACurrentMediaTime()
                if remaining <= 0 { break }
                do {
                    try await Task.sleep(for: .seconds(remaining))
                } catch {
                    return
                }
            }
            guard !Task.isCancelled, let self, self.isStarted, self.enabled, !self.isAsleep else { return }
            self.activationTask = nil
            self.verify(reason: reason)
        }
    }

    /// Re-reads until two verdicts in a row agree, so a read taken mid-transition
    /// cannot decide the outcome on its own.
    private func verify(reason: String) {
        guard verificationTask == nil else {
            Diagnostics.record("crowd", "verify skipped reason=" + reason + " one in flight")
            return
        }
        Diagnostics.record("crowd", "verify start reason=" + reason)
        verificationTask = Task { @MainActor [weak self] in
            await self?.runVerification(reason: reason)
            if !Task.isCancelled { self?.verificationTask = nil }
        }
    }

    private func runVerification(reason: String) async {
        let ownerAtStart = activeApplicationPID
        var previous: Bool?
        for (index, gap) in Self.verificationGaps.enumerated() {
            try? await Task.sleep(nanoseconds: UInt64(gap * 1_000_000_000))
            guard !Task.isCancelled else {
                Diagnostics.record("crowd", "verify cancelled reason=" + reason + " step=" + String(index))
                return
            }
            guard isStarted, enabled, !isAsleep else { return }
            let step = reason + " step" + String(index + 1)
            // Steps do not publish: a single read taken while the menu bar is
            // still rearranging used to retract the island and the next step
            // used to open it again. Only the agreed verdict reaches the island.
            guard let verdict = await read(reason: step) else {
                if lastTrusted == false { return }
                continue
            }
            guard !Task.isCancelled else { return }
            if reason == "periodic", verdict == lastCrowded { return }
            if verdict == previous {
                Diagnostics.record(
                    "crowd",
                    "verify settled reason=" + reason + " crowded=" + String(verdict)
                        + " steps=" + String(index + 1)
                )
                // The verdict describes the app that was in front when this
                // started. If the user has moved on, it is history, not a reading.
                guard activeApplicationPID == ownerAtStart else {
                    Diagnostics.record(
                        "crowd",
                        "verify dropped reason=" + reason + " app changed"
                            + " owner=" + (ownerAtStart.map { String($0) } ?? "nil")
                            + " now=" + (activeApplicationPID.map { String($0) } ?? "nil")
                    )
                    return
                }
                publish(verdict)
                return
            }
            previous = verdict
        }
        Diagnostics.record(
            "crowd",
            "verify exhausted reason=" + reason + " last=" + (previous.map { String($0) } ?? "nil")
        )
    }

    /// The only place the island hears about a verdict.
    ///
    /// Everything upstream of this has already required two reads to agree, and a
    /// read from a menu bar owned by an app that is not frontmost never gets here
    /// at all, so the island moves once per real change.
    private func publish(_ crowded: Bool) {
        guard lastCrowded != crowded else { return }
        lastCrowded = crowded
        Diagnostics.record("crowd", "publish crowded=" + String(crowded))
        onCrowdingChanged?(crowded)
    }

    private func statusItemProcessIDs() -> [pid_t] {
        let bundleIDs: Set<String> = [
            "com.apple.MenuBarAgent",
            "com.apple.systemuiserver",
            "com.apple.controlcenter",
        ]
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard let bundleID = app.bundleIdentifier, bundleIDs.contains(bundleID) else {
                return nil
            }
            return app.processIdentifier
        }
    }

    // MARK: - Accessibility queries

    /// One measurement of both menu bar halves.
    ///
    /// The detail string is only built while tracing: it is the exact set of
    /// numbers the verdict came from, which is what makes a wrong verdict
    /// explainable after the fact instead of guessable.
    nonisolated private static func measure(
        screenFrame: CGRect,
        menuBarOwner: String,
        menuBarOwnerPID: pid_t?,
        panelWidth: CGFloat,
        statusItemPIDs: [pid_t],
        wasCrowded: Bool,
        trace: Bool
    ) -> (crowded: Bool, detail: String) {
        let menuWidth = appMenuWidth(menuBarOwnerPID: menuBarOwnerPID)
        let statusLeft = statusItemLeftEdge(screenFrame: screenFrame, pids: statusItemPIDs)
        let panelMinX = screenFrame.midX - panelWidth / 2
        let panelMaxX = screenFrame.midX + panelWidth / 2
        let menuRight = menuWidth.map { screenFrame.minX + Self.menuBarInset + $0 }
        // Hysteresis: it takes only a 4 pt gap to declare the menu bar too full,
        // but 20 pt to clear the verdict again. Without it, the menu shifting a
        // few points while apps switch flips the verdict and blinks the island.
        let margin: CGFloat = wasCrowded ? 20 : 4
        let byMenu = menuRight.map { $0 + margin > panelMinX } ?? false
        let byStatus = statusLeft.map { $0 - margin < panelMaxX } ?? false
        let crowded = byMenu || byStatus

        guard trace else { return (crowded, "") }

        return (
            crowded,
            "owner=" + menuBarOwner
                + " menuWidth=" + points(menuWidth)
                + " menuRight=" + points(menuRight)
                + " panelMinX=" + points(panelMinX)
                + " statusLeft=" + points(statusLeft)
                + " panelMaxX=" + points(panelMaxX)
                + " margin=" + points(margin)
                + " byMenu=" + String(byMenu)
                + " byStatus=" + String(byStatus)
                + " wasCrowded=" + String(wasCrowded)
                + " crowded=" + String(crowded)
        )
    }

    nonisolated private static func points(_ value: CGFloat) -> String {
        String(format: "%.0f", value)
    }

    nonisolated private static func points(_ value: CGFloat?) -> String {
        value.map(points) ?? "nil"
    }

    /// Width of the menus the frontmost app puts on the bar.
    ///
    /// The bar belongs to the frontmost app of the current desktop, so its own
    /// accessibility menu bar is the only measurement that follows a desktop
    /// switch: hit testing a point in the bar is space blind, and it kept
    /// answering with the menu bar of an app the user had already left, so the
    /// verdict could never clear on a roomy desktop.
    ///
    /// Those items are not reported in screen coordinates. An app that is not
    /// currently drawing the bar — and, in practice, most apps — answers with the
    /// frames it last used, which can sit above the display or past its right
    /// edge: IntelliJ put its bar at y -169 and x 10…772 while a 1800 pt display
    /// showed the same items along the top. Only the span between the first and
    /// the last item survives, and the bar always starts at the display's left
    /// edge, so the span is what the collision test needs.
    nonisolated private static func appMenuWidth(menuBarOwnerPID: pid_t?) -> CGFloat? {
        guard let menuBarOwnerPID else { return nil }

        let application = AXUIElementCreateApplication(menuBarOwnerPID)
        // A misbehaving app must not hold the utility queue for seconds. The
        // query is an optimization; a timeout simply reports "not crowded".
        _ = AXUIElementSetMessagingTimeout(application, 0.5)
        guard let menuBarValue = copyValue(application, kAXMenuBarAttribute as CFString) else {
            return nil
        }
        return menuBarSpan(unsafeBitCast(menuBarValue, to: AXUIElement.self))
    }

    /// Distance from the left edge of the first menu to the right edge of the last.
    nonisolated private static func menuBarSpan(_ menuBar: AXUIElement) -> CGFloat? {
        guard let children = copyValue(menuBar, kAXChildrenAttribute as CFString) as? [AXUIElement] else {
            return nil
        }

        var left = CGFloat.greatestFiniteMagnitude
        var right = -CGFloat.greatestFiniteMagnitude
        for child in children {
            guard let frame = frame(of: child), frame.height > 0, frame.width > 0 else { continue }
            left = min(left, frame.minX)
            right = max(right, frame.maxX)
        }
        guard right > left else { return nil }
        return right - left
    }

    nonisolated private static func statusItemLeftEdge(screenFrame: CGRect, pids: [pid_t]) -> CGFloat? {
        var bestLeft: CGFloat?
        var bestChildCount = 0

        for pid in pids {
            let app = AXUIElementCreateApplication(pid)
            _ = AXUIElementSetMessagingTimeout(app, 0.5)
            guard let windows = copyValue(app, kAXWindowsAttribute as CFString) as? [AXUIElement] else {
                continue
            }

            for window in windows {
                guard let windowFrame = frame(of: window),
                    abs(windowFrame.width - screenFrame.width) < 40,
                    windowFrame.height > 10,
                    windowFrame.height < 60,
                    let children = copyValue(window, kAXChildrenAttribute as CFString) as? [AXUIElement],
                    children.count > bestChildCount
                else { continue }

                var left: CGFloat?
                for child in children {
                    guard let childFrame = frame(of: child),
                        childFrame.width > 2,
                        childFrame.width < screenFrame.width * 0.5,
                        childFrame.height > 10,
                        childFrame.height < 60,
                        childFrame.minX > screenFrame.minX + 60
                    else { continue }
                    left = min(left ?? .greatestFiniteMagnitude, childFrame.minX)
                }

                if let left {
                    bestLeft = left
                    bestChildCount = children.count
                }
            }
        }
        return bestLeft
    }

    nonisolated private static func frame(of element: AXUIElement) -> CGRect? {
        guard let positionRef = copyValue(element, kAXPositionAttribute as CFString),
            let sizeRef = copyValue(element, kAXSizeAttribute as CFString)
        else { return nil }

        let positionValue = unsafeBitCast(positionRef, to: AXValue.self)
        let sizeValue = unsafeBitCast(sizeRef, to: AXValue.self)
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &position),
            AXValueGetValue(sizeValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: position, size: size)
    }

    nonisolated private static func copyValue(_ element: AXUIElement, _ attribute: CFString) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return value
    }
}
