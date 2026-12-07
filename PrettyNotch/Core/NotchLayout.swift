import AppKit

/// Geometry for the notch overlay in global screen coordinates.
///
/// The visible island floats four points below the screen's top edge. Keeping the
/// window exactly the size of the island means there is no shadow margin and no
/// invisible click-catching frame around the rounded surface.
struct NotchLayout: Equatable {
    static let topInset: CGFloat = 4
    static let maximumExpandedWidth: CGFloat = 660
    static let expandedHeight: CGFloat = 396

    let screenFrame: CGRect
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let collapsedWidth: CGFloat
    let expandedWidth: CGFloat

    var collapsedVisibleSize: CGSize {
        CGSize(width: collapsedWidth, height: max(notchHeight, 34))
    }

    var expandedVisibleSize: CGSize {
        CGSize(
            width: expandedWidth,
            height: min(Self.expandedHeight, screenFrame.height - 80)
        )
    }

    var collapsedWindowSize: CGSize {
        windowSize(forVisible: collapsedVisibleSize)
    }

    var expandedWindowSize: CGSize {
        windowSize(forVisible: expandedVisibleSize)
    }

    /// Interaction area while collapsed. Includes the physical notch itself, which
    /// sits partly above the floating pill.
    var collapsedHotZone: CGRect {
        let visible = visibleScreenRect(expanded: false)
        let barHeight = max(notchHeight, 34)
        let notchBand = CGRect(
            x: visible.minX,
            y: screenFrame.maxY - Self.topInset - barHeight,
            width: visible.width,
            height: Self.topInset + barHeight
        )
        return visible.insetBy(dx: -10, dy: -8).union(notchBand)
    }

    /// Interaction area while expanded. A little padding prevents flicker at the edge.
    var expandedHotZone: CGRect {
        visibleScreenRect(expanded: true).insetBy(dx: -10, dy: -10)
    }

    func visibleScreenRect(expanded: Bool) -> CGRect {
        let size = expanded ? expandedVisibleSize : collapsedVisibleSize
        return CGRect(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.maxY - Self.topInset - size.height,
            width: size.width,
            height: size.height
        )
    }

    func windowSize(forVisible size: CGSize) -> CGSize {
        CGSize(width: size.width, height: Self.topInset + size.height)
    }

    func frame(forWindowSize size: CGSize) -> CGRect {
        CGRect(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }

    // MARK: - Screen discovery

    /// Prefers a built-in display with a camera housing, then falls back to the main screen.
    static func current() -> NotchLayout {
        guard let screen = preferredScreen else {
            return NotchLayout(
                screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                notchWidth: 0,
                notchHeight: 34,
                collapsedWidth: 300,
                expandedWidth: maximumExpandedWidth
            )
        }

        let safeTop = screen.safeAreaInsets.top
        var notchWidth: CGFloat = 0

        if safeTop > 0,
            let left = screen.auxiliaryTopLeftArea,
            let right = screen.auxiliaryTopRightArea
        {
            notchWidth = max(0, screen.frame.width - left.width - right.width)
        }

        // Tiny gaps are frequently reported on external displays; treat those as "no notch".
        if notchWidth < 40 {
            notchWidth = 0
        }

        let notchHeight = notchWidth > 0 ? max(safeTop, 30) : 34
        let collapsedWidth =
            notchWidth > 0
            ? max(notchWidth + 150, 320)
            : 300
        let expandedWidth = min(maximumExpandedWidth, max(520, screen.frame.width - 120))

        return NotchLayout(
            screenFrame: screen.frame,
            notchWidth: notchWidth,
            notchHeight: notchHeight,
            collapsedWidth: min(collapsedWidth, screen.frame.width - 80),
            expandedWidth: expandedWidth
        )
    }

    private static var preferredScreen: NSScreen? {
        NSScreen.screens.first { screen in
            screen.safeAreaInsets.top > 0 && screen.auxiliaryTopLeftArea != nil
        } ?? NSScreen.main ?? NSScreen.screens.first
    }
}
