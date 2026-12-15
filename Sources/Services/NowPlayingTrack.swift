import AppKit

/// A snapshot of the system-wide now-playing session.
///
/// Playback progress is derived from the reference timestamp instead of being
/// published every second. That keeps the UI smooth without a dedicated timer
/// in the model layer.
struct NowPlayingTrack: Identifiable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let elapsedAtReference: TimeInterval
    let referenceDate: Date
    let playbackRate: Double
    let artwork: NSImage?
    let tint: NSColor?
    let sourceBundleID: String?
    let sourceName: String

    var isPlaying: Bool {
        playbackRate > 0.001
    }

    func elapsed(at date: Date = Date()) -> TimeInterval {
        var value = elapsedAtReference
        if isPlaying {
            value += max(0, date.timeIntervalSince(referenceDate)) * playbackRate
        }
        if duration > 0 {
            value = min(value, duration)
        }
        return max(0, value)
    }

    func progress(at date: Date = Date()) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, elapsed(at: date) / duration))
    }

    func copy(withArtwork artwork: NSImage?, tint: NSColor?) -> NowPlayingTrack {
        NowPlayingTrack(
            id: id,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            elapsedAtReference: elapsedAtReference,
            referenceDate: referenceDate,
            playbackRate: playbackRate,
            artwork: artwork,
            tint: tint,
            sourceBundleID: sourceBundleID,
            sourceName: sourceName
        )
    }
}
