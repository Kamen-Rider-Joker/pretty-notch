import Foundation
import XCTest

@testable import PrettyNotch

final class DisplaySpaceReaderTests: XCTestCase {
    private func snapshot(_ spaces: [(String, UInt64)]) -> Unmanaged<CFArray> {
        let rows: [[String: Any]] = spaces.map { display, space in
            ["Display Identifier": display, "Current Space": ["ManagedSpaceID": space]]
        }
        return .passRetained(rows as CFArray)
    }

    func testSecondDisplayChangeUsesCachedIdentifiersAndOnlySignalsOnce() {
        var copies = 0
        var external: UInt64 = 12
        let reader = DisplaySpaceReader(
            copyDisplays: {
                copies += 1
                return self.snapshot([("A", 10), ("B", 12)])
            },
            currentSpace: { $0 == "A" ? 10 : external }
        )
        XCTAssertEqual(reader.poll(), .baseline([10, 12]))
        XCTAssertEqual(reader.poll(), .unchanged)
        external = 13
        XCTAssertEqual(reader.poll(), .changed([10, 12], [10, 13]))
        XCTAssertEqual(reader.poll(), .unchanged)
        XCTAssertEqual(copies, 1)
    }

    func testInvalidFastReadRefreshesDisplaysWithoutPublishingAPartialResult() {
        var copies = 0
        let reader = DisplaySpaceReader(
            copyDisplays: {
                copies += 1
                return self.snapshot(copies == 1 ? [("A", 10), ("B", 12)] : [("A", 10), ("C", 17)])
            },
            currentSpace: { ["A": 10, "C": 17][$0] ?? 0 }
        )
        XCTAssertEqual(reader.poll(), .baseline([10, 12]))
        XCTAssertEqual(reader.poll(), .changed([10, 12], [10, 17]))
        XCTAssertEqual(reader.poll(), .unchanged)
        XCTAssertEqual(copies, 2)
    }

    func testMissingFastSymbolFallsBackAndIgnoresDisplayReordering() {
        var rows: [(String, UInt64)] = [("A", 5), ("B", 8)]
        let reader = DisplaySpaceReader(copyDisplays: { self.snapshot(rows) }, currentSpace: nil)
        XCTAssertEqual(reader.poll(), .baseline([5, 8]))
        rows.reverse()
        XCTAssertEqual(reader.poll(), .unchanged)
        rows[0].1 = 9
        XCTAssertEqual(reader.poll(), .changed([5, 8], [5, 9]))
    }

    func testIncompleteSnapshotDoesNotReplaceLastGoodBaseline() {
        var rows: [(String, UInt64)] = [("A", 10), ("B", 11)]
        let reader = DisplaySpaceReader(copyDisplays: { self.snapshot(rows) }, currentSpace: nil)
        XCTAssertEqual(reader.poll(), .baseline([10, 11]))
        rows[1].1 = 0
        XCTAssertEqual(reader.poll(), .unavailable)
        rows[1].1 = 12
        XCTAssertEqual(reader.poll(), .changed([10, 11], [10, 12]))
    }

    @MainActor
    func testTimerReadsOffMainAndOnlyDeliversChangesAfterBaseline() async {
        let queue = DispatchQueue(label: "test.display-spaces")
        let changed = expectation(description: "desktop changed")
        var reads = 0
        let reader = DisplaySpaceReader(
            copyDisplays: {
                XCTAssertFalse(Thread.isMainThread)
                return self.snapshot([("A", 10)])
            },
            currentSpace: { _ in
                XCTAssertFalse(Thread.isMainThread)
                reads += 1
                return reads == 1 ? 10 : 11
            }
        )
        var events: [DisplaySpaceReader.Update] = []
        let timer = reader.startPolling(on: queue) { event in
            XCTAssertTrue(Thread.isMainThread)
            events.append(event)
            if case .changed = event { changed.fulfill() }
        }
        defer { timer.cancel() }
        await fulfillment(of: [changed], timeout: 4)
        XCTAssertEqual(events, [.baseline([10]), .changed([10], [11])])
    }

    func testCopiedMetadataIsReleasedAfterEachFallbackRead() {
        weak var marker: NSObject?
        let reader = DisplaySpaceReader(
            copyDisplays: {
                let object = NSObject()
                marker = object
                let row: [String: Any] = ["Current Space": ["ManagedSpaceID": 42], "marker": object]
                return .passRetained([row] as CFArray)
            },
            currentSpace: nil
        )
        autoreleasepool { XCTAssertEqual(reader.poll(), .baseline([42])) }
        XCTAssertNil(marker)
    }
}
