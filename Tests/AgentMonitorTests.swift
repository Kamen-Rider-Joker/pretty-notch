import Foundation
import XCTest

@testable import PrettyNotch

final class AgentMonitorTests: XCTestCase {
    @MainActor
    func testTurnThatStartedBeforeTheLaunchWindowStillAppears() async throws {
        let temp = FileManager.default.temporaryDirectory
        let path = try XCTUnwrap(try temp.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let home = URL(fileURLWithPath: path).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let codex = home.appendingPathComponent(".codex/sessions")
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)

        // A turn that has been streaming for a while: the start record is far
        // beyond the tail a launch scan reads, so only the newest boundary in the
        // file can tell the badge it is still running.
        let meta = #"{"type":"session_meta","payload":{"session_id":"s1","cwd":"/tmp/project"}}"# + "\n"
        let start = #"{"type":"event_msg","payload":{"type":"task_started"}}"# + "\n"
        let filler = String(
            repeating: #"{"type":"event_msg","payload":{"type":"token_count"}}"# + "\n",
            count: 8_000
        )
        try Data((meta + start + filler).utf8)
            .write(to: codex.appendingPathComponent("long.jsonl"))

        let monitor = AgentActivityMonitor(home: home)
        let scanned = expectation(description: "long turn found")
        monitor.onTasksChanged = { tasks in
            XCTAssertEqual(tasks.count, 1)
            XCTAssertEqual(tasks.first?.kind, .chatgpt)
            scanned.fulfill()
        }
        monitor.monitor([.chatgpt])
        await fulfillment(of: [scanned], timeout: 4)
    }

    @MainActor
    func testFinishedTurnIsNotRevivedByItsOldStart() async throws {
        let temp = FileManager.default.temporaryDirectory
        let path = try XCTUnwrap(try temp.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let home = URL(fileURLWithPath: path).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let codex = home.appendingPathComponent(".codex/sessions")
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)

        let meta = #"{"type":"session_meta","payload":{"session_id":"s1","cwd":"/tmp/project"}}"# + "\n"
        let start = #"{"type":"event_msg","payload":{"type":"task_started"}}"# + "\n"
        let filler = String(
            repeating: #"{"type":"event_msg","payload":{"type":"token_count"}}"# + "\n",
            count: 8_000
        )
        let complete = #"{"type":"event_msg","payload":{"type":"turn_aborted"}}"# + "\n"
        try Data((meta + start + filler + complete).utf8)
            .write(to: codex.appendingPathComponent("done.jsonl"))

        let monitor = AgentActivityMonitor(home: home)
        let scanned = expectation(description: "no turn reported")
        monitor.onTasksChanged = { tasks in
            XCTAssertTrue(tasks.isEmpty)
            scanned.fulfill()
        }
        monitor.monitor([.chatgpt])
        await fulfillment(of: [scanned], timeout: 4)
    }

    @MainActor
    func testAbortedTurnClosesTheTask() async throws {
        let temp = FileManager.default.temporaryDirectory
        let path = try XCTUnwrap(try temp.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let home = URL(fileURLWithPath: path).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let codex = home.appendingPathComponent(".codex/sessions")
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)

        let meta = #"{"type":"session_meta","payload":{"id":"s1","cwd":"/tmp/project"}}"# + "\n"
        let start = #"{"type":"event_msg","payload":{"type":"task_started"}}"# + "\n"
        let file = codex.appendingPathComponent("rollout.jsonl")
        try Data((meta + start).utf8).write(to: file)

        let monitor = AgentActivityMonitor(home: home)
        let running = expectation(description: "turn running")
        var isFirst = true
        monitor.onTasksChanged = { tasks in
            if isFirst, tasks.map(\.id) == ["chatgpt:s1"] {
                isFirst = false
                running.fulfill()
            }
        }
        monitor.monitor([.chatgpt])
        await fulfillment(of: [running], timeout: 4)

        let closed = expectation(description: "abort closes the turn")
        monitor.onTasksChanged = { tasks in
            if tasks.isEmpty { closed.fulfill() }
        }
        let abort = #"{"type":"event_msg","payload":{"type":"turn_aborted","reason":"interrupted"}}"# + "\n"
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(abort.utf8))
        try handle.close()
        await fulfillment(of: [closed], timeout: 5)
    }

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

    /// ChatGPT's desktop build appends to its rollout without waking a file
    /// event watcher, so the monitor has to notice the growth itself: this is
    /// the turn that used to stay invisible until the next launch.
    @MainActor
    func testTurnStartedWithoutFileEventsIsAnnounced() async throws {
        let temp = FileManager.default.temporaryDirectory
        let path = try XCTUnwrap(try temp.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let home = URL(fileURLWithPath: path).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let codex = home.appendingPathComponent(".codex/sessions")
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)

        let meta = #"{"type":"session_meta","payload":{"session_id":"s1","cwd":"/tmp/project"}}"# + "\n"
        let start = #"{"type":"event_msg","payload":{"type":"task_started"}}"# + "\n"
        let complete = #"{"type":"event_msg","payload":{"type":"task_complete"}}"# + "\n"
        let file = codex.appendingPathComponent("rollout.jsonl")
        try Data((meta + start + complete).utf8).write(to: file)

        let monitor = AgentActivityMonitor(home: home, watchFiles: false)
        let scanned = expectation(description: "launch scan sees a finished turn")
        monitor.onTasksChanged = { tasks in
            if tasks.isEmpty { scanned.fulfill() }
        }
        monitor.monitor([.chatgpt])
        await fulfillment(of: [scanned], timeout: 4)

        let running = expectation(description: "growth is noticed")
        monitor.onTasksChanged = { tasks in
            if tasks.map(\.id) == ["chatgpt:s1"] { running.fulfill() }
        }
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(start.utf8))
        try handle.close()
        await fulfillment(of: [running], timeout: 8)
    }
}
