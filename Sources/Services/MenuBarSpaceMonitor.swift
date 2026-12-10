import AppKit
import ApplicationServices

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
    private var activationObserver: NSObjectProtocol?
    private var powerObservers: [NSObjectProtocol] = []
    private var enabled = true
    private var isStarted = false
    private var isAsleep = false
    private var isQuerying = false
    private var lastCrowded = false
    private var lastTrusted: Bool?

    /// Every tick is a handful of cross-process accessibility reads — the most
    /// expensive thing this app does while idle — and the menu bar only shifts
    /// when an app changes or a status item appears. Ten seconds plus the
    /// activation tick below covers both at half the idle cost of the old
    /// 4.5 s cadence; the only price is noticing a pure status-item change
    /// within ten seconds instead of five.
    private static let pollInterval: TimeInterval = 10

    func start() {
        guard !isStarted else { return }
        isStarted = true

        if enabled {
            tick()
            startTimer()
        }

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard let self, self.isStarted, self.enabled, !self.isAsleep else { return }
                self.tick()
            }
        }

        installPowerObservers()
    }

    func stop() {
        isStarted = false
        isAsleep = false
        stopTimer()
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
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
            tick()
            startTimer()
        } else {
            stopTimer()
            publish(false)
        }
    }

    private func startTimer() {
        guard timer == nil, !isAsleep else { return }
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        timer.tolerance = 2.0
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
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
    }

    private func resumeFromSleep() {
        guard isStarted, isAsleep else { return }
        isAsleep = false
        guard enabled else { return }
        startTimer()
        tick()
    }

    func requestAccessibility() {
        let options =
            [
                kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
            ] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - Sampling

    private func tick() {
        #if DEBUG
        if DebugSupport.wantsTickLog {
            print("TICK crowded-check t=\(String(format: "%.2f", ProcessInfo.processInfo.systemUptime))")
        }
        #endif

        let trusted = AXIsProcessTrusted()
        if trusted != lastTrusted {
            lastTrusted = trusted
            onAccessibilityChanged?(trusted)
        }

        guard enabled, trusted else {
            publish(false)
            return
        }
        guard !isQuerying else { return }

        let layout = NotchLayout.current()
        let screenFrame = layout.screenFrame
        let panelWidth = layout.collapsedWindowSize.width
        let menuBarY = accessibilityMenuBarY(for: screenFrame)
        let pids = statusItemProcessIDs()
        let wasCrowded = lastCrowded

        isQuerying = true
        queue.async { [weak self] in
            let crowded = Self.isCrowded(
                screenFrame: screenFrame,
                menuBarY: menuBarY,
                panelWidth: panelWidth,
                statusItemPIDs: pids,
                wasCrowded: wasCrowded
            )

            Task { @MainActor in
                guard let self else { return }
                self.isQuerying = false
                guard self.enabled else { return }
                self.publish(crowded)
            }
        }
    }

    private func publish(_ crowded: Bool) {
        guard lastCrowded != crowded else { return }
        lastCrowded = crowded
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

    /// Converts the AppKit screen top to the top-left-origin coordinates used by AX.
    private func accessibilityMenuBarY(for screenFrame: CGRect) -> CGFloat {
        guard let primary = NSScreen.screens.first else { return 20 }
        return primary.frame.maxY - (screenFrame.maxY - 20)
    }

    // MARK: - Accessibility queries

    nonisolated private static func isCrowded(
        screenFrame: CGRect,
        menuBarY: CGFloat,
        panelWidth: CGFloat,
        statusItemPIDs: [pid_t],
        wasCrowded: Bool
    ) -> Bool {
        guard let appMenuRight = appMenuRightEdge(screenFrame: screenFrame, menuBarY: menuBarY) else {
            return false
        }

        let statusLeft = statusItemLeftEdge(screenFrame: screenFrame, pids: statusItemPIDs)
        let panelMinX = screenFrame.midX - panelWidth / 2
        let panelMaxX = screenFrame.midX + panelWidth / 2
        // Hysteresis: it takes only a 4 pt gap to declare the menu bar too full,
        // but 20 pt to clear the verdict again. Without it, the menu shifting a
        // few points while apps switch flips the verdict and blinks the island.
        let margin: CGFloat = wasCrowded ? 20 : 4

        if appMenuRight + margin > panelMinX {
            return true
        }
        if let statusLeft, statusLeft - margin < panelMaxX {
            return true
        }
        return false
    }

    nonisolated private static func appMenuRightEdge(screenFrame: CGRect, menuBarY: CGFloat) -> CGFloat? {
        let systemWide = AXUIElementCreateSystemWide()
        // A misbehaving app must not hold the utility queue for seconds. The
        // query is an optimization; a timeout simply reports "not crowded".
        _ = AXUIElementSetMessagingTimeout(systemWide, 0.5)
        let probeOffsets: [CGFloat] = [40, 80, 140, 220]

        for offset in probeOffsets {
            let probeX = screenFrame.minX + offset
            var elementRef: AXUIElement?
            let result = AXUIElementCopyElementAtPosition(
                systemWide,
                Float(probeX),
                Float(menuBarY),
                &elementRef
            )
            guard result == .success, let element = elementRef else { continue }

            var current: AXUIElement? = element
            for _ in 0..<8 {
                guard let currentElement = current else { break }
                if role(of: currentElement) == "AXMenuBar" {
                    return menuBarRightEdge(currentElement)
                }
                if let parentValue = copyValue(currentElement, kAXParentAttribute as CFString) {
                    current = unsafeBitCast(parentValue, to: AXUIElement.self)
                } else {
                    current = nil
                }
            }
        }
        return nil
    }

    nonisolated private static func menuBarRightEdge(_ menuBar: AXUIElement) -> CGFloat? {
        guard let children = copyValue(menuBar, kAXChildrenAttribute as CFString) as? [AXUIElement] else {
            return nil
        }

        var rightEdge: CGFloat = 0
        var foundItem = false
        for child in children {
            guard let frame = frame(of: child), frame.height > 0, frame.width > 0 else { continue }
            rightEdge = max(rightEdge, frame.maxX)
            foundItem = true
        }
        return foundItem ? rightEdge : nil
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

    nonisolated private static func role(of element: AXUIElement) -> String? {
        copyValue(element, kAXRoleAttribute as CFString) as? String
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
