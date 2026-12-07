import SwiftUI

/// The always-visible strip along the top of the island.
///
/// Left: live CPU load. Right: compact artwork plus a live waveform. The strip
/// remains visible during expansion, so the island feels continuous rather than
/// swapped out for a different surface. The bars are animated by Core Animation,
/// so the always-visible collapsed state costs no per-frame SwiftUI work.
struct NeckStatusBar: View {
    @ObservedObject var model: AppModel
    let width: CGFloat

    private var wingWidth: CGFloat {
        max(0, (width - model.layout.notchWidth) / 2)
    }

    private var cpuText: String {
        guard let value = model.metrics.cpuUsage else { return "—" }
        return "\(Int(value.rounded()))%"
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                Circle()
                    .fill(Theme.mint.opacity(0.95))
                    .frame(width: 4, height: 4)
                Image(systemName: "cpu")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Theme.mint.opacity(0.9))
                Text(cpuText)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.primaryText.opacity(0.86))
            }
            .frame(width: max(0, wingWidth - 14), alignment: .leading)
            .padding(.leading, 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("CPU 使用率")
            .accessibilityValue(cpuText)

            Spacer(minLength: 0)
                .frame(width: model.layout.notchWidth)

            HStack(spacing: 4) {
                if let artwork = model.track?.artwork {
                    Image(nsImage: artwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .stroke(Color.white.opacity(0.15), lineWidth: 0.5)
                        )
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 18, height: 18)
                }

                WaveformView(
                    isPlaying: model.track?.isPlaying ?? false,
                    color: model.track.map { Color(artworkTint: $0.tint) } ?? Theme.secondaryText,
                    barCount: 4,
                    animated: !model.reduceMotion
                )
                .frame(width: 18, height: 12)
            }
            .frame(width: max(0, wingWidth - 14), alignment: .trailing)
            .padding(.trailing, 14)
        }
        .frame(width: max(0, width), height: max(model.layout.notchHeight, 34))
        .accessibilityElement(children: .contain)
    }
}
