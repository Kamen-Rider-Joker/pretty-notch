import Foundation
import XCTest

@testable import PrettyNotch

final class AgentMonitorTests: XCTestCase {
    @MainActor
    func testReconfigurationDropsOldCallbacksAndOnlyReportsLiveSelectedTurns() async throws {
        let temp = FileManager.default.temporaryDirectory
        let path = try XCTUnwrap(try temp.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let home = URL(fileURLWithPath: path).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let codex = home.appendingPathComponent(".codex/sessions")
        let claude = home.appendingPathComponent(".claude/projects")
        for root in [codex, claude] {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        let old = Date().timeIntervalSince1970 - 10800
        let start = #"{"type":"event_msg","timestamp":\#(old),"payload":{"type":"task_started"}}"# + "\n"
        let update = #"{"type":"event_msg","timestamp":\#(Date().timeIntervalSince1970),"payload":{"type":"token"}}"#
        let complete = #"{"type":"event_msg","payload":{"type":"task_complete"}}"#
        let prompt = #"{"type":"user","message":{"role":"user"}}"# + "\n"
        for (name, data) in [("stale", start), ("long", start + update + "\n"), ("done", start + complete + "\n")] {
            try Data(data.utf8).write(to: codex.appendingPathComponent(name + ".jsonl"))
        }
        try Data(prompt.utf8).write(to: claude.appendingPathComponent("other.jsonl"))

        let monitor = AgentActivityMonitor(home: home)
        let scanned = expectation(description: "latest selection")
        monitor.onTasksChanged = { tasks in
            XCTAssertEqual(tasks.map(\.id), ["chatgpt:long"])
            scanned.fulfill()
        }
        monitor.monitor([.claude])
        monitor.monitor([])
        monitor.monitor([.chatgpt])
        await fulfillment(of: [scanned], timeout: 4)

        let completed = expectation(description: "file event closes the running turn")
        monitor.onTasksChanged = { tasks in
            XCTAssertTrue(tasks.isEmpty)
            completed.fulfill()
        }
        let handle = try FileHandle(forWritingTo: codex.appendingPathComponent("long.jsonl"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((String(repeating: update + "\n", count: 1000) + complete + "\n").utf8))
        try handle.close()
        await fulfillment(of: [completed], timeout: 5)

        let stopped = expectation(description: "cleared")
        monitor.onTasksChanged = { tasks in
            XCTAssertTrue(tasks.isEmpty)
            stopped.fulfill()
        }
        monitor.monitor([])
        await fulfillment(of: [stopped], timeout: 4)
    }
}
