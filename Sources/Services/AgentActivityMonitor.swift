import Foundation

/// Watches local AI tools and publishes which turns are running right now.
///
/// Every source is a file the tool already writes, so nothing has to be
/// installed or configured anywhere:
///
/// - **DeepSeek Harness** keeps a plaintext projection cache per session at
///   `~/.dsh/storages/session_projcache/sessions/<session>.json`. Its
///   `rows.approvalState.val.turnOpen` is the turn state itself, so the badge
///   follows the same flag the app uses and never has to guess an idle timeout.
///   (The session log next to it is zstd-compressed and is deliberately not read.)
/// - **Codex**, including the desktop app that backs ChatGPT, logs
///   `task_started` / `task_complete` in `~/.codex/sessions/**.jsonl`. The
///   desktop build appends to those files without waking a file-event watcher,
///   so they are also polled by size; see `scanTouchedCodexFiles`.
/// - **Claude Code** logs an external user message at the start and a
///   `system` / `turn_duration` record at the end of every turn.
///
/// Only record metadata and the working directory are used for the badge.
/// The transcript is parsed locally and no message content is published.
@MainActor
final class AgentActivityMonitor {
    var onTasksChanged: (([AgentActivity]) -> Void)?
    var onTaskStarted: ((AgentActivity) -> Void)?

    private let watcher: AgentFileWatcher
    private var selection: Set<AgentKind> = []
    private var generation = 0

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        watchFiles: Bool = true
    ) {
        watcher = AgentFileWatcher(home: home, watchFiles: watchFiles)
    }

    func monitor(_ kinds: Set<AgentKind>) {
        let selected = kinds.intersection(AgentKind.monitored)
        guard selection != selected else { return }
        selection = selected
        generation += 1
        let version = generation
        watcher.configure(selected) { [weak self] tasks, started in
            guard let self, version == self.generation else { return }
            self.onTasksChanged?(tasks)
            for task in started {
                self.onTaskStarted?(task)
            }
        }
    }

    deinit {
        watcher.configure([]) { _, _ in }
    }
}

/// All mutable scan state, including stream teardown, belongs to this queue.
private final class AgentFileWatcher {
    private let queue = DispatchQueue(label: "com.prettynotch.agents", qos: .utility)
    /// How often the Codex transcripts are checked for growth. The desktop build
    /// does not surface those writes as file events, so this is the only path
    /// that notices a turn starting while the app is already running.
    private static let codexPollInterval: TimeInterval = 2
    /// The walk that finds the transcripts costs a few milliseconds, while one
    /// round of `stat` calls costs microseconds, so the list is refreshed far
    /// less often than it is used.
    private static let codexCandidateRefresh: TimeInterval = 30
    private var report: (@MainActor ([AgentActivity], [AgentActivity]) -> Void)?
    private let fileManager = FileManager.default
    private let watchesFiles: Bool
    private var stream: FSEventStreamRef?
    private var watchdog: DispatchSourceTimer?
    private var codexPoller: DispatchSourceTimer?
    private var codexCandidates: [URL] = []
    private var codexCandidatesAt = Date.distantPast
    private var pendingScan: DispatchWorkItem?
    private var pendingPaths: Set<String> = []
    private var pendingFullScan = false
    private var roots: [URL] = []
    private var watchedPaths: [String] = []

    /// Bytes already consumed per transcript, so a scan only parses what is new.
    private var cursors: [String: UInt64] = [:]
    /// A trailing partial line can straddle two reads.
    private var leftovers: [String: Data] = [:]
    private var tasks: [String: AgentActivity] = [:]
    /// Last time a source still reported the task, used only for expiry. Keeping
    /// it out of `AgentActivity` means a busy turn does not republish the list.
    private var lastSeen: [String: Date] = [:]
    /// Per-file Codex metadata. A transcript's `session_meta` only appears at the
    /// top, so a later read that sees only the turn's end must still use the same
    /// session id the turn started under.
    private var codexSessions: [String: CodexSession] = [:]

    private struct CodexSession {
        var id: String
        var cwd: String?
    }

