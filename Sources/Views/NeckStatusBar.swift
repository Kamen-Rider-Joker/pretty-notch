import SwiftUI

/// The always-visible strip along the top of the island.
///
/// Idle: CPU and GPU on the left, memory plus the reading chosen in settings on
/// the right. While a track plays the strip becomes "now playing": the left wing
/// is the album cover and the right wing is the waveform. The strip keeps showing
/// while the panel is expanded, where it goes back to the four numbers on both
/// sides. The bars are animated by Core Animation, so the always-visible
/// collapsed state costs no per-frame SwiftUI work.
struct NeckStatusBar: View {
    @ObservedObject var model: AppModel
    let width: CGFloat

    private enum Wings {
        /// The outermost edge of each wing. 12 pt keeps the rows off the island's
        /// rounded shoulders.
        static let inset: CGFloat = 12
    }

    private var wingWidth: CGFloat {
        max(0, (width - model.layout.notchWidth) / 2)
    }

    /// Collapsed playback hands the left wing to the album cover. Expanded, the
    /// card already shows a large cover, so the wing goes back to the numbers.
    private var showsArtwork: Bool {
        model.track != nil && !model.isExpanded
    }

    var body: some View {
        HStack(spacing: 0) {
            leftWing
                .frame(width: max(0, wingWidth - Wings.inset), alignment: .leading)
                .padding(.leading, Wings.inset)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("CPU 与 GPU 使用率")
                .accessibilityValue(gpuText.map { "\(cpuText)，\($0)" } ?? cpuText)
                .accessibilityHidden(showsArtwork)

            Spacer(minLength: 0)
                .frame(width: model.layout.notchWidth)

            rightWing
                .frame(width: max(0, wingWidth - Wings.inset), alignment: .trailing)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(rightWingLabel)
                .accessibilityValue(rightWingValue)
                .padding(.trailing, Wings.inset)
        }
        .frame(width: max(0, width), height: max(model.layout.notchHeight, 34))
        .accessibilityElement(children: .contain)
    }

    // MARK: - Wings

    @ViewBuilder
    private var leftWing: some View {
        if let track = model.track, showsArtwork {
            if let artwork = track.artwork {
                SpinningArtworkView(
                    image: artwork,
                    size: 24,
                    isPlaying: track.isPlaying && !model.reduceMotion
                )
                .frame(width: 24, height: 24)
            } else {
                ArtworkView(
                    image: nil,
                    tint: Color(artworkTint: track.tint),
                    size: 24,
                    circular: true
                )
            }
        } else {
            cpuGpuPair
        }
    }

    /// Music takes over the whole right wing: while a track is loaded the two
    /// metric rows give way to a single centred waveform.
    @ViewBuilder
    private var rightWing: some View {
        if let track = model.track, !model.isExpanded {
            waveform(track)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                metricRow(color: Theme.peach, value: memoryValue, unit: memoryUnit)

                switch model.primaryWingContent {
                case .download:
                    metricRow(color: Theme.violet, value: downloadValue, unit: downloadUnit)
                case .inputMethod:
                    metricRow(color: Theme.secondaryText, value: model.inputMethod?.shortName ?? "—")
                case .clock:
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        metricRow(color: Theme.violet, value: clockText(context.date))
                    }
                case .network:
                    metricRow(
                        color: Theme.mint,
                        value: model.metrics.localNetwork?.ipv4 ?? "未连接"
                    )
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

    // MARK: - Rows

    /// One reading: a colour dot, the number at 12 pt, and its unit smaller and
    /// dimmer. Units must not compete with the numbers — "K/s" set at 12 pt made
    /// the download row look bigger than the memory row right above it.
    private func metricRow(color: Color, value: String, unit: String = "") -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 4, height: 4)

            HStack(alignment: .firstTextBaseline, spacing: 0.5) {
                Text(value)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
    }

    /// CPU and GPU stacked as two short rows rather than squeezed into one
    /// "11%/56%" token. Each reading keeps its own colour dot, so the pair stays
    /// readable at wing width even when both numbers are three digits.
    private var cpuGpuPair: some View {
        VStack(alignment: .leading, spacing: 1) {
            metricRow(color: Theme.mint, value: cpuValue, unit: cpuUnit)
            if !gpuValue.isEmpty {
                metricRow(color: Theme.periwinkle, value: gpuValue, unit: gpuUnit)
            }
        }
    }

    // MARK: - Readings

    private var cpuValue: String { percentParts(model.metrics.cpuUsage).value }
    private var cpuUnit: String { percentParts(model.metrics.cpuUsage).unit }
    private var gpuValue: String { percentParts(model.metrics.gpuUsage).value }
    private var gpuUnit: String { percentParts(model.metrics.gpuUsage).unit }
    private var memoryValue: String { percentParts(model.metrics.memoryUsage).value }
    private var memoryUnit: String { percentParts(model.metrics.memoryUsage).unit }

    private var cpuText: String { text(of: model.metrics.cpuUsage) }
    private var gpuText: String? {
        model.metrics.gpuUsage.map(text(of:))
    }
    private var memoryText: String { text(of: model.metrics.memoryUsage) }

    private func percentParts(_ value: Double?) -> (value: String, unit: String) {
        guard let value else { return ("—", "") }
        return ("\(Int(value.rounded()))", "%")
    }

    private func text(of value: Double?) -> String {
        guard let value else { return "—" }
        return "\(Int(value.rounded()))%"
    }

    private func clockText(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    /// Download speed split so the number and its unit can be typeset apart.
    private var downloadParts: (value: String, unit: String) {
        guard let bytes = model.metrics.downloadBytesPerSecond else { return ("—", "") }
        let kilobytes = bytes / 1024
        if kilobytes < 1000 {
            return (String(format: "%.0f", max(0, kilobytes)), "K/s")
        }
        let megabytes = kilobytes / 1024
        if megabytes < 100 {
            return (String(format: "%.1f", megabytes), "M/s")
        }
        return (String(format: "%.0f", megabytes), "M/s")
    }

    private var downloadValue: String { downloadParts.value }
    private var downloadUnit: String { downloadParts.unit }
    private var downloadText: String { downloadParts.value + downloadParts.unit }

    // MARK: - Accessibility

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
}
