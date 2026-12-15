import Foundation
import XCTest

@testable import PrettyNotch

final class PlaybackTests: XCTestCase {
    private func track(rate: Double = 1, source: String? = "com.apple.Music", title: String = "Song") -> NowPlayingTrack
    {
        NowPlayingTrack(
            id: title, title: title, artist: "未知艺术家", album: "", duration: 100,
            elapsedAtReference: 5, referenceDate: Date(timeIntervalSince1970: 0), playbackRate: rate,
            artwork: nil, tint: nil, sourceBundleID: source, sourceName: ""
        )
    }

    func testPlaybackPositionFollowsSpeedAndStaysWithinTrack() {
        let tenSeconds = Date(timeIntervalSince1970: 10)
        XCTAssertEqual(track(rate: 2).elapsed(at: tenSeconds), 25)
        XCTAssertEqual(track(rate: 0.5).elapsed(at: tenSeconds), 10)
        XCTAssertEqual(track(rate: 0).elapsed(at: tenSeconds), 5)
        XCTAssertEqual(track(rate: 2).elapsed(at: Date(timeIntervalSince1970: 60)), 100)
    }

    @MainActor
    func testLateAppleScriptCannotReplaceNewerStreamTrack() throws {
        let service = NowPlayingService()
        var titles: [String] = []
        service.onTrackChanged = { if let track = $0 { titles.append(track.title) } }
        let revision = service.playbackRevision
        let oldTrack = ScriptedTrack(
            title: "Old", artist: "", album: "", duration: 100, elapsed: 0,
            isPlaying: false, player: ScriptedPlayer.supported[0]
        )
        let result = ScriptedPlayerAutomation.FetchResult(track: oldTrack, permissionDenied: false)
        service.applyScriptedResult(result, revision: revision)
        let snapshot = try XCTUnwrap(
            MediaRemoteAdapter.snapshot(from: ["title": "New", "bundleIdentifier": "com.spotify.client"])
        )
        service.applyAdapterResult(snapshot)
        service.applyScriptedResult(result, revision: revision)
        XCTAssertEqual(titles, ["Old", "New"])
    }

    @MainActor
    func testLyricsOnlySendMusicMetadataAndReplayFromCacheAfterAssignment() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LyricsStub.self]
        let service = LyricsService(configuration: configuration)
        for source in ["com.apple.QuickTimePlayerX", "com.apple.Safari", "example.fake.music", nil] {
            let video = track(source: source, title: "private.mov")
            let result = await withCheckedContinuation { continuation in
                service.onLyricsChanged = { _, lyrics in continuation.resume(returning: lyrics) }
                service.load(for: video)
            }
            XCTAssertNil(result)
        }
        XCTAssertEqual(LyricsStub.requests, [])

        let song = track()
        var currentID: String?
        for _ in 0..<2 {
            currentID = nil
            let received = expectation(description: "lyrics")
            service.onLyricsChanged = { id, lyrics in
                XCTAssertEqual(id, currentID)
                XCTAssertEqual(lyrics?.line(at: 1)?.text, "line")
                received.fulfill()
            }
            // The Combine subscriber fires before the model commits the new song.
            service.load(for: song)
            currentID = song.id
            await fulfillment(of: [received], timeout: 2)
        }
        XCTAssertEqual(LyricsStub.requests, ["Song"])
    }
}

private final class LyricsStub: URLProtocol {
    private static let lock = NSLock()
    private static var queries: [String] = []
    static var requests: [String] { lock.withLock { queries } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
        Self.lock.withLock { Self.queries.append(query ?? "") }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let data = Data(#"[{"trackName":"Song","syncedLyrics":"[00:01]line"}]"#.utf8)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
