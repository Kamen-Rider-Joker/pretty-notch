import AppKit
import ApplicationServices
import CoreGraphics
import ImageIO

/// Reads the system-wide now-playing session.
///
/// Two sources are attempted in order:
/// 1. MediaRemote (private API). On macOS 15.4+ the daemon only serves clients
///    with Apple bundle identifiers or a private entitlement, so this often
///    returns an empty dictionary and is treated as a bonus path.
/// 2. Apple Events for Music, Spotify, and QuickTime. This uses public automation
///    APIs and requires the user to approve access the first time.
///
/// The fallback is intentionally scoped to the players a notch utility can show
/// reliably; unsupported players simply leave the card in its idle state.
@MainActor
final class NowPlayingService: NSObject {
    /// Delivered on the main queue.
    var onTrackChanged: ((NowPlayingTrack?) -> Void)?
    var onAvailabilityChanged: ((Bool) -> Void)?
    var onPermissionDeniedChanged: ((Bool) -> Void)?

    // MARK: - Private types

    private typealias GetNowPlayingInfo = @convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void
    private typealias SendCommand = @convention(c) (UInt32, CFDictionary?) -> Bool
    private typealias RegisterNotifications = @convention(c) (DispatchQueue) -> Void
    private typealias UnregisterNotifications = @convention(c) () -> Void

    private enum Key {
        static let title = "kMRMediaRemoteNowPlayingInfoTitle"
        static let artist = "kMRMediaRemoteNowPlayingInfoArtist"
        static let album = "kMRMediaRemoteNowPlayingInfoAlbum"
        static let duration = "kMRMediaRemoteNowPlayingInfoDuration"
        static let elapsed = "kMRMediaRemoteNowPlayingInfoElapsedTime"
        static let playbackRate = "kMRMediaRemoteNowPlayingInfoPlaybackRate"
        static let timestamp = "kMRMediaRemoteNowPlayingInfoTimestamp"
        static let artwork = "kMRMediaRemoteNowPlayingInfoArtworkData"
        static let clientBundleIdentifier = "kMRMediaRemoteNowPlayingInfoClientBundleIdentifier"
    }

    private enum MediaCommand: UInt32 {
        case play = 0
        case pause = 1
        case next = 4
        case previous = 5
    }

    private enum NotificationName {
        static let info = Foundation.Notification.Name("kMRMediaRemoteNowPlayingInfoDidChangeNotification")
        static let application = Foundation.Notification.Name(
            "kMRMediaRemoteNowPlayingApplicationDidChangeNotification")
        static let playing = Foundation.Notification.Name(
            "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification")
    }

    // MARK: - State

    private var frameworkHandle: UnsafeMutableRawPointer?
    private var getNowPlayingInfo: GetNowPlayingInfo?
    private var sendCommand: SendCommand?
    private var registerForNotifications: RegisterNotifications?
    private var unregisterForNotifications: UnregisterNotifications?

    private var pollTimer: Timer?
    private var pendingRefresh: DispatchWorkItem?
    private var adapterStream: MediaRemoteStream?
    private var lastAdapterEventAt = Date.distantPast
    private var nextAdapterFailureRefreshAt = Date.distantPast
    private var isRunning = false
    private var currentTrack: NowPlayingTrack?
    private let artworkCache = NSCache<NSString, NSImage>()
    private let tintCache = NSCache<NSString, NSColor>()
    private var artworkInFlight: Set<String> = []
    private var artworkFailures: Set<String> = []

    private let automationQueue = DispatchQueue(
        label: "com.yong.prettynotch.player-automation",
        qos: .utility
    )
    private let accessibilityQueue = DispatchQueue(
        label: "com.yong.prettynotch.qqmusic-accessibility",
        qos: .utility
    )
    private let adapterQueue = DispatchQueue(
        label: "com.yong.prettynotch.media-remote-adapter",
        qos: .utility
    )
    private let artworkQueue = DispatchQueue(
        label: "com.yong.prettynotch.media-remote-artwork",
        qos: .utility
    )
    private let automation = ScriptedPlayerAutomation()
    // A pushed snapshot supersedes reads already running on other queues.
    // Each completion can only finish the request that issued it.
    private(set) var playbackRevision: UInt = 0
    private var adapterRead: UInt?
    private var scriptedRead: UInt?
    private var accessibilityRead: UInt?
    private var usingAdapterTrack = false
    private var permissionDenied = false
    private var nextAutomationRetry = Date.distantPast

