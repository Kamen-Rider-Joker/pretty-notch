import AppKit

/// A borderless, non-activating panel that floats above the menu bar.
///
/// It intentionally never becomes the main window. The notch surface is an
/// accessory to whatever the user is doing, not a destination that steals focus.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Keep the panel pinned to its computed top-center frame instead of letting
    /// AppKit nudge it below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
