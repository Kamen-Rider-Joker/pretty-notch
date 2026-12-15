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
///   `task_started` / `task_complete` in `~/.codex/sessions/**.jsonl`.
/// - **Claude Code** logs an external user message at the start and a
///   `system` / `turn_duration` record at the end of every turn.
///
/// Nothing here reads message text: only record types, timestamps and the
/// working directory used for the tab label.
final class AgentActivityMonitor {
    var onTasksChanged: (([AgentActivity]) -> Void)?
    var onTaskStarted: ((AgentActivity) -> Void)?

    private let queue = DispatchQueue(label: "com.prettynotch.agents", qos: .utility)
    private let fileManager = FileManager.default
    private var stream: FSEventStreamRef?
    private var watchdog: DispatchSourceTimer?
    private var pendingScan: DispatchWorkItem?
    private var pendingPaths: Set<String> = []
    private var pendingFullScan = false
    private var enabled = false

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

    private lazy var dshCacheRoot: URL = fileManager.homeDirectoryForCurrentUser
        .appendingPathComponent(".dsh/storages/session_projcache/sessions", isDirectory: true)
    private lazy var codexRoot: URL = fileManager.homeDirectoryForCurrentUser
        .appendingPathComponent(".codex/sessions", isDirectory: true)
    private lazy var claudeRoot: URL = fileManager.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/projects", isDirectory: true)

    // MARK: - Lifecycle

    func setEnabled(_ isEnabled: Bool) {
        guard isEnabled != enabled else { return }
        enabled = isEnabled
        if isEnabled {
            start()
        } else {
            stop()
        }
    }

    private func start() {
        startWatching()

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 60, repeating: 60)
        timer.setEventHandler { [weak self] in
            self?.scheduleScan(full: true)
        }
        timer.resume()
        watchdog = timer

