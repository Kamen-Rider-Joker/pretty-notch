import AppKit
import XCTest

@testable import PrettyNotch

final class WindowAndLogTests: XCTestCase {
    #if DEBUG
    @MainActor
    func testExpandedHeightTracksMusicAppearingAndDisappearing() {
        // Construct a hidden panel without starting pointer tracking or adopting a Space.
        _ = NSApplication.shared
        let model = AppModel()
        let controller = NotchWindowController(model: model)
        defer { controller.stop() }
        controller.expand()
        let compactHeight = controller.targetWindowSize.height
        model.updateNowPlaying(DebugSupport.makeDemoTrack())
        XCTAssertGreaterThan(controller.targetWindowSize.height, compactHeight)
        model.updateNowPlaying(nil)
        XCTAssertEqual(controller.targetWindowSize.height, compactHeight)
    }
    #endif

    @MainActor
    func testLastPointerMovementIsSampledWhenMotionStops() async {
        let throttle = PointerThrottle()
        let entered = expectation(description: "entered hot zone")
        var inside = false
        let sample = {
            if inside { entered.fulfill() }
        }
        throttle.submit(sample)
        inside = true
        throttle.submit(sample)
        await fulfillment(of: [entered], timeout: 1)
    }

    func testLogRotatesWhileOpenAndKeepsLatestArchive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("test.log")
        let writer = DiagnosticLogWriter(url: url, maximumBytes: 6)
        for line in ["aa\n", "bb\n", "cc\n", "dd\n", "ee\n"] {
            writer.append(Data(line.utf8))
        }
        writer.close()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "ee\n")
        let archive = root.appendingPathComponent("test.1.log")
        XCTAssertEqual(try String(contentsOf: archive, encoding: .utf8), "cc\ndd\n")
    }
}
