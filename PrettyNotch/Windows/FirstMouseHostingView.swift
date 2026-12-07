import SwiftUI

/// Hosting view that accepts the first click even when the panel is not key.
///
/// The notch panel is deliberately non-activating: hovering should never steal
/// focus from the current app. Without this override, the first click on a
/// transport button would only make the panel key and the user would have to
/// click twice.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}
