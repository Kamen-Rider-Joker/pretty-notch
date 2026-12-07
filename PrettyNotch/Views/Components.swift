import AppKit
import QuartzCore
import SwiftUI

/// A compact circular icon button used in the island header.
struct SymbolButton: View {
    let systemName: String
    let label: String
    var isActive = false
    var size: CGFloat = 26
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isActive ? Theme.mint : Theme.secondaryText)
                .frame(width: size, height: size)
                .background(
                    Circle().fill(
                        isActive
                            ? Theme.mint.opacity(0.15)
                            : Color.white.opacity(isHovering ? 0.11 : 0.055)
                    )
                )
                .overlay(
                    Circle().stroke(
                        isActive ? Theme.mint.opacity(0.35) : Theme.cardStroke,
                        lineWidth: 0.8
                    )
                )
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { isHovering = $0 }
        .accessibilityLabel(Text(label))
        .help(label)
    }
}

/// A tactile press response used by every custom control.
struct PressScaleButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.9

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1)
            .animation(
                .spring(response: 0.22, dampingFraction: 0.72),
                value: configuration.isPressed
            )
    }
}

/// A filled trend line for the last 32 samples.
struct Sparkline: View {
    let values: [Double]
    let accent: Color

    var body: some View {
        Canvas { context, size in
            guard values.count > 1, size.width > 1, size.height > 1 else { return }

            let inset: CGFloat = 1.5
            let usableHeight = max(1, size.height - inset * 2)
            let step = size.width / CGFloat(values.count - 1)
            let points = values.enumerated().map { index, value in
                CGPoint(
                    x: CGFloat(index) * step,
                    y: inset + usableHeight - CGFloat(min(max(value, 0), 100) / 100) * usableHeight
                )
            }

            var line = Path()
            line.addLines(points)

            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()

            context.fill(
                fill,
                with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.20), accent.opacity(0.0)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            context.stroke(
                line,
                with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.55), accent]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: size.width, y: 0)
                ),
                style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
            )

            if let last = points.last {
                let dot = CGRect(x: last.x - 1.6, y: last.y - 1.6, width: 3.2, height: 3.2)
                context.fill(Path(ellipseIn: dot), with: .color(accent))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Expressive waveform bars.
///
/// The expanded card is animated by Core Animation layers rather than a SwiftUI
/// display-list timer. The render server interpolates five tiny scale transforms,
/// so the app itself stays idle. Collapsed wings and reduced-motion states render
/// a single static canvas frame.
struct WaveformView: View {
    let isPlaying: Bool
    let color: Color
    var barCount = 5
    var animated = true

    private let pausedHeights: [CGFloat] = [0.35, 0.62, 0.42, 0.72, 0.30, 0.55, 0.40]
    private let playingHeights: [CGFloat] = [0.44, 0.78, 0.56, 0.92, 0.38, 0.68, 0.50]

    var body: some View {
        Group {
            if animated && isPlaying {
                LayerWaveform(color: color, barCount: barCount, levels: playingHeights)
            } else {
                Canvas { context, size in
                    let levels = isPlaying ? playingHeights : pausedHeights
                    drawBars(in: context, size: size) { index in
                        levels[index % levels.count]
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(isPlaying ? "音乐播放中" : "音乐已暂停")
    }

    private func drawBars(
        in context: GraphicsContext,
        size: CGSize,
        level: (Int) -> CGFloat
    ) {
        guard size.width > 1, size.height > 1, barCount > 0 else { return }

        let gap: CGFloat = 2
        let barWidth = max(1.5, (size.width - CGFloat(barCount - 1) * gap) / CGFloat(barCount))
        let opacity: Double = isPlaying ? 0.92 : 0.32

        for index in 0..<barCount {
            let barHeight = max(2, min(1, level(index)) * size.height)
            let rect = CGRect(
                x: CGFloat(index) * (barWidth + gap),
                y: (size.height - barHeight) / 2,
                width: barWidth,
                height: barHeight
            )
            context.fill(
                Path(roundedRect: rect, cornerRadius: barWidth / 2),
                with: .color(color.opacity(opacity))
            )
        }
    }
}

private struct LayerWaveform: NSViewRepresentable {
    let color: Color
    let barCount: Int
    let levels: [CGFloat]

    func makeNSView(context: Context) -> WaveformLayerView {
        WaveformLayerView()
    }

    func updateNSView(_ nsView: WaveformLayerView, context: Context) {
        nsView.configure(
            barCount: barCount,
            color: NSColor(color),
            levels: levels
        )
    }
}

/// A view whose bars are animated by CABasicAnimation in the render server.
final class WaveformLayerView: NSView {
    private var bars: [CALayer] = []
    private var barColor = NSColor.white
    private var levels: [CGFloat] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("WaveformLayerView is created in code only")
    }

    func configure(barCount: Int, color: NSColor, levels: [CGFloat]) {
        barColor = color
        self.levels = levels

        if bars.count != barCount {
            rebuildBars(count: barCount)
        }
        updateAppearance()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        layoutBars()
        startAnimationsIfNeeded()
    }

    private func rebuildBars(count: Int) {
        for bar in bars {
            bar.removeFromSuperlayer()
        }
        bars = (0..<max(0, count)).map { _ in
            let bar = CALayer()
            bar.actions = [
                "bounds": NSNull(),
                "position": NSNull(),
                "transform": NSNull(),
                "backgroundColor": NSNull(),
                "cornerRadius": NSNull(),
            ]
            layer?.addSublayer(bar)
            return bar
        }
    }

    private func layoutBars() {
        guard !bars.isEmpty, bounds.width > 1, bounds.height > 1 else { return }

        let gap: CGFloat = 2
        let barWidth = max(
            1.5,
            (bounds.width - CGFloat(bars.count - 1) * gap) / CGFloat(bars.count)
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            bar.frame = CGRect(
                x: CGFloat(index) * (barWidth + gap),
                y: 0,
                width: barWidth,
                height: bounds.height
            )
            bar.cornerRadius = barWidth / 2
        }
        CATransaction.commit()
    }

    private func updateAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bar in bars {
            bar.backgroundColor = barColor.withAlphaComponent(0.92).cgColor
        }
        CATransaction.commit()
    }

    private func startAnimationsIfNeeded() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let now = CACurrentMediaTime()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            guard bar.animation(forKey: "wave") == nil else { continue }
            let level = levels.isEmpty ? 0.6 : levels[index % levels.count]
            bar.transform = CATransform3DMakeScale(1, level, 1)

            let animation = CABasicAnimation(keyPath: "transform.scale.y")
            animation.fromValue = level * 0.30
            animation.toValue = level
            animation.duration = 0.55 + Double(index % 3) * 0.13
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animation.beginTime = now + Double(index) * 0.09
            animation.fillMode = .both
            bar.add(animation, forKey: "wave")
        }
        CATransaction.commit()
    }
}

/// Album artwork with a deterministic placeholder for services that omit artwork.
struct ArtworkView: View {
    let image: NSImage?
    let tint: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: [tint.opacity(0.55), Color.black.opacity(0.82)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.28, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.8))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
        )
        .overlay(
            LinearGradient(
                colors: [.clear, .black.opacity(0.22)],
                startPoint: .center,
                endPoint: .bottom
            )
            .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        )
        .shadow(color: tint.opacity(0.22), radius: 14, x: 0, y: 8)
        .accessibilityHidden(true)
    }
}

/// Formats a playback position as m:ss without allocating a formatter each frame.
enum TrackTimeFormatter {
    static func string(from seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
