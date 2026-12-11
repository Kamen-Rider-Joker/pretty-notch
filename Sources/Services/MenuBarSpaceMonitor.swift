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
    private var spaceTimer: Timer?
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
    private var lastSpace: String?

    /// A desktop switch swaps the whole menu bar, so it needs its own trigger.
    /// The fingerprint read is one SkyLight call with no cross-process traffic,
    /// which is cheap enough to sample twice a second.
    private static let spacePollInterval: TimeInterval = 0.5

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
    /// measuring an app that is no longer in front. Only after two seconds of
    /// stillness does one judgment run, about the app the user actually landed on.
    ///
    /// The price is that a crowded menu bar stays partly covered for those two
    /// seconds after a switch. That was measured as the better trade: the island
    /// appearing and disappearing twice is far more noticeable than it lingering.
    ///
    /// The incoming app's menus, status items and desktop all land within the
    /// first second, so a read taken earlier sees the bar that is on its way out.
    /// Nothing is read or published during this window: the island keeps the
    /// state it had before the switch, and the verdict that lands afterwards is
    /// the only one that moves it. A burst of switches keeps only the last.
    private static let switchSettleDelay: TimeInterval = 2.0

    /// Inset of the first menu (the Apple menu) from the display's left edge.
    private static let menuBarInset: CGFloat = 10

    func start() {
        guard !isStarted else { return }
        isStarted = true

        activeApplicationPID = NSWorkspace.shared.frontmostApplication?.processIdentifier

        if enabled {
            tick(reason: "launch")
            startSpaceTimer()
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

        installPowerObservers()
    }

    func stop() {
        isStarted = false
        isAsleep = false
        stopTimer()
        stopSpaceTimer()
        verificationTask?.cancel()
        verificationTask = nil
        activationTask?.cancel()
        activationTask = nil
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
            self.spaceObserver = nil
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
            lastSpace = nil
            tick(reason: "setting enabled")
            startSpaceTimer()
        } else {
            stopTimer()
            stopSpaceTimer()
            publish(false)
        }
    }

    /// There is no fixed poll. The menu bar only changes when the app in front
    /// changes or a desktop changes, and both of those have their own trigger, so
    /// a timer here would exist purely to race them: a ten second tick landing in
    /// the middle of a switch is exactly what used to judge a half-switched bar.
    /// The cost is that a status item that appears or disappears with no switch
    /// at all is noticed at the next switch instead of within ten seconds.
    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func startSpaceTimer() {
        guard spaceTimer == nil, !isAsleep else { return }
        let timer = Timer(timeInterval: Self.spacePollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pollActiveSpace()
            }
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        spaceTimer = timer
    }

    private func stopSpaceTimer() {
        spaceTimer?.invalidate()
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
        stopTimer()
        stopSpaceTimer()
    }

    private func resumeFromSleep() {
        guard isStarted, isAsleep else { return }
        isAsleep = false
        guard enabled else { return }
        lastSpace = nil
        startSpaceTimer()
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

    /// One read of both menu bar halves, published as soon as it lands.
    ///
    /// Returns nil when the read could not run: disabled, untrusted, or a
    /// previous read is still in flight.
    private func read(reason: String, applyVerdict: Bool = true) async -> Bool? {
        #if DEBUG
        if DebugSupport.wantsTickLog {
            print("TICK crowded-check t=\(String(format: "%.2f", ProcessInfo.processInfo.systemUptime))")
        }
        #endif

        let trusted = AXIsProcessTrusted()
        if trusted != lastTrusted {
            lastTrusted = trusted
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

        guard enabled else { return nil }
        if applyVerdict {
            publish(sample.crowded)
        }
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

    /// Holds the island's state still until the switch is over, then judges once.
    ///
    /// Every trigger goes through here — an app activation, a desktop change, the
    /// two space polls — and the quiet period is measured from the *last* signal:
    /// a switch that fires three triggers waits once, instead of being judged
    /// three times at three different moments. Nothing is read or published during
    /// the wait, so the island simply keeps the state it had before the switch,
    /// which is what it should do while the user is still moving.
    private func scheduleVerify(reason: String, delay: TimeInterval) {
        guard isStarted, enabled, !isAsleep else { return }
        let deadline = CACurrentMediaTime() + delay
        // A pending wait is only replaced by a later one: a desktop change during
        // an app switch must not shorten the app switch's own settle time.
        if activationTask != nil, deadline <= pendingVerifyDeadline { return }

        activationTask?.cancel()
        // The judgement in flight is measuring an app the user has already left,
        // so it is aborted rather than finished: its answer is about the past.
        // Nothing is queued either — the wait below starts over, and whatever app
        // the user ends up on is judged once, after the switching has stopped.
        if verificationTask != nil {
            Diagnostics.record("crowd", "verify aborted reason=" + reason)
            verificationTask?.cancel()
            verificationTask = nil
        }
        pendingVerifyDeadline = deadline
        guard delay > 0 else {
            activationTask = nil
            verify(reason: reason)
            return
        }
        activationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, self.isStarted, self.enabled, !self.isAsleep else {
                return
            }
            self.activationTask = nil
            self.verify(reason: reason)
        }
    }

    /// Re-reads until two verdicts in a row agree, so a read taken mid-transition
    /// cannot decide the outcome on its own.
    ///
    /// A verification in flight is never cancelled by a new trigger: it is asked
    /// to run once more when it finishes. Triggers arrive every second or so while
    /// the user is switching, and a verification needs three quarters of a second
    /// to agree with itself, so cancelling on every trigger starved it completely
    /// — the island then kept the state it had before, on an app whose verdict
    /// never landed. Staleness is handled where it belongs instead: a verdict is
    /// thrown away if the app in front is no longer the app it measured.
    private func verify(reason: String) {
        guard verificationTask == nil else {
            Diagnostics.record("crowd", "verify skipped reason=" + reason + " one in flight")
            return
        }
        Diagnostics.record("crowd", "verify start reason=" + reason)
        verificationTask = Task { @MainActor [weak self] in
            await self?.runVerification(reason: reason)
            self?.finishVerification()
        }
    }

    private func finishVerification() {
        verificationTask = nil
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
            guard let verdict = await read(reason: step, applyVerdict: false) else { continue }
            guard !Task.isCancelled else { return }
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

    // MARK: - Spaces

    /// The window server's current space per display, as one comparable string.
    ///
    /// No public API exposes the active space, and
    /// `NSWorkspace.activeSpaceDidChangeNotification` is not posted for every
    /// desktop switch, so the fingerprint comes straight from SkyLight. If a
    /// future system moves the symbol the monitor falls back to the notification
    /// alone and degrades to the ten second poll.
    private static let spaceFingerprint: (() -> String?)? = {
        guard
            let handle = dlopen(
                "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
                RTLD_LAZY
            ),
            let connectionSymbol = dlsym(handle, "CGSMainConnectionID"),
            let spacesSymbol = dlsym(handle, "CGSCopyManagedDisplaySpaces")
        else { return nil }

        let mainConnection = unsafeBitCast(
            connectionSymbol,
            to: (@convention(c) () -> UInt32).self
        )
        let managedSpaces = unsafeBitCast(
            spacesSymbol,
            to: (@convention(c) (UInt32) -> CFArray?).self
        )

        return {
            guard let displays = managedSpaces(mainConnection()) as? [[String: Any]] else {
                return nil
            }
            let current = displays.compactMap { display -> String? in
                guard let space = display["Current Space"] as? [String: Any],
                    let identifier = space["ManagedSpaceID"]
                else { return nil }
                return String(describing: identifier)
            }
            return current.isEmpty ? nil : current.joined(separator: ",")
        }
    }()

    private func pollActiveSpace() {
        guard let fingerprint = Self.spaceFingerprint?() else {
            Diagnostics.record("space", "fingerprint unavailable")
            stopSpaceTimer()
            return
        }
        guard let previous = lastSpace else {
            lastSpace = fingerprint
            Diagnostics.record("space", "fingerprint baseline " + fingerprint)
            return
        }
        guard previous != fingerprint else { return }

        lastSpace = fingerprint
        Diagnostics.record("space", "fingerprint " + previous + " -> " + fingerprint)
        scheduleVerify(
            reason: "space-fingerprint " + previous + "->" + fingerprint,
            delay: Self.switchSettleDelay
        )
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
