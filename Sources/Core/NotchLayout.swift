import AppKit

/// Geometry for the notch overlay in global screen coordinates.
///
/// The visible island hangs directly from the screen's top edge so its black
/// surface merges with the camera housing. Keeping the window exactly the size of
/// the island means there is no shadow margin and no invisible click-catching
/// frame around the rounded surface.
struct NotchLayout: Equatable {
    static let maximumExpandedWidth: CGFloat = 660
    static let expandedHeight: CGFloat = 376

    /// How far the compact bar unfurls below the notch to announce a new track.
    static let peekExtraHeight: CGFloat = 34
    static let compactExpandedHeight: CGFloat = 234

    /// Bottom-corner radius of the compact bar. The hardware notch uses a small
    /// radius rather than a full capsule; matching it keeps the black bar from
    /// looking rounder than the cutout.
    static let collapsedCornerRadius: CGFloat = 14

    /// Concave shoulder radius where the island blends into the screen's top edge.
    /// The window is wider than the content by this amount on each side so the
    /// visible surface can flare smoothly instead of ending in a hard 90° corner.
    static let topSeamRadius: CGFloat = 18

    /// A small version of the same shoulder keeps the compact tab from meeting
    /// the screen edge at a hard 90° corner.
    static let collapsedSeamRadius: CGFloat = 12

    let screenFrame: CGRect
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let collapsedWidth: CGFloat
    let expandedWidth: CGFloat

    var collapsedVisibleSize: CGSize {
        CGSize(width: collapsedWidth, height: max(notchHeight, 34))
    }

    func expandedVisibleSize(showingNowPlaying: Bool) -> CGSize {
        let base = showingNowPlaying ? Self.expandedHeight : Self.compactExpandedHeight
        return CGSize(
            width: expandedWidth,
            height: min(base, screenFrame.height - 80)
        )
    }

    var collapsedWindowSize: CGSize {
        collapsedVisibleSize
    }

    /// A one-line announcement: the same width as the compact bar, one row taller,
    /// so the wings never move and the island just drops a tab under the notch.
    var peekWindowSize: CGSize {
        CGSize(
            width: collapsedVisibleSize.width,
            height: collapsedVisibleSize.height + Self.peekExtraHeight
        )
    }

    /// The width the compact bar retracts to when the menu bar is full: just the
    /// camera housing. If the display has no notch, retract to a single point.
    var crowdedWindowSize: CGSize {
        CGSize(
            width: max(1, notchWidth),
            height: collapsedVisibleSize.height
        )
    }

    func expandedWindowSize(showingNowPlaying: Bool) -> CGSize {
        let visible = expandedVisibleSize(showingNowPlaying: showingNowPlaying)
        return CGSize(
            width: visible.width + Self.topSeamRadius * 2,
            height: visible.height
        )
    }

    /// Interaction area while collapsed. The compact tab already spans the
    /// physical notch, so a small padding keeps hover stable at its edges.
    var collapsedHotZone: CGRect {
        visibleScreenRect(expanded: false).insetBy(dx: -10, dy: -8)
    }

    /// Interaction area while expanded. A little padding prevents flicker at the edge.
    func expandedHotZone(showingNowPlaying: Bool) -> CGRect {
        visibleScreenRect(expanded: true, showingNowPlaying: showingNowPlaying)
            .insetBy(dx: -10, dy: -10)
    }

    func visibleScreenRect(expanded: Bool, showingNowPlaying: Bool = true) -> CGRect {
        let size =
            expanded
            ? expandedWindowSize(showingNowPlaying: showingNowPlaying)
            : collapsedWindowSize
        return CGRect(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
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
