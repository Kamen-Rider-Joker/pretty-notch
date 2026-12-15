import AppKit
import Foundation

/// Keeps the island out of the desktop switch by giving it a space of its own.
///
/// Joining every space is not enough. A window that declares `.canJoinAllSpaces`
/// still takes part in the slide itself: switching desktops animates it together
/// with the outgoing space, so the whole 660 pt island is dragged across the
/// screen, cut by both screen edges, and only settles once the slide ends. All the
/// public knobs — `.stationary`, `.fullScreenAuxiliary`, the window level — were
/// measured and none of them changes that.
///
/// What does change it is the trick the notification centre uses to float above
/// every desktop: create a SkyLight space, give it an absolute level above the
/// desktop, show it, and move the panel into it *while removing it from the
/// normal spaces*. The panel then belongs to no desktop, so there is nothing for
/// the switch animation to carry.
///
/// Every symbol is resolved at runtime and the whole thing is a no-op on failure,
/// which leaves the app with exactly the behaviour it had before.
@MainActor
enum SkyLightSpace {
    private typealias MainConnectionID = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SpaceSetAbsoluteLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias SpaceAddWindows = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

    /// Where the private space sits in the window server's stack.
    ///
    /// Above the desktop is all the island needs — enough to stay over the menu bar
    /// and a full-screen app on a desktop it does not belong to. Anything at or
    /// above 300 is the lock screen and the notification centre that draws over it,
    /// and a notch overlay has no business being visible behind a locked screen, so
    /// this takes the lowest documented level above zero (the setup assistant's).
    private static let absoluteLevel: Int32 = 100

    private struct Functions {
        let mainConnection: MainConnectionID
        let createSpace: SpaceCreate
        let setLevel: SpaceSetAbsoluteLevel
        let showSpaces: ShowSpaces
        let addWindows: SpaceAddWindows
    }

    private static var functions: Functions?
    private static var didResolve = false
    private static var connection: Int32 = 0
    private static var space: Int32?

    /// Moves the panel into the private space. Safe to call once per launch, after
    /// the window is on screen and has a window number.
    static func adopt(_ window: NSWindow) {
        guard ensureSpace() else { return }
        guard let space, let functions else { return }

        let result = functions.addWindows(
            connection,
            space,
            [window.windowNumber] as CFArray,
            7
        )
        Diagnostics.record(
            "space",
            "adopt window=" + String(window.windowNumber) + " result=" + String(result)
        )
    }

    private static func ensureSpace() -> Bool {
        if let space { return space > 0 }
        guard let functions = resolve() else { return false }

        let connection = functions.mainConnection()
        let space = functions.createSpace(connection, 1, 0)
        guard space > 0 else {
            Diagnostics.record("space", "create failed")
            return false
        }

        let level = functions.setLevel(connection, space, absoluteLevel)
        let shown = functions.showSpaces(connection, [space] as CFArray)
        Diagnostics.record(
            "space",
            "created space=" + String(space) + " level=" + String(absoluteLevel)
                + " levelResult=" + String(level) + " shown=" + String(shown)
        )

        Self.connection = connection
        Self.space = space
        return true
    }

    private static func resolve() -> Functions? {
        guard !didResolve else { return functions }
        didResolve = true

        guard
            let handle = dlopen(
                "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
                RTLD_LAZY
            )
        else { return nil }

        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: T.self)
        }

        guard
            let mainConnection = symbol("SLSMainConnectionID", as: MainConnectionID.self),
            let createSpace = symbol("SLSSpaceCreate", as: SpaceCreate.self),
            let setLevel = symbol("SLSSpaceSetAbsoluteLevel", as: SpaceSetAbsoluteLevel.self),
            let showSpaces = symbol("SLSShowSpaces", as: ShowSpaces.self),
            let addWindows = symbol(
                "SLSSpaceAddWindowsAndRemoveFromSpaces",
                as: SpaceAddWindows.self
            )
        else {
            Diagnostics.record("space", "symbols unavailable")
            return nil
        }

        let resolved = Functions(
            mainConnection: mainConnection,
            createSpace: createSpace,
            setLevel: setLevel,
            showSpaces: showSpaces,
            addWindows: addWindows
        )
        functions = resolved
        return resolved
    }
}
