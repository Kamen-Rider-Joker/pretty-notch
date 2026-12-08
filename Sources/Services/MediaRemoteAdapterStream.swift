import Foundation

/// Keeps one `mediaremote-adapter.pl stream` process alive and turns its
/// newline-delimited JSON into snapshots.
///
/// The one-shot `get` path costs a Perl startup and a framework load every time
/// it runs. Streaming pays that cost once, then blocks in the helper until the
/// system now-playing session changes, which is the right tradeoff for an
/// always-running menu bar utility.
final class MediaRemoteStream: @unchecked Sendable {
    private let queue = DispatchQueue(
        label: "com.yong.prettynotch.media-remote-stream",
        qos: .utility
    )
    private let onSnapshot: @Sendable (MediaRemoteAdapter.Snapshot?) -> Void
    private let onFailure: @Sendable () -> Void

    private var process: Process?
    private var stdoutHandle: FileHandle?
    private var buffer = Data()
    private var accumulated: [String: Any] = [:]
    private var generation = 0
    private var isStopped = true
    private var restartScheduled = false
    private var restartDelay: TimeInterval = 1.5

    init(
        onSnapshot: @escaping @Sendable (MediaRemoteAdapter.Snapshot?) -> Void,
        onFailure: @escaping @Sendable () -> Void = {}
    ) {
        self.onSnapshot = onSnapshot
        self.onFailure = onFailure
    }

    func start() {
        queue.async { [weak self] in
            guard let self, self.isStopped else { return }
            self.isStopped = false
            self.generation += 1
            self.restartDelay = 1.5
            self.startLocked()
        }
    }

    func stop() {
        // This is also called from applicationWillTerminate. Do it
        // synchronously so the helper cannot outlive the app and keep a
        // MediaRemote stream process around forever.
        queue.sync {
            guard !isStopped else { return }
            isStopped = true
            generation += 1
            restartScheduled = false
            stdoutHandle?.readabilityHandler = nil
            process?.terminationHandler = nil

            if let process, process.isRunning {
                process.terminate()
                let deadline = Date().addingTimeInterval(0.4)
                while process.isRunning, Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.01)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
                process.waitUntilExit()
            }

            try? stdoutHandle?.close()
            stdoutHandle = nil
            process = nil
            buffer.removeAll(keepingCapacity: false)
            accumulated.removeAll(keepingCapacity: false)
        }
    }

    // MARK: - Process lifecycle

    private func startLocked() {
        guard !isStopped, process == nil else { return }
        guard let paths = MediaRemoteAdapter.prepareForStream() else {
            onFailure()
            scheduleRestartLocked()
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [
            paths.script.path,
            paths.framework.path,
            "stream",
            "--no-artwork",
            "--no-diff",
            "--debounce=300",
        ]

        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice

        let generation = self.generation
        process.terminationHandler = { [weak self] _ in
            self?.queue.async { [weak self] in
                self?.handleTerminationLocked(generation: generation)
            }
        }

        self.process = process
        do {
            try process.run()
        } catch {
            self.process = nil
            onFailure()
            scheduleRestartLocked()
            return
        }

        let handle = stdout.fileHandleForReading
        self.stdoutHandle = handle
        handle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.queue.async { [weak self] in
                self?.consumeLocked(data, generation: generation)
            }
        }
    }

    private func handleTerminationLocked(generation: Int) {
        guard generation == self.generation, !isStopped else { return }

        stdoutHandle?.readabilityHandler = nil
        stdoutHandle = nil
        process = nil
        self.generation += 1
        buffer.removeAll(keepingCapacity: false)
        accumulated.removeAll(keepingCapacity: false)
        onFailure()
        scheduleRestartLocked()
    }

    private func scheduleRestartLocked() {
        guard !isStopped, !restartScheduled else { return }
        restartScheduled = true

        let delay = restartDelay
        restartDelay = min(30, restartDelay * 2)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.restartScheduled = false
            guard !self.isStopped, self.process == nil else { return }
            self.startLocked()
        }
    }

    // MARK: - Parsing

    private func consumeLocked(_ data: Data, generation: Int) {
        guard generation == self.generation, !isStopped else { return }

        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[..<newline]
            buffer.removeSubrange(...newline)
            guard !line.isEmpty else { continue }
            consumeLineLocked(Data(line))
        }

        // A malformed or runaway helper must not grow memory without bound.
        if buffer.count > 1_000_000 {
            buffer.removeAll(keepingCapacity: false)
        }
    }

    private func consumeLineLocked(_ data: Data) {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = object["type"] as? String,
            type == "data",
            let payload = object["payload"] as? [String: Any]
        else { return }

        // A delivered frame proves the helper is healthy; reset the backoff
        // so a later crash restarts promptly again.
        restartDelay = 1.5

        if object["diff"] as? Bool == true {
            for (key, value) in payload {
                accumulated[key] = value
            }
        } else {
            accumulated = payload
        }

        guard !accumulated.isEmpty else {
            onSnapshot(nil)
            return
        }
        onSnapshot(MediaRemoteAdapter.snapshot(from: accumulated))
    }
}
