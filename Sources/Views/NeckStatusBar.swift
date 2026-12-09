import SwiftUI

/// The always-visible strip along the top of the island.
///
/// Left: CPU and GPU load as one compact "8%/48%" pair. Right: memory in use, or
/// a live waveform while music plays. The strip remains visible during expansion,
/// so the island feels continuous rather than swapped out for a different
/// surface. The bars are animated by Core Animation, so the always-visible
/// collapsed state costs no per-frame SwiftUI work.
struct NeckStatusBar: View {
    @ObservedObject var model: AppModel
    let width: CGFloat

    private enum Wings {
        /// The outermost edge of each wing. 12 pt leaves just enough room for the
        /// "11%/56%" pair at 14 pt without widening the island.
        static let inset: CGFloat = 12
    }

    private var wingWidth: CGFloat {
        max(0, (width - model.layout.notchWidth) / 2)
    }

    private var cpuText: String {
        guard let value = model.metrics.cpuUsage else { return "—" }
        return "\(Int(value.rounded()))%"
    }

    private var gpuText: String? {
        guard let value = model.metrics.gpuUsage else { return nil }
        return "\(Int(value.rounded()))%"
    }

    private var memoryText: String {
        guard let value = model.metrics.memoryUsage else { return "—" }
        return "\(Int(value.rounded()))%"
    }

    var body: some View {
        HStack(spacing: 0) {
            cpuGpuPair
                .frame(width: max(0, wingWidth - Wings.inset), alignment: .leading)
                .padding(.leading, Wings.inset)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("CPU 与 GPU 使用率")
                .accessibilityValue(gpuText.map { "\(cpuText)，\($0)" } ?? cpuText)

            Spacer(minLength: 0)
                .frame(width: model.layout.notchWidth)

            HStack(spacing: 5) {
                if !model.isExpanded {
                    rightWing
                }
            }
            .frame(width: max(0, wingWidth - Wings.inset), alignment: .trailing)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(rightWingLabel)
            .accessibilityValue(rightWingValue)
            .accessibilityHidden(model.isExpanded)
            .padding(.trailing, Wings.inset)
        }
        .frame(width: max(0, width), height: max(model.layout.notchHeight, 34))
        .accessibilityElement(children: .contain)
    }

    /// Music takes over the whole right wing: while a track is loaded the two
    /// metric rows give way to a single centred waveform, so the strip reads as
    /// "CPU/GPU · now playing" instead of four competing numbers.
    @ViewBuilder
    private var rightWing: some View {
        if let track = model.track {
            waveform(track)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                pairRow(color: Theme.peach, text: memoryText)

                switch model.primaryWingContent {
                case .download:
                    pairRow(color: Theme.violet, text: downloadText)
                case .inputMethod:
                    pairRow(color: Theme.secondaryText, text: model.inputMethod?.shortName ?? "—")
                case .clock:
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        pairRow(color: Theme.violet, text: clockText(context.date))
                    }
                case .network:
                    pairRow(color: Theme.mint, text: model.metrics.localNetwork?.ipv4 ?? "未连接")
                }
            }
        }
    }

    private func waveform(_ track: NowPlayingTrack) -> some View {
        WaveformView(
            isPlaying: track.isPlaying,
            color: Color(artworkTint: track.tint),
            style: model.waveformStyle,
            barCount: 5,
            animated: !model.reduceMotion
        )
        .frame(width: 30, height: 14)
    }

    private func pairRow(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 4, height: 4)
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private func clockText(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    /// Download speed in the narrowest readable form: "0K/s", "840K/s", "2.1M/s".
    private var downloadText: String {
        guard let bytes = model.metrics.downloadBytesPerSecond else { return "—" }
        let kilobytes = bytes / 1024
        if kilobytes < 1000 {
            return String(format: "%.0fK/s", max(0, kilobytes))
        }
        let megabytes = kilobytes / 1024
        if megabytes < 100 {
            return String(format: "%.1fM/s", megabytes)
        }
        return String(format: "%.0fM/s", megabytes)
    }

    private var rightWingLabel: String {
        model.track == nil ? model.primaryWingContent.title : "正在播放"
    }

    private var rightWingValue: String {
        if let track = model.track {
            let state = track.isPlaying ? "" : "，已暂停"
            return "\(track.title)，\(track.artist)\(state)"
        }

        let memory = "内存 \(memoryText)"
        switch model.primaryWingContent {
        case .download: return "\(memory)，下载 \(downloadText)"
        case .inputMethod: return "\(memory)，输入法 \(model.inputMethod?.name ?? "未知")"
        case .clock: return "\(memory)，\(clockText(.now))"
        case .network: return "\(memory)，\(model.metrics.localNetwork?.ipv4 ?? "未连接")"
        }
    }

    /// CPU and GPU stacked as two short rows rather than squeezed into one
    /// "11%/56%" token. Each reading keeps its own colour dot, so the pair stays
    /// readable at wing width even when both numbers are three digits.
    private var cpuGpuPair: some View {
        VStack(alignment: .leading, spacing: 1) {
            metricRow(color: Theme.mint, text: cpuText)
            if let gpuText {
                metricRow(color: Theme.periwinkle, text: gpuText)
            }
        }
    }

    private func metricRow(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 4, height: 4)
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}
