import AppKit

/// A menu-bar-only application entry point.
///
/// We deliberately avoid the SwiftUI App scene lifecycle: the notch overlay is a
/// borderless NSPanel that must exist independently of any standard window. Running
/// NSApplication directly keeps startup predictable and prevents a Dock icon.
@main
enum PrettyNotchApp {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate

        #if DEBUG
        // Development-only flag: makes the app visible to UI automation tools.
        if CommandLine.arguments.contains("--regular") {
            application.setActivationPolicy(.regular)
        } else {
            application.setActivationPolicy(.accessory)
        }
        #else
        application.setActivationPolicy(.accessory)
        #endif

        application.run()
    }
}
