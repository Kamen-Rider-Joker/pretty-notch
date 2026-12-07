import Foundation

/// A parsed LRC timeline. Lines are sorted and looked up by playback position.
struct SyncedLyrics: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        let time: TimeInterval
        let text: String
    }

    let lines: [Line]

    func line(at time: TimeInterval) -> Line? {
        guard !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count - 1
        var found: Line?

        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= time {
                found = lines[mid]
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return found
    }

    static func parse(lrc: String) -> SyncedLyrics? {
        var offset: TimeInterval = 0
        var parsed: [Line] = []
        let timestampPattern = try? NSRegularExpression(
            pattern: #"\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]"#
        )
        let offsetPattern = try? NSRegularExpression(pattern: #"\[offset:([+-]?\d+)\]"#)

        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if let match = offsetPattern?.firstMatch(
                in: line,
                range: NSRange(line.startIndex..., in: line)
            ), let range = Range(match.range(at: 1), in: line) {
                offset = (Double(line[range]) ?? 0) / 1000
                continue
            }

            guard let regex = timestampPattern else { continue }
            let matches = regex.matches(
                in: line,
                range: NSRange(line.startIndex..., in: line)
            )
            guard !matches.isEmpty,
                let textRange = Range(matches.last!.range, in: line)
            else { continue }

            let text = String(line[textRange.upperBound...])
                .trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }

            for match in matches {
                guard let minuteRange = Range(match.range(at: 1), in: line),
                    let secondRange = Range(match.range(at: 2), in: line)
                else { continue }

                let minutes = Double(line[minuteRange]) ?? 0
                let seconds = Double(line[secondRange]) ?? 0
                var fraction: Double = 0
                if let fractionRange = Range(match.range(at: 3), in: line) {
                    let digits = line[fractionRange]
                    switch digits.count {
                    case 1: fraction = (Double(digits) ?? 0) / 10
                    case 2: fraction = (Double(digits) ?? 0) / 100
                    default: fraction = (Double(digits) ?? 0) / 1000
                    }
                }

                let time = max(0, minutes * 60 + seconds + fraction - offset)
                parsed.append(Line(time: time, text: text))
            }
        }

        guard !parsed.isEmpty else { return nil }
        parsed.sort { $0.time < $1.time }
        return SyncedLyrics(lines: parsed)
    }
}
