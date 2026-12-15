import Foundation

/// Matches the current track against LRCLIB (or QQ Music lyrics for QQ Music
/// tracks) and parses its synced lyrics.
///
/// Only the track title and artist are sent, and only when lyrics are enabled
/// and the track changes. Results are cached for the session.
@MainActor
final class LyricsService {
    /// Called on the main queue with the track id the result belongs to.
    var onLyricsChanged: ((String, SyncedLyrics?) -> Void)?

    private struct LRCLIBResult: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let syncedLyrics: String?
        let instrumental: Bool?
    }

    private struct QQSearchResponse: Decodable {
        let data: QQData?
    }

    private struct QQData: Decodable {
        let song: QQSongList?
    }

    private struct QQSongList: Decodable {
        let list: [QQSong]?
    }

    private struct QQSong: Decodable {
        let songmid: String
        let songname: String
        let singer: [QQSinger]?
        let interval: Int?
    }

    private struct QQSinger: Decodable {
        let name: String?
    }

    private struct QQLyricResponse: Decodable {
        let lyric: String?
    }

    private final class Box: NSObject {
        let lyrics: SyncedLyrics
        init(_ lyrics: SyncedLyrics) { self.lyrics = lyrics }
    }

    private let cache = NSCache<NSString, Box>()
    private let session: URLSession
    private var task: Task<Void, Never>?
    private var currentTrackID: String?

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 8
        configuration.httpAdditionalHeaders = [
            "User-Agent": "PrettyNotch/1.0 (macOS)",
            "Accept": "application/json",
        ]
        session = URLSession(configuration: configuration)
        cache.countLimit = 48
    }

    // Now Playing also covers browser tabs and local documents. Their titles must
    // never become search terms, even when the user has enabled online lyrics.
    private static let musicSources: Set<String> = [
        "com.apple.music", "com.spotify.client", "com.tencent.qqmusicmac",
        "com.netease.163music", "com.tidal.desktop",
    ]

    func load(for track: NowPlayingTrack) {
        task?.cancel()
        currentTrackID = track.id

        // @Published sends the new track before committing it. Even a cache hit
        // must be delivered after the subscriber has returned.
        task = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let source = track.sourceBundleID?.lowercased(),
                Self.musicSources.contains(source), !title.isEmpty
            else {
                self.finish(trackID: track.id, lyrics: nil)
                return
            }
            if let cached = self.cache.object(forKey: track.id as NSString) {
                self.finish(trackID: track.id, lyrics: cached.lyrics)
                return
            }

            let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let query = artist.isEmpty || artist == "未知艺术家" ? title : title + " " + artist
            let lyrics = await self.search(query: query, track: track)
            guard !Task.isCancelled else { return }
            if let lyrics {
                self.cache.setObject(Box(lyrics), forKey: track.id as NSString)
            }
            self.finish(trackID: track.id, lyrics: lyrics)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        currentTrackID = nil
    }

    // MARK: - Network

    private func search(query: String, track: NowPlayingTrack) async -> SyncedLyrics? {
        if track.sourceBundleID?.lowercased().contains("qqmusic") == true,
            let lyrics = await searchQQ(query: query, track: track)
        {
            return lyrics
        }
        guard !Task.isCancelled else { return nil }
        return await searchLRCLIB(query: query, track: track)
    }

    private func searchLRCLIB(query: String, track: NowPlayingTrack) async -> SyncedLyrics? {
        guard var components = URLComponents(string: "https://lrclib.net/api/search") else {
            return nil
        }
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 5

        do {
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled,
                let http = response as? HTTPURLResponse,
                (200..<300).contains(http.statusCode),
                let results = try? JSONDecoder().decode([LRCLIBResult].self, from: data)
            else { return nil }

            let candidates =
                results
                .filter { !($0.instrumental ?? false) }
                .compactMap { result -> (LRCLIBResult, String, Double)? in
                    guard let lrc = result.syncedLyrics, !lrc.isEmpty else { return nil }
                    let value = score(result, track: track)
                    guard value > 0 else { return nil }
                    return (result, lrc, value)
                }
            guard let best = candidates.max(by: { $0.2 < $1.2 }) else { return nil }
            return SyncedLyrics.parse(lrc: best.1)
        } catch {
            return nil
        }
    }

    private func searchQQ(query: String, track: NowPlayingTrack) async -> SyncedLyrics? {
        guard
            var components = URLComponents(
                string: "https://c.y.qq.com/soso/fcgi-bin/client_search_cp"
            )
        else { return nil }
        components.queryItems = [
            URLQueryItem(name: "w", value: query),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "n", value: "6"),
            URLQueryItem(name: "p", value: "1"),
        ]
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled,
                let http = response as? HTTPURLResponse,
                (200..<300).contains(http.statusCode),
                let payload = try? JSONDecoder().decode(QQSearchResponse.self, from: data),
                let songs = payload.data?.song?.list, !songs.isEmpty
            else { return nil }

            let candidates = songs.compactMap { song -> (QQSong, Double)? in
                let value = score(song, track: track)
                guard value > 0 else { return nil }
                return (song, value)
            }
            guard let best = candidates.max(by: { $0.1 < $1.1 }) else { return nil }
            return await lyricQQ(songmid: best.0.songmid)
        } catch {
            return nil
        }
    }

    private func lyricQQ(songmid: String) async -> SyncedLyrics? {
        guard !songmid.isEmpty,
            var components = URLComponents(
                string: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg"
            )
        else { return nil }
        components.queryItems = [
            URLQueryItem(name: "songmid", value: songmid),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "nobase64", value: "1"),
        ]
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled,
                let http = response as? HTTPURLResponse,
                (200..<300).contains(http.statusCode),
                let payload = try? JSONDecoder().decode(QQLyricResponse.self, from: data),
                let raw = payload.lyric, !raw.isEmpty
            else { return nil }
            return SyncedLyrics.parse(lrc: decodeHTMLEntities(raw))
        } catch {
            return nil
        }
    }

    private func score(_ result: QQSong, track: NowPlayingTrack) -> Double {
        let resultTitle = normalize(result.songname)
        let title = normalize(track.title)
        guard !resultTitle.isEmpty,
            resultTitle == title || resultTitle.contains(title) || title.contains(resultTitle)
        else { return 0 }

        var score: Double = 100
        let resultArtist = normalize((result.singer ?? []).compactMap { $0.name }.joined())
        let artist = normalize(track.artist)
        if !artist.isEmpty, !resultArtist.isEmpty,
            resultArtist.contains(artist) || artist.contains(resultArtist)
        {
            score += 40
        }
        if let duration = result.interval, track.duration > 0 {
            let difference = abs(Double(duration) - track.duration)
            if difference <= 3 {
                score += 40
            } else if difference <= 10 {
                score += 20
            } else if difference <= 20 {
                score += 5
            } else {
                score -= min(25, difference / 4)
            }
        }
        return score
    }

    private func decodeHTMLEntities(_ text: String) -> String {
        var result = text
        let replacements = [
            "&amp;": "&",
            "&lt;": "<",
            "&gt;": ">",
            "&apos;": "'",
            "&#39;": "'",
            "&#10;": "\n",
            "&#13;": "\r",
            "&nbsp;": " ",
        ]
        for (entity, value) in replacements {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        return result
    }

    private func score(_ result: LRCLIBResult, track: NowPlayingTrack) -> Double {
        let resultTitle = normalize(result.trackName ?? "")
        let resultArtist = normalize(result.artistName ?? "")
        let title = normalize(track.title)
        let artist = normalize(track.artist)

        guard !resultTitle.isEmpty,
            resultTitle == title || resultTitle.contains(title) || title.contains(resultTitle)
        else { return 0 }

        var score: Double = 0
        if resultTitle == title {
            score += 100
        } else if resultTitle.contains(title) || title.contains(resultTitle) {
            score += 55
        }
        if !artist.isEmpty, resultArtist.contains(artist) || artist.contains(resultArtist) {
            score += 40
        }
        if let duration = result.duration, track.duration > 0 {
            let difference = abs(duration - track.duration)
            if difference <= 3 {
                score += 40
            } else if difference <= 10 {
                score += 20
            } else if difference <= 20 {
                score += 5
            } else {
                score -= min(25, difference / 4)
            }
        }
        score += 20
        return score
    }

    private func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return folded.filter { $0.isLetter || $0.isNumber }.lowercased()
    }

    private func finish(trackID: String, lyrics: SyncedLyrics?) {
        guard currentTrackID == trackID else { return }
        task = nil
        onLyricsChanged?(trackID, lyrics)
    }
}