    private let dshCacheRoot: URL
    private let codexRoot: URL
    private let claudeRoot: URL

    init(home: URL, watchFiles: Bool = true) {
        self.watchesFiles = watchFiles
        dshCacheRoot = home.appendingPathComponent(".dsh/storages/session_projcache/sessions", isDirectory: true)
        codexRoot = home.appendingPathComponent(".codex/sessions", isDirectory: true)
        claudeRoot = home.appendingPathComponent(".claude/projects", isDirectory: true)
    }

    func configure(
        _ kinds: Set<AgentKind>,
        report: @escaping @MainActor ([AgentActivity], [AgentActivity]) -> Void
    ) {
        queue.async { [self] in
            stop()
            guard !kinds.isEmpty else {
                DispatchQueue.main.async { report([], []) }
                return
            }

            self.report = report
            if kinds.contains(.dsh) { roots.append(dshCacheRoot) }
            if kinds.contains(.chatgpt) { roots.append(codexRoot) }
            if kinds.contains(.claude) { roots.append(claudeRoot) }
            startWatching()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 60, repeating: 60, leeway: .seconds(5))
            timer.setEventHandler { [weak self] in self?.checkSources() }
            timer.resume()
            watchdog = timer

            let poller = DispatchSource.makeTimerSource(queue: queue)
            poller.schedule(
                deadline: .now() + Self.codexPollInterval,
                repeating: Self.codexPollInterval,
                leeway: .milliseconds(250)
            )
            poller.setEventHandler { [weak self] in self?.scanTouchedCodexFiles() }
            poller.resume()
            codexPoller = poller
            scan(reason: "initial", paths: [], full: true)
        }
    }

    private var availablePaths: [String] {
        roots.map(\.path).filter { fileManager.fileExists(atPath: $0) }
    }

    // Discover tools installed after launch and expire abandoned turns. A healthy
    // event stream does not need a recursive walk of the history every minute.
    private func checkSources() {
        if watchedPaths != availablePaths {
            stopWatching()
            startWatching()
            scheduleScan(full: true)
        } else if !tasks.isEmpty {
            scan(reason: "expiry", paths: [], full: false)
        }
    }

    private func stopWatching() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        watchedPaths.removeAll()
    }

    private func stop() {
        pendingScan?.cancel()
        pendingScan = nil
        pendingPaths.removeAll()
        pendingFullScan = false
        watchdog?.cancel()
        watchdog = nil
        codexPoller?.cancel()
        codexPoller = nil
        codexCandidates.removeAll()
        codexCandidatesAt = .distantPast
        stopWatching()
        roots.removeAll()
        report = nil
        cursors.removeAll()
        leftovers.removeAll()
        tasks.removeAll()
        lastSeen.removeAll()
        codexSessions.removeAll()
    }

    // MARK: - File events

    private func startWatching() {
        guard watchesFiles else { return }
        let paths = availablePaths
        guard !paths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        // Paths stay a C array of C strings: bridging the CFArray form crashed in
        // objc_retain inside the callback, and this needs nothing from ObjC.
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let monitor = Unmanaged<AgentFileWatcher>.fromOpaque(info).takeUnretainedValue()
            let rawPaths = eventPaths.assumingMemoryBound(to: UnsafePointer<CChar>?.self)
            var batch: [String] = []
            batch.reserveCapacity(count)
            for index in 0..<count {
                if eventFlags[index] & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0 {
                    monitor.scheduleScan(full: true)
                    return
                }
                guard let path = rawPaths[index] else { continue }
                batch.append(String(cString: path))
            }
            monitor.scheduleScan(paths: batch)
        }
        let flags =
            kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagNoDefer
        guard
            let stream = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                paths as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                // Coalesces the burst a transcript write produces into one read.
                0.4,
                FSEventStreamCreateFlags(flags)
            )
        else { return }

        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return
        }
        watchedPaths = paths
        self.stream = stream
    }

    /// Coalesces a burst of writes and remembers which paths caused it, so a scan
    /// parses only those files instead of walking every source tree. Walking them
    /// per write measured about 1.7% CPU while a transcript streamed; naming the
    /// changed file keeps the cost of a running turn near the noise floor.
    private func scheduleScan(paths: [String] = [], full: Bool = false) {
        guard !roots.isEmpty else { return }
        if full { pendingFullScan = true }
        pendingPaths.formUnion(paths)
        guard pendingScan == nil else { return }

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingScan = nil
            let isFull = self.pendingFullScan
            let batch = Array(self.pendingPaths)
            self.pendingFullScan = false
            self.pendingPaths.removeAll()
            self.scan(reason: isFull ? "watchdog" : "fsevent", paths: batch, full: isFull)
        }
        pendingScan = work
        queue.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    // MARK: - Scan

    /// Reads the Codex transcripts that grew since the last pass.
    ///
    /// ChatGPT's desktop build writes its rollout through a path that the file
    /// event stream never reports — the CLI writes the same records and is
    /// reported, and `stat` sees the desktop's growth — so a turn started while
    /// the app was already running stayed invisible until the next launch. A
    /// couple of seconds of latency is the difference between the same nudge the
    /// other tools get and no nudge at all, and the pass itself is a few dozen
    /// `stat` calls on a utility queue.
    private func scanTouchedCodexFiles() {
        guard roots.contains(codexRoot) else { return }

        if Date().timeIntervalSince(codexCandidatesAt) > Self.codexCandidateRefresh {
            codexCandidates = recentFiles(in: codexRoot, suffix: "jsonl")
            codexCandidatesAt = Date()
        }

        var changed: [String] = []
        for url in codexCandidates {
            guard let size = byteSize(of: url), size > 0 else { continue }
            // A transcript only needs a pass when it grew past the bytes already
            // parsed; an unchanged one costs a single attribute read.
            if cursors[url.path] != size { changed.append(url.path) }
        }
        guard !changed.isEmpty else { return }
        scheduleScan(paths: changed)
    }

    private func byteSize(of url: URL) -> UInt64? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else { return nil }
        return (attributes[.size] as? NSNumber)?.uint64Value
    }

    private func scan(reason: String, paths: [String], full: Bool) {
        guard let report else { return }

        var next = tasks
        var started: [AgentActivity] = []

        var files = changedFiles(for: paths)
        if full {
            for root in roots {
                files.formUnion(recentFiles(in: root, suffix: root == dshCacheRoot ? "json" : "jsonl"))
            }
        }
        // A turn that has stopped writing its transcript can still be on the badge.
        // The quiet pass re-reads the tail of the files behind it, so a missing
        // completion is repaired instead of waiting for the 45 minute expiry.
        if files.isEmpty, !next.isEmpty {
            files.formUnion(openCodexFiles(for: next))
        }
        for url in files {
            if url.path.hasPrefix(dshCacheRoot.path) {
                scanDSH(url, full: full, snapshot: &next, started: &started)
            } else if url.path.hasPrefix(codexRoot.path) {
                scanCodex(url, snapshot: &next, started: &started)
            } else if url.path.hasPrefix(claudeRoot.path) {
                scanClaude(url, snapshot: &next, started: &started)
            }
        }

        // A transcript that stops mid-turn, a crashed tool or a laptop that slept
        // can leave an entry behind; nothing real stays quiet for 45 minutes.
        let cutoff = Date().addingTimeInterval(-45 * 60)
        next = next.filter { (lastSeen[$0.key] ?? $0.value.startedAt) > cutoff }
        for key in lastSeen.keys where next[key] == nil { lastSeen.removeValue(forKey: key) }

        let changed = next != tasks
        tasks = next
        #if DEBUG
        if CommandLine.arguments.contains("--log-agents") {
            let ids = next.keys.sorted().joined(separator: ",")
            let state = "changed=\(changed) started=\(started.count) active=\(next.count)"
            print("AGENT_SCAN reason=\(reason) \(state) ids=\(ids)")
            fflush(stdout)
        }
        #endif
        guard changed || reason == "initial" else { return }

        let list = next.values.sorted { $0.startedAt < $1.startedAt }
        let announced = started.filter { next[$0.id] == $0 && $0.startedAt > cutoff }
        DispatchQueue.main.async { report(list, announced) }
    }

    // MARK: - Sources

    /// DeepSeek Harness keeps one plaintext cache per session; `turnOpen` is the
    /// same flag its own UI reads, so a turn is open for exactly as long as it is.
    private func scanDSH(
        _ url: URL,
        full: Bool,
        snapshot: inout [String: AgentActivity],
        started: inout [AgentActivity]
    ) {
        guard url.pathExtension == "json" else { return }
        let session = url.deletingPathExtension().lastPathComponent
        let key = AgentKind.dsh.rawValue + ":" + session

        // The cache is a 300 KB projection document, while the two fields the wing
        // needs sit in the first few hundred bytes. Reading a small head keeps a
        // busy turn at the noise floor; the full parse below still answers if the
        // layout ever moves.
        if let head = headText(of: url), let flag = turnOpen(inHead: head) {
            applyDSH(
                turnOpen: flag, cwd: cwd(inHead: head), key: key, url: url,
                full: full, snapshot: &snapshot, started: &started
            )
            return
        }

        guard
            let data = try? Data(contentsOf: url),
            let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let record = root["record"] as? [String: Any],
            let rows = record["rows"] as? [String: Any]
        else { return }  // A half-written cache: keep whatever the last good read said.

        let approval = (rows["approvalState"] as? [String: Any])?["val"] as? [String: Any]
        var flag: Bool
        if let value = approval?["turnOpen"] as? Bool {
            flag = value
        } else if let boundary = (rows["turnBoundary"] as? [String: Any])?["val"] as? [String: Any],
            let open = boundary["openTurnStartSeq"]
        {
            // Older caches may not carry `turnOpen`; the open turn start is the
            // same information, and a closed turn stores null there.
            flag = !(open is NSNull)
        } else {
            return
        }

        applyDSH(
            turnOpen: flag, cwd: (record["identity"] as? [String: Any])?["cwd"] as? String,
            key: key, url: url, full: full, snapshot: &snapshot, started: &started
        )
    }

    private func applyDSH(
        turnOpen: Bool,
        cwd: String?,
        key: String,
        url: URL,
        full: Bool,
        snapshot: inout [String: AgentActivity],
        started: inout [AgentActivity]
    ) {
        guard turnOpen else {
            snapshot.removeValue(forKey: key)
            lastSeen.removeValue(forKey: key)
            return
        }

        // A cache left open by a crash keeps saying true forever. Only trust it at
        // launch when it was written recently; a live turn rewrites it as it works.
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))
            .flatMap { $0.contentModificationDate }
        if full, let modified, Date().timeIntervalSince(modified) > 30 * 60 { return }

        markRunning(
            key: key, kind: .dsh, title: folderName(cwd), at: Date(),
            // A cache that was already open during the launch scan is history, not
            // news; a flip to open while the app runs is the turn this tab is for.
            peekable: !full, snapshot: &snapshot, started: &started
        )
    }

    private func headText(of url: URL, maxBytes: Int = 8_192) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return String(decoding: handle.readData(ofLength: maxBytes), as: UTF8.self)
    }

    private func turnOpen(inHead head: String) -> Bool? {
        guard let marker = head.range(of: "\"turnOpen\":") else { return nil }
        return head[marker.upperBound...].hasPrefix("true")
    }

    private func cwd(inHead head: String) -> String? {
        guard let marker = head.range(of: "\"cwd\":\"") else { return nil }
        let rest = head[marker.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    /// Codex writes one `event_msg` per boundary, including the desktop app that
    /// backs ChatGPT on macOS.
    private func scanCodex(
        _ url: URL,
        snapshot: inout [String: AgentActivity],
        started: inout [AgentActivity]
    ) {
        let path = url.path
        var session =
            codexSessions[path]
            ?? CodexSession(id: url.deletingPathExtension().lastPathComponent, cwd: nil)

        if let read = readNewLines(url), !read.lines.isEmpty {
            for line in read.lines {
                guard let object = jsonObject(line), let type = object["type"] as? String else { continue }
                let payload = object["payload"] as? [String: Any] ?? [:]

                if type == "session_meta" {
                    // The newest builds name it session_id; older ones used id.
                    if let id = (payload["id"] as? String) ?? (payload["session_id"] as? String) {
                        session.id = id
                    }
                    if let directory = payload["cwd"] as? String { session.cwd = directory }
                    continue
                }
                guard type == "event_msg", let kind = payload["type"] as? String else { continue }

                let key = AgentKind.chatgpt.rawValue + ":" + session.id
                // Any record keeps the turn alive: a long turn must not age out of
                // the expiry window just because it has not finished yet.
                let timestamp = eventDate(object) ?? eventDate(payload) ?? read.modified
                lastSeen[key] = timestamp

                switch kind {
                case "task_started":
                    markRunning(
                        key: key, kind: .chatgpt, title: folderName(session.cwd),
                        at: eventDate(payload) ?? timestamp,
                        peekable: !read.isBootstrap || read.isFresh, snapshot: &snapshot, started: &started
                    )
                case "task_complete", "turn_aborted":
                    snapshot.removeValue(forKey: key)
                    lastSeen.removeValue(forKey: key)
                default:
                    break
                }
            }
        }

        // The transcript's newest boundary has the last word. Reading it from the
        // end repairs a closing write that was never parsed, and finds a turn that
        // began before the launch scan's cursor window.
        let key = AgentKind.chatgpt.rawValue + ":" + session.id
        switch codexBoundary(url) {
        case .finished:
            snapshot.removeValue(forKey: key)
            lastSeen.removeValue(forKey: key)
        case .running(let date):
            if snapshot[key] == nil {
                // The boundary that opens a turn can be hours old; the file's own
                // write time keeps the expiry from dropping a turn that is alive.
                lastSeen[key] = max(date ?? .distantPast, modifiedDate(of: url) ?? .distantPast)
                markRunning(
                    key: key, kind: .chatgpt, title: folderName(session.cwd),
                    at: date ?? Date(), peekable: false, snapshot: &snapshot, started: &started
                )
            }
        case .none:
            break
        }
        codexSessions[path] = session
    }

    /// The newest turn boundary a Codex transcript knows about.
    private enum CodexBoundary {
        case running(Date?)
        case finished
    }

    /// Reads the transcript's tail and finds the latest boundary in it.
    ///
    /// The event cursor can be out of step with the file (a write that landed
    /// while the app was busy, a launch that starts mid-file), so the badge is
    /// corrected from the file itself on every scan.
    private func codexBoundary(_ url: URL) -> CodexBoundary? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end > 0 else { return nil }

        // The latest boundary is usually in the last few writes; a long turn can
        // push it far back, which only a fresh launch has to pay for.
        for window in [64 * 1024, 1024 * 1024, 4 * 1024 * 1024] {
            let length = min(UInt64(window), end)
            guard (try? handle.seek(toOffset: end - length)) != nil,
                let data = try? handle.read(upToCount: Int(length))
            else { return nil }
            if let boundary = newestBoundary(in: data) { return boundary }
            if length == end { break }
        }
        return nil
    }

    private func modifiedDate(of url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private func newestBoundary(in data: Data) -> CodexBoundary? {
        var latest: (offset: Int, kind: String)?
        for kind in ["task_started", "task_complete", "turn_aborted"] {
            let marker = Data(("\"type\":\"" + kind + "\"").utf8)
            guard let range = data.range(of: marker, options: .backwards) else { continue }
            if latest == nil || range.lowerBound > latest!.offset {
                latest = (range.lowerBound, kind)
            }
        }
        guard let latest else { return nil }
        guard latest.kind == "task_started" else { return .finished }
        return .running(timestamp(ofLineAt: latest.offset, in: data))
    }

    /// The record's own timestamp, read from the line that holds the marker.
    private func timestamp(ofLineAt offset: Int, in data: Data) -> Date? {
        let start = data[..<offset].lastIndex(of: 0x0A).map { data.index(after: $0) } ?? data.startIndex
        let end = data[offset...].firstIndex(of: 0x0A) ?? data.endIndex
        guard let object = jsonObject(Data(data[start..<end])) else { return nil }
        return eventDate(object)
    }

    /// Claude Code ends every turn with a `system` / `turn_duration` record and
    /// starts one with an external user message.
    private func scanClaude(
        _ url: URL,
        snapshot: inout [String: AgentActivity],
        started: inout [AgentActivity]
    ) {
        guard let read = readNewLines(url), !read.lines.isEmpty else { return }
        var sessionID = url.deletingPathExtension().lastPathComponent
        var cwd: String?

        for line in read.lines {
            guard let object = jsonObject(line), let type = object["type"] as? String else { continue }
            if let id = object["sessionId"] as? String { sessionID = id }
            if let directory = object["cwd"] as? String { cwd = directory }
            let key = AgentKind.claude.rawValue + ":" + sessionID
            let timestamp = eventDate(object) ?? read.modified
            lastSeen[key] = timestamp

            switch type {
            case "user":
                let message = object["message"] as? [String: Any]
                let isTurnPrompt =
                    object["toolUseResult"] == nil
                    && object["isMeta"] as? Bool != true
                    && message?["role"] as? String == "user"
                guard isTurnPrompt else { continue }
                markRunning(
                    key: key, kind: .claude, title: folderName(cwd),
                    at: timestamp,
                    peekable: !read.isBootstrap || read.isFresh, snapshot: &snapshot, started: &started
                )
            case "system":
                if object["subtype"] as? String == "turn_duration" {
                    snapshot.removeValue(forKey: key)
                    lastSeen.removeValue(forKey: key)
                }
            default:
                break
            }
        }
    }

    // MARK: - State

    private func markRunning(
        key: String,
        kind: AgentKind,
        title: String,
        at date: Date,
        peekable: Bool,
        snapshot: inout [String: AgentActivity],
        started: inout [AgentActivity]
    ) {
        if kind == .dsh { lastSeen[key] = date }
        if snapshot[key] != nil { return }

        let activity = AgentActivity(
            id: key,
            kind: kind,
            title: title,
            startedAt: date,
            // A turn discovered by the launch scan is dated by the transcript, so
            // the stale-entry cutoff can drop it instead of pinning it for an hour.
            updatedAt: peekable ? Date() : date
        )
        snapshot[key] = activity
        if peekable { started.append(activity) }
    }

    // MARK: - Reading

    private struct FileRead {
        let lines: [Data]
        let modified: Date
        let isBootstrap: Bool
        /// True when the file itself was created moments ago: the first turn of a
        /// brand-new session is worth announcing, unlike a tail of history.
        let isFresh: Bool
    }

    /// Returns only the lines appended since the last call. The first sight of a
    /// file reads its tail, so a task that was already running when the app
    /// launched still appears in the wing.
    private func readNewLines(_ url: URL) -> FileRead? {
        let path = url.path
        guard
            let attributes = try? fileManager.attributesOfItem(atPath: path),
            let size = (attributes[.size] as? NSNumber)?.uint64Value
        else { return nil }

        let known = cursors[path]
        var isBootstrap = false
        var start: UInt64
        if let known, known <= size {
            start = known
        } else {
            isBootstrap = true
            start = size > 262_144 ? size - 262_144 : 0
        }

        // A session transcript is born when its first prompt arrives. That file is
        // new, not a slice of history, so its first turn is announced like any other.
        let modified = attributes[.modificationDate] as? Date ?? .distantPast
        let isFresh = isBootstrap && size < 65_536 && Date().timeIntervalSince(modified) < 6
        if isBootstrap {
            leftovers[path] = nil
            cursors[path] = nil
            // The session id learned on an earlier read is kept: a tail read
            // starts past the metadata, and switching the key would abandon the
            // turn that is already on the badge.
        }
        guard size > start, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: start)
            guard let chunk = try handle.read(upToCount: Int(size - start)), !chunk.isEmpty else { return nil }
            cursors[path] = start + UInt64(chunk.count)
            var buffer = leftovers[path] ?? Data()
            buffer.append(chunk)

            // Walk each byte once. Copying the remaining suffix after every line
            // made a large batch of short records quadratic.
            var lines: [Data] = []
            var begin = buffer.startIndex
            var skipFragment = isBootstrap && start > 0
            for index in buffer.indices where buffer[index] == 0x0A {
                if !skipFragment && begin < index { lines.append(buffer[begin..<index]) }
                skipFragment = false
                begin = buffer.index(after: index)
            }
            let tail = buffer[begin...]
            leftovers[path] = tail.isEmpty || tail.count > 1_048_576 ? nil : Data(tail)
            return FileRead(lines: lines, modified: modified, isBootstrap: isBootstrap, isFresh: isFresh)
        } catch {
            return nil
        }
    }

    // MARK: - Discovery

    /// The transcripts behind the turns currently on the badge, so a quiet pass
    /// can re-read their tails even when no file event arrived.
    private func openCodexFiles(for tasks: [String: AgentActivity]) -> Set<URL> {
        var urls: Set<URL> = []
        for (path, session) in codexSessions {
            let key = AgentKind.chatgpt.rawValue + ":" + session.id
            if tasks[key] != nil { urls.insert(URL(fileURLWithPath: path)) }
        }
        return urls
    }

    /// Files named by one FSEvents batch. A directory is a new session folder, so
    /// it is listed once; a plain file is parsed directly.
    private func changedFiles(for paths: [String]) -> Set<URL> {
        var urls: Set<URL> = []
        for path in paths {
            guard let root = roots.first(where: { path == $0.path || path.hasPrefix($0.path + "/") }) else { continue }
            let suffix = root == dshCacheRoot ? "json" : "jsonl"
            if path.hasSuffix("." + suffix) {
                guard fileManager.fileExists(atPath: path) else { continue }
                urls.insert(URL(fileURLWithPath: path))
                continue
            }

            var isDirectory: ObjCBool = false
            guard
                fileManager.fileExists(atPath: path, isDirectory: &isDirectory),
                isDirectory.boolValue
            else { continue }
            urls.formUnion(recentFiles(in: URL(fileURLWithPath: path), suffix: suffix, hours: 1))
        }
        return urls
    }

    private func recentFiles(in root: URL, suffix: String, hours: Double = 12) -> [URL] {
        guard fileManager.fileExists(atPath: root.path) else { return [] }
        guard
            let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
        else { return [] }

        let cutoff = Date().addingTimeInterval(-hours * 3600)
        var files: [(URL, Date)] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == suffix else { continue }
            guard
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                let modified = values.contentModificationDate,
                modified > cutoff
            else { continue }
            files.append((url, modified))
            if files.count >= 300 { break }
        }
        return files.sorted { $0.1 > $1.1 }.map(\.0)
    }

    // MARK: - Parsing helpers

    private func jsonObject(_ data: Data) -> [String: Any]? {
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static let isoFormatter = ISO8601DateFormatter()
    private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private func eventDate(_ object: [String: Any]) -> Date? {
        for key in ["ts", "time", "started_at", "timestamp"] {
            if let number = object[key] as? Double {
                let seconds = number > 100_000_000_000 ? number / 1000 : number
                return Date(timeIntervalSince1970: seconds)
            }
            if let number = object[key] as? Int {
                let value = Double(number)
                let seconds = value > 100_000_000_000 ? value / 1000 : value
                return Date(timeIntervalSince1970: seconds)
            }
            if let text = object[key] as? String,
                let date = Self.fractionalFormatter.date(from: text) ?? Self.isoFormatter.date(from: text)
            {
                return date
            }
        }
        return nil
    }

    private func folderName(_ directory: String?) -> String {
        guard let directory, !directory.isEmpty else { return "" }
        return (directory as NSString).lastPathComponent
    }
}