    // MARK: - Lifecycle

    func start() {
        guard !isRunning else { return }
        isRunning = true

        // Apple restricted MediaRemote to Apple-signed host processes in macOS
        // 15.4. Trying it there only produces a denied XPC round-trip every few
        // seconds, so prefer the public automation path on those systems.
        let mediaRemoteAvailable = Self.isMediaRemoteAllowedByOS && loadFramework()
        onAvailabilityChanged?(true)
        artworkCache.countLimit = 24
        tintCache.countLimit = 40

        if mediaRemoteAvailable {
            registerForNotifications?(DispatchQueue.main)

            let center = NotificationCenter.default
            center.addObserver(
                self,
                selector: #selector(nowPlayingDidChange(_:)),
                name: NotificationName.info,
                object: nil
            )
            center.addObserver(
                self,
                selector: #selector(nowPlayingDidChange(_:)),
                name: NotificationName.application,
                object: nil
            )
            center.addObserver(
                self,
                selector: #selector(nowPlayingDidChange(_:)),
                name: NotificationName.playing,
                object: nil
            )
        }

        startAdapterStream()
        // One bootstrap read covers a helper that takes a moment to connect;
        // after that the stream pushes changes without spawning a process.
        scheduleRefresh(after: 0.05)

        // The stream is event-driven, so this timer is only a watchdog for a
        // helper that dies or silently stops delivering updates. Two minutes is
        // once per quiet stretch, not three Perl spawns a minute while idle.
        let timer = Timer(timeInterval: 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.watchdogRefresh()
            }
        }
        timer.tolerance = 30.0
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        pollTimer?.invalidate()
        pollTimer = nil
        pendingRefresh?.cancel()
        pendingRefresh = nil
        adapterStream?.stop()
        adapterStream = nil
        lastAdapterEventAt = .distantPast
        nextAdapterFailureRefreshAt = .distantPast
        NotificationCenter.default.removeObserver(self)
        unregisterForNotifications?()
        artworkCache.removeAllObjects()
        tintCache.removeAllObjects()
        artworkInFlight.removeAll()
        artworkFailures.removeAll()
        playbackRevision &+= 1
        adapterRead = nil
        scriptedRead = nil
        accessibilityRead = nil
        usingAdapterTrack = false
        permissionDenied = false
        nextAutomationRetry = .distantPast