        queue.async { [weak self] in
            self?.scan(reason: "initial", paths: [], full: true)
        }
    }

    private func stop() {
        pendingScan?.cancel()
        pendingScan = nil
        pendingPaths.removeAll()
        pendingFullScan = false
        watchdog?.cancel()
        watchdog = nil
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        cursors.removeAll()
        leftovers.removeAll()
        tasks.removeAll()
        lastSeen.removeAll()
        codexSessions.removeAll()
        DispatchQueue.main.async { [weak self] in
            self?.onTasksChanged?([])
        }
    }

    // MARK: - File events

    private func startWatching() {
        let paths = [dshCacheRoot, codexRoot, claudeRoot]
            .filter { fileManager.fileExists(atPath: $0.path) }
            .map(\.path)

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        // Paths stay a C array of C strings: bridging the CFArray form crashed in
        // objc_retain inside the callback, and this needs nothing from ObjC.
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info else { return }
            let monitor = Unmanaged<AgentActivityMonitor>.fromOpaque(info).takeUnretainedValue()
            let rawPaths = eventPaths.assumingMemoryBound(to: UnsafePointer<CChar>?.self)
            var batch: [String] = []
            batch.reserveCapacity(count)
            for index in 0..<count {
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
        FSEventStreamStart(stream)
        self.stream = stream
    }

    /// Coalesces a burst of writes and remembers which paths caused it, so a scan
    /// parses only those files instead of walking every source tree. Walking them
    /// per write measured about 1.7% CPU while a transcript streamed; naming the
    /// changed file keeps the cost of a running turn near the noise floor.
    private func scheduleScan(paths: [String] = [], full: Bool = false) {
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

    private func scan(reason: String, paths: [String], full: Bool) {
        guard enabled else { return }

        var next = tasks
        var started: [AgentActivity] = []

        let files =
            full
            ? recentFiles(in: dshCacheRoot, suffix: "json") + recentFiles(in: codexRoot, suffix: "jsonl")
                + recentFiles(in: claudeRoot, suffix: "jsonl")
            : changedFiles(for: paths)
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
            print("AGENT_SCAN reason=\(reason) changed=\(changed) started=\(started.count) active=\(next.count)")
        }
        #endif
        guard changed else { return }

        let list = next.values.sorted { $0.startedAt < $1.startedAt }
        let announced = started
        DispatchQueue.main.async { [weak self] in
            guard let self, self.enabled else { return }
            self.onTasksChanged?(list)
            for task in announced {
                self.onTaskStarted?(task)
            }
        }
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
        guard let read = readNewLines(url), !read.lines.isEmpty else { return }
        let path = url.path
        var session =
            codexSessions[path]
            ?? CodexSession(id: url.deletingPathExtension().lastPathComponent, cwd: nil)

        for line in read.lines {
            guard let object = jsonObject(line), let type = object["type"] as? String else { continue }
            let payload = object["payload"] as? [String: Any] ?? [:]

            if type == "session_meta" {
                if let id = payload["id"] as? String { session.id = id }
                if let directory = payload["cwd"] as? String { session.cwd = directory }
                codexSessions[path] = session
                continue
            }
            guard type == "event_msg", let kind = payload["type"] as? String else { continue }

            let key = AgentKind.chatgpt.rawValue + ":" + session.id
            // Any record keeps the turn alive: a long turn must not age out of the
            // expiry window just because it has not finished yet.
            lastSeen[key] = Date()

            switch kind {
            case "task_started":
                markRunning(
                    key: key, kind: .chatgpt, title: folderName(session.cwd),
                    at: eventDate(payload) ?? eventDate(object) ?? Date(),
                    peekable: !read.isBootstrap || read.isFresh, snapshot: &snapshot, started: &started
                )
            case "task_complete", "turn_aborted":
                snapshot.removeValue(forKey: key)
                lastSeen.removeValue(forKey: key)
            default:
                break
            }
        }
        codexSessions[path] = session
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
            lastSeen[key] = Date()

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
                    at: eventDate(object) ?? Date(),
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
        lastSeen[key] = Date()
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
        let lines: [String]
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
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))
            .flatMap { $0.contentModificationDate }
        let isFresh =
            isBootstrap && size < 65_536
            && modified.map { Date().timeIntervalSince($0) < 6 } == true
        guard size > start else {
            return FileRead(lines: [], isBootstrap: isBootstrap, isFresh: isFresh)
        }
        cursors[path] = size

        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        try? handle.seek(toOffset: start)
        let chunk = handle.readData(ofLength: Int(size - start))

        var buffer = leftovers[path] ?? Data()
        buffer.append(chunk)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = Data(buffer[..<newline])
            buffer = Data(buffer[buffer.index(after: newline)...])
            if let line = String(data: lineData, encoding: .utf8) { lines.append(line) }
        }
        leftovers[path] = buffer.count > 1_048_576 ? Data() : buffer

        // The tail starts mid-line; that fragment is not a record.
        if isBootstrap, start > 0, !lines.isEmpty { lines.removeFirst() }
        return FileRead(lines: lines, isBootstrap: isBootstrap, isFresh: isFresh)
    }

    // MARK: - Discovery

    /// Files named by one FSEvents batch. A directory is a new session folder, so
    /// it is listed once; a plain file is parsed directly.
    private func changedFiles(for paths: [String]) -> [URL] {
        var urls: Set<URL> = []
        for path in paths {
            if path.hasSuffix(".json") || path.hasSuffix(".jsonl") {
                guard fileManager.fileExists(atPath: path) else { continue }
                urls.insert(URL(fileURLWithPath: path))
                continue
            }

            var isDirectory: ObjCBool = false
            guard
                fileManager.fileExists(atPath: path, isDirectory: &isDirectory),
                isDirectory.boolValue
            else { continue }
            urls.formUnion(recentFiles(in: URL(fileURLWithPath: path), suffix: "jsonl", hours: 1))
            urls.formUnion(recentFiles(in: URL(fileURLWithPath: path), suffix: "json", hours: 1))
        }
        return Array(urls.prefix(40))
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

    private func jsonObject(_ line: String) -> [String: Any]? {
        guard !line.isEmpty, let data = line.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static let isoFormatter = ISO8601DateFormatter()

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
            if let text = object[key] as? String, let date = Self.isoFormatter.date(from: text) {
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