        if let frameworkHandle {
            dlclose(frameworkHandle)
        }
        frameworkHandle = nil
        getNowPlayingInfo = nil
        sendCommand = nil
        registerForNotifications = nil
        unregisterForNotifications = nil
    }

    // MARK: - Commands

    func togglePlayPause() {
        guard let currentTrack else {
            scheduleRefresh(after: 0)
            return
        }
        send(currentTrack.isPlaying ? .pause : .play)
    }

    func nextTrack() {
        send(.next)
    }

    func previousTrack() {
        send(.previous)
    }

    private func send(_ command: MediaCommand) {
        if usingAdapterTrack {
            let commandID = command.rawValue
            adapterQueue.async { [weak self] in
                _ = MediaRemoteAdapter.send(commandID)
                Task { @MainActor in
                    self?.scheduleRefresh(after: 0.35)
                }
            }
            return
        }

        if let bundleID = currentTrack?.sourceBundleID,
            let player = ScriptedPlayer.player(for: bundleID)
        {
            let scriptedCommand: ScriptedPlaybackCommand
            switch command {
            case .play: scriptedCommand = .play
            case .pause: scriptedCommand = .pause
            case .next: scriptedCommand = .next
            case .previous: scriptedCommand = .previous
            }

            let automation = self.automation
            automationQueue.async { [weak self] in
                let sent = automation.send(scriptedCommand, to: player)
                Task { @MainActor in
                    if !sent {
                        _ = self?.sendCommand?(command.rawValue, nil)
                    }
                    self?.scheduleRefresh(after: 0.35)
                }
            }
            return
        }

        if currentTrack?.sourceBundleID == QQMusicAccessibility.bundleID,
            let pid = QQMusicAccessibility.runningPID()
        {
            let qqCommand: QQMusicAccessibility.Command
            switch command {
            case .play: qqCommand = .play
            case .pause: qqCommand = .pause
            case .next: qqCommand = .next
            case .previous: qqCommand = .previous
            }

            accessibilityQueue.async { [weak self] in
                _ = QQMusicAccessibility.perform(qqCommand, pid: pid)
                Task { @MainActor in
                    self?.scheduleRefresh(after: 0.35)
                }
            }
            return
        }

        _ = sendCommand?(command.rawValue, nil)
        scheduleRefresh(after: 0.35)
    }

    // MARK: - Framework

    /// MediaRemote stopped serving third-party bundle identifiers on macOS 15.4.
    private static var isMediaRemoteAllowedByOS: Bool {
        if #available(macOS 15.4, *) {
            return false
        }
        return true
    }

    private func loadFramework() -> Bool {
        let paths = [
            "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote",
            "/System/Library/PrivateFrameworks/MediaRemote.framework/Versions/A/MediaRemote",
        ]

        for path in paths {
            if let handle = dlopen(path, RTLD_LAZY) {
                frameworkHandle = handle
                break
            }
        }

        guard let handle = frameworkHandle,
            let infoSymbol = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo"),
            let commandSymbol = dlsym(handle, "MRMediaRemoteSendCommand")
        else {
            return false
        }

        getNowPlayingInfo = unsafeBitCast(infoSymbol, to: GetNowPlayingInfo.self)
        sendCommand = unsafeBitCast(commandSymbol, to: SendCommand.self)

        if let registerSymbol = dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications") {
            registerForNotifications = unsafeBitCast(registerSymbol, to: RegisterNotifications.self)
        }
        if let unregisterSymbol = dlsym(handle, "MRMediaRemoteUnregisterForNowPlayingNotifications") {
            unregisterForNotifications = unsafeBitCast(unregisterSymbol, to: UnregisterNotifications.self)
        }
        return true
    }

    // MARK: - Refresh

    @objc private func nowPlayingDidChange(_ notification: Notification) {
        scheduleRefresh(after: 0.12)
    }

    private func scheduleRefresh(after delay: TimeInterval) {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.refreshNow()
            }
        }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func refreshNow() {
        requestAdapterNowPlaying()
    }

    private func watchdogRefresh() {
        // A healthy stream resets this on every delivered snapshot. If nothing
        // has arrived for a full interval, fall back to one lightweight read so
        // a stuck helper cannot leave the card stale forever.
        guard Date().timeIntervalSince(lastAdapterEventAt) > 110 else { return }
        requestAdapterNowPlaying()
    }

    private func startAdapterStream() {
        let stream = MediaRemoteStream(
            onSnapshot: { [weak self] snapshot in
                Task { @MainActor [weak self] in
                    guard let self, self.isRunning else { return }
                    self.lastAdapterEventAt = Date()
                    self.applyAdapterResult(snapshot)
                }
            },
            onFailure: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.isRunning else { return }
                    self.adapterStreamDidFail()
                }
            }
        )
        adapterStream = stream
        stream.start()
    }

    private func adapterStreamDidFail() {
        lastAdapterEventAt = .distantPast

        // Do not turn a crash loop into a process-spawn loop. The stream
        // restarts on its own after 1.5 s; this only seeds the fallback once.
        guard Date() >= nextAdapterFailureRefreshAt else { return }
        nextAdapterFailureRefreshAt = Date().addingTimeInterval(5)
        scheduleRefresh(after: 0.5)
    }

    /// The bundled adapter is the primary source on macOS 15.4+, where direct
    /// MediaRemote access is blocked for third-party apps. If it returns nothing,
    /// fall back to the direct/Apple Events/Accessibility paths.
    private func requestAdapterNowPlaying() {
        guard isRunning, adapterRead == nil else { return }
        let revision = playbackRevision
        adapterRead = revision

        adapterQueue.async { [weak self] in
            let snapshot = MediaRemoteAdapter.fetch()
            Task { @MainActor [weak self] in
                guard let self, self.adapterRead == revision else { return }
                self.adapterRead = nil
                guard self.playbackRevision == revision else { return }
                self.applyAdapterResult(snapshot)
            }
        }
    }

    func applyAdapterResult(_ snapshot: MediaRemoteAdapter.Snapshot?) {
        lastAdapterEventAt = Date()
        if snapshot == nil, scriptedRead == playbackRevision || accessibilityRead == playbackRevision {
            return
        }
        playbackRevision &+= 1

        guard let snapshot else {
            usingAdapterTrack = false
            refreshLegacyNowPlaying()
            return
        }

        usingAdapterTrack = true
        let identity = snapshot.identity
        let cachedArtwork = artworkCache.object(forKey: identity as NSString)
        let cachedTint = tintCache.object(forKey: identity as NSString)

        let track = NowPlayingTrack(
            id: identity,
            title: snapshot.title,
            artist: snapshot.artist.isEmpty ? "未知艺术家" : snapshot.artist,
            album: snapshot.album,
            duration: snapshot.duration,
            elapsedAtReference: snapshot.elapsed,
            referenceDate: snapshot.timestamp,
            playbackRate: snapshot.playbackRate,
            artwork: cachedArtwork,
            tint: cachedTint ?? ScriptedPlayerAutomation.tint(for: identity),
            sourceBundleID: snapshot.bundleIdentifier,
            sourceName: sourceName(for: snapshot.bundleIdentifier)
        )
        setPermissionDenied(false)
        publish(track)

        if cachedArtwork == nil {
            requestAdapterArtwork(for: identity)
        }
    }

    private func refreshLegacyNowPlaying() {
        guard let getNowPlayingInfo else {
            requestScriptedNowPlaying()
            return
        }

        let revision = playbackRevision
        getNowPlayingInfo(DispatchQueue.global(qos: .utility)) { [weak self] info in
            Task { @MainActor in
                guard let self, self.playbackRevision == revision else { return }
                let hasTitle = !self.stringValue(info[Key.title])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .isEmpty
                if hasTitle {
                    self.consume(info)
                } else {
                    self.requestScriptedNowPlaying()
                }
            }
        }
    }

    // MARK: - Apple Events fallback

    /// Queries supported players through public automation APIs.
    ///
    /// The work runs on a dedicated serial queue because NSAppleScript is neither
    /// reentrant nor fast enough to run on the main thread during animation.
    private func requestScriptedNowPlaying() {
        guard scriptedRead != playbackRevision else { return }
        guard Date() >= nextAutomationRetry else { return }

        let players = ScriptedPlayer.running()
        guard !players.isEmpty else {
            setPermissionDenied(false)
            requestAccessibilityNowPlaying()
            return
        }

        let revision = playbackRevision
        scriptedRead = revision
        let automation = self.automation
        automationQueue.async { [weak self] in
            let result = automation.fetch(from: players)
            Task { @MainActor in
                self?.applyScriptedResult(result, revision: revision)
            }
        }
    }

    func applyScriptedResult(_ result: ScriptedPlayerAutomation.FetchResult, revision: UInt) {
        if scriptedRead == revision { scriptedRead = nil }
        guard playbackRevision == revision else { return }
        usingAdapterTrack = false

        guard let scripted = result.track else {
            if result.permissionDenied {
                nextAutomationRetry = Date().addingTimeInterval(20)
                setPermissionDenied(true)
            } else {
                setPermissionDenied(false)
            }
            requestAccessibilityNowPlaying()
            return
        }

        nextAutomationRetry = .distantPast
        setPermissionDenied(false)

        let identity = [
            "script",
            scripted.player.bundleID,
            scripted.title,
            scripted.artist,
            scripted.album,
        ].joined(separator: "|")

        let track = NowPlayingTrack(
            id: identity,
            title: scripted.title,
            artist: scripted.artist.isEmpty ? "未知艺术家" : scripted.artist,
            album: scripted.album,
            duration: scripted.duration,
            elapsedAtReference: scripted.elapsed,
            referenceDate: Date(),
            playbackRate: scripted.isPlaying ? 1 : 0,
            artwork: nil,
            tint: ScriptedPlayerAutomation.tint(for: identity),
            sourceBundleID: scripted.player.bundleID,
            sourceName: scripted.player.displayName
        )
        publish(track)
    }

    /// QQ Music does not publish Apple Events or readable MediaRemote data on
    /// macOS 15.4+, but its transport bar exposes the current track through
    /// Accessibility. This fallback is best-effort and requires the user to have
    /// granted Accessibility (the same permission used by the menu bar guard).
    private func requestAccessibilityNowPlaying() {
        guard accessibilityRead != playbackRevision else { return }
        guard AXIsProcessTrusted(), let pid = QQMusicAccessibility.runningPID() else {
            if currentTrack != nil {
                publish(nil)
            }
            return
        }

        let revision = playbackRevision
        accessibilityRead = revision
        accessibilityQueue.async { [weak self] in
            let snapshot = QQMusicAccessibility.fetch(pid: pid)
            Task { @MainActor in
                self?.applyAccessibilityResult(snapshot, revision: revision)
            }
        }
    }

    private func applyAccessibilityResult(_ snapshot: QQMusicAccessibility.Snapshot?, revision: UInt) {
        if accessibilityRead == revision { accessibilityRead = nil }
        guard playbackRevision == revision else { return }
        usingAdapterTrack = false

        guard let snapshot else {
            if currentTrack != nil {
                publish(nil)
            }
            return
        }

        let identity = ["qqmusic", snapshot.title, snapshot.artist].joined(separator: "|")
        let track = NowPlayingTrack(
            id: identity,
            title: snapshot.title,
            artist: snapshot.artist.isEmpty ? "未知艺术家" : snapshot.artist,
            album: "",
            duration: 0,
            elapsedAtReference: 0,
            referenceDate: Date(),
            playbackRate: snapshot.isPlaying ? 1 : 0,
            artwork: nil,
            tint: ScriptedPlayerAutomation.tint(for: identity),
            sourceBundleID: QQMusicAccessibility.bundleID,
            sourceName: QQMusicAccessibility.displayName
        )
        setPermissionDenied(false)
        publish(track)
    }

    private func setPermissionDenied(_ denied: Bool) {
        guard permissionDenied != denied else { return }
        permissionDenied = denied
        onPermissionDeniedChanged?(denied)
    }

    func retryAccess() {
        nextAutomationRetry = .distantPast
        scheduleRefresh(after: 0)
    }

    private func publish(_ track: NowPlayingTrack?) {
        currentTrack = track
        onTrackChanged?(track)
    }

    // MARK: - MediaRemote payload

    private func consume(_ info: [String: Any]) {
        let title = stringValue(info[Key.title]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            requestScriptedNowPlaying()
            return
        }

        let artist = stringValue(info[Key.artist]).trimmingCharacters(in: .whitespacesAndNewlines)
        let album = stringValue(info[Key.album]).trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = max(0, doubleValue(info[Key.duration]) ?? 0)
        let elapsed = max(0, doubleValue(info[Key.elapsed]) ?? 0)
        let playbackRate = max(0, doubleValue(info[Key.playbackRate]) ?? 1)
        let timestamp = dateValue(info[Key.timestamp]) ?? Date()
        let sourceBundleID = stringValue(info[Key.clientBundleIdentifier])
        // Same content-based identity as the adapter: a player may rewrite its
        // now-playing item for an unchanged song, and the artwork must survive it.
        let trackID = MediaRemoteAdapter.Snapshot.identity(
            bundleIdentifier: sourceBundleID,
            title: title,
            artist: artist,
            album: album
        )
        let artworkData = dataValue(info[Key.artwork])

        let cachedArtwork = artworkCache.object(forKey: trackID as NSString)
        let cachedTint = tintCache.object(forKey: trackID as NSString)

        let track = NowPlayingTrack(
            id: trackID,
            title: title,
            artist: artist.isEmpty ? "未知艺术家" : artist,
            album: album,
            duration: duration,
            elapsedAtReference: elapsed,
            referenceDate: timestamp,
            playbackRate: playbackRate,
            artwork: cachedArtwork,
            tint: cachedTint,
            sourceBundleID: sourceBundleID,
            sourceName: sourceName(for: sourceBundleID)
        )

        setPermissionDenied(false)
        publish(track)

        if cachedArtwork == nil,
            let artworkData,
            !artworkInFlight.contains(trackID),
            !artworkFailures.contains(trackID)
        {
            decodeArtwork(artworkData, trackID: trackID)
        }
    }

    // MARK: - Parsing helpers

    private func stringValue(_ raw: Any?) -> String {
        if let string = raw as? String { return string }
        if let string = raw as? NSString { return string as String }
        return ""
    }

    private func doubleValue(_ raw: Any?) -> Double? {
        if let number = raw as? NSNumber { return number.doubleValue }
        if let value = raw as? Double { return value }
        if let value = raw as? Int { return Double(value) }
        return nil
    }

    private func dateValue(_ raw: Any?) -> Date? {
        if let date = raw as? Date { return date }
        if let date = raw as? NSDate { return date as Date }
        return nil
    }

    private func dataValue(_ raw: Any?) -> Data? {
        if let data = raw as? Data { return data }
        if let data = raw as? NSData { return data as Data }
        return nil
    }

    private func sourceName(for bundleID: String?) -> String {
        guard let bundleID = bundleID?.lowercased(), !bundleID.isEmpty else {
            return "正在播放"
        }
        if bundleID.contains("qqmusic") { return "QQ 音乐" }
        if bundleID.contains("netease") { return "网易云音乐" }
        if bundleID.contains("music") { return "Music" }
        if bundleID.contains("spotify") { return "Spotify" }
        if bundleID.contains("podcasts") { return "播客" }
        if bundleID.contains("quicktime") { return "QuickTime" }
        if bundleID.contains("safari") { return "Safari" }
        if bundleID.contains("tidal") { return "TIDAL" }
        return "正在播放"
    }

    // MARK: - Artwork

    /// The stream intentionally omits artwork. Once a track is known, fetch its
    /// cover with a single one-shot adapter read and let the existing cache and
    /// decoder handle the image.
    private func requestAdapterArtwork(for trackID: String) {
        guard isRunning, !trackID.isEmpty,
            artworkCache.object(forKey: trackID as NSString) == nil,
            !artworkInFlight.contains(trackID),
            !artworkFailures.contains(trackID)
        else { return }

        artworkInFlight.insert(trackID)
        artworkQueue.async { [weak self] in
            let artwork = MediaRemoteAdapter.fetchArtwork()
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                guard let artwork else {
                    self.artworkInFlight.remove(trackID)
                    self.noteArtworkFailure(trackID)
                    return
                }
                guard artwork.trackID == trackID else {
                    self.artworkInFlight.remove(trackID)
                    return
                }
                self.decodeArtwork(artwork.data, trackID: trackID)
            }
        }
    }

    private func noteArtworkFailure(_ trackID: String) {
        if artworkFailures.count > 80 {
            artworkFailures.removeAll()
        }
        artworkFailures.insert(trackID)
    }

    private func decodeArtwork(_ data: Data, trackID: String) {
        artworkInFlight.insert(trackID)
        let expectedID = trackID

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard
                let source = CGImageSourceCreateWithData(
                    data as CFData,
                    [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                ),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else {
                Task { @MainActor in
                    self?.artworkInFlight.remove(expectedID)
                    if let self, self.artworkFailures.count > 80 {
                        self.artworkFailures.removeAll()
                    }
                    self?.artworkFailures.insert(expectedID)
                }
                return
            }

            let tint = image.averageColor()
            Task { @MainActor in
                guard let self else { return }
                self.artworkInFlight.remove(expectedID)
                self.artworkCache.setObject(
                    NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)),
                    forKey: expectedID as NSString
                )
                if let tint {
                    self.tintCache.setObject(tint, forKey: expectedID as NSString)
                }

                if var current = self.currentTrack, current.id == expectedID {
                    current = current.copy(
                        withArtwork: self.artworkCache.object(forKey: expectedID as NSString),
                        tint: self.tintCache.object(forKey: expectedID as NSString)
                    )
                    self.currentTrack = current
                    self.onTrackChanged?(current)
                }
            }
        }
    }
}

// MARK: - Average artwork color

extension CGImage {
    /// Downsamples the artwork to a single pixel to obtain a stable glow color.
    fileprivate func averageColor() -> NSColor? {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard
            let context = CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return nil
        }

        context.interpolationQuality = .high
        context.draw(self, in: CGRect(x: 0, y: 0, width: 1, height: 1))

        return NSColor(
            srgbRed: CGFloat(pixel[0]) / 255,
            green: CGFloat(pixel[1]) / 255,
            blue: CGFloat(pixel[2]) / 255,
            alpha: 1
        )
    }
}
