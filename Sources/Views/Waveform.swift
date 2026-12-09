import AppKit
import QuartzCore
import SwiftUI

/// The visual treatments available for the now-playing indicator.
enum WaveformStyle: String, CaseIterable, Identifiable {
    case bars
    case dots
    case neon
    case symmetry
    case threads
    case level

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bars: return "柱状"
        case .dots: return "点阵"
        case .neon: return "霓虹"
        case .symmetry: return "对称"
        case .threads: return "细线"
        case .level: return "电平"
        }
    }
}

/// Expressive waveform bars.
///
/// Playing bars are animated by Core Animation layers rather than a SwiftUI
/// display-list timer. The render server interpolates a handful of tiny scale
/// and offset transforms, so the collapsed neck and the expanded card both stay
/// alive while the app itself remains idle. Paused and reduced-motion states
/// render a single static canvas frame.
struct WaveformView: View {
    let isPlaying: Bool
    let color: Color
    var style: WaveformStyle = .bars
    var barCount = 5
    var animated = true

    private let pausedHeights: [CGFloat] = [0.35, 0.62, 0.42, 0.72, 0.30, 0.55, 0.40]
    private let playingHeights: [CGFloat] = [0.44, 0.78, 0.56, 0.92, 0.38, 0.68, 0.50]

    private var resolvedBarCount: Int {
        switch style {
        case .neon: return max(7, barCount * 2 - 1)
        case .symmetry: return max(7, barCount + 2)
        case .threads: return max(9, barCount * 2 + 1)
        case .level: return max(7, barCount + 2)
        default: return max(1, barCount)
        }
    }

    /// Symmetric styles ignore the stored palette and derive a centre-weighted
    /// shape instead, so the middle of the strip reads as the loudest sample.
    private var resolvedLevels: [CGFloat] {
        let base = isPlaying ? playingHeights : pausedHeights
        guard style == .symmetry else { return base }

        let count = resolvedBarCount
        let half = max(1, CGFloat(count - 1) / 2)
        return (0..<count).map { index in
            let distance = abs(CGFloat(index) - CGFloat(count - 1) / 2) / half
            return 1 - 0.62 * min(1, distance)
        }
    }

    var body: some View {
        Group {
            if animated && isPlaying {
                AnimatedWaveform(
                    style: style,
                    color: color,
                    barCount: resolvedBarCount,
                    levels: resolvedLevels
                )
            } else {
                Canvas { context, size in
                    render(in: context, size: size)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(isPlaying ? "音乐播放中" : "音乐已暂停")
    }

    private func render(in context: GraphicsContext, size: CGSize) {
        let levels = resolvedLevels

        switch style {
        case .bars, .symmetry:
            drawBars(
                in: context,
                size: size,
                count: resolvedBarCount,
                levels: levels,
                gap: 2,
                opacity: 0.92
            )
        case .dots:
            drawDots(in: context, size: size, count: resolvedBarCount, levels: levels)
        case .level:
            drawBars(
                in: context,
                size: size,
                count: resolvedBarCount,
                levels: levels,
                gap: 2,
                opacity: 0.92,
                bottomAligned: true
            )
        case .neon:
            drawBars(
                in: context,
                size: size,
                count: resolvedBarCount,
                levels: levels,
                gap: 1.4,
                opacity: 0.96
            )
        case .threads:
            drawBars(
                in: context,
                size: size,
                count: resolvedBarCount,
                levels: levels,
                gap: 1.6,
                opacity: 0.88
            )
        }
    }

    private func drawBars(
        in context: GraphicsContext,
        size: CGSize,
        count: Int,
        levels: [CGFloat],
        gap: CGFloat,
        opacity: Double,
        bottomAligned: Bool = false
    ) {
        guard size.width > 1, size.height > 1, count > 0, !levels.isEmpty else { return }

        let barWidth = max(1.2, (size.width - CGFloat(count - 1) * gap) / CGFloat(count))
        let alpha = isPlaying ? opacity : 0.32

        for index in 0..<count {
            let level = min(max(levels[index % levels.count], 0), 1)
            let barHeight = max(2, level * size.height)
            let rect = CGRect(
                x: CGFloat(index) * (barWidth + gap),
                y: bottomAligned ? size.height - barHeight : (size.height - barHeight) / 2,
                width: barWidth,
                height: barHeight
            )
            let radius = min(barWidth / 2, barHeight / 2)

            if bottomAligned {
                // Only the top corners round: the bars must sit flush on the
                // baseline, like a level meter rather than floating pills.
                let corners = RectangleCornerRadii(
                    topLeading: radius,
                    bottomLeading: 0,
                    bottomTrailing: 0,
                    topTrailing: radius
                )
                context.fill(
                    Path(roundedRect: rect, cornerRadii: corners),
                    with: .color(color.opacity(alpha))
                )
            } else {
                context.fill(
                    Path(roundedRect: rect, cornerRadius: radius),
                    with: .color(color.opacity(alpha))
                )
            }
        }
    }

    private func drawDots(
        in context: GraphicsContext,
        size: CGSize,
        count: Int,
        levels: [CGFloat]
    ) {
        guard size.width > 1, size.height > 1, count > 0, !levels.isEmpty else { return }

        let gap: CGFloat = 2
        let dotSize = max(
            2,
            min(
                size.height * 0.36,
                (size.width - CGFloat(count - 1) * gap) / CGFloat(count)
            )
        )
        let totalWidth = CGFloat(count) * dotSize + CGFloat(count - 1) * gap
        let travel = max(0, size.height - dotSize)
        let alpha = isPlaying ? 0.92 : 0.32
        var x = (size.width - totalWidth) / 2

        for index in 0..<count {
            let level = min(max(levels[index % levels.count], 0), 1)
            let centerY = size.height / 2 + (0.5 - level) * travel
            let rect = CGRect(
                x: x,
                y: centerY - dotSize / 2,
                width: dotSize,
                height: dotSize
            )
            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(alpha)))
            x += dotSize + gap
        }
    }

}

private struct AnimatedWaveform: NSViewRepresentable {
    let style: WaveformStyle
    let color: Color
    let barCount: Int
    let levels: [CGFloat]

    func makeNSView(context: Context) -> WaveformLayerView {
        WaveformLayerView()
    }

    func updateNSView(_ nsView: WaveformLayerView, context: Context) {
        nsView.configure(
            style: style,
            barCount: barCount,
            color: NSColor(color),
            levels: levels
        )
    }
}

/// A view whose layers are animated by Core Animation in the render server.
final class WaveformLayerView: NSView {
    private var style: WaveformStyle = .bars
    private var barCount = 0
    private var levels: [CGFloat] = []
    private var barColor = NSColor.white
    private var barLayers: [CALayer] = []
    private var configuredStyle: WaveformStyle?
    private var configuredBarCount = -1

    private static let disabledActions: [String: CAAction] = [
        "bounds": NSNull(),
        "position": NSNull(),
        "transform": NSNull(),
        "backgroundColor": NSNull(),
        "cornerRadius": NSNull(),
        "opacity": NSNull(),
        "path": NSNull(),
        "lineWidth": NSNull(),
        "strokeColor": NSNull(),
        "fillColor": NSNull(),
        "shadowColor": NSNull(),
        "shadowOpacity": NSNull(),
        "shadowRadius": NSNull(),
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("WaveformLayerView is created in code only")
    }

    func configure(style: WaveformStyle, barCount: Int, color: NSColor, levels: [CGFloat]) {
        let needsRebuild = configuredStyle != style || configuredBarCount != barCount
        self.style = style
        self.barCount = barCount
        self.barColor = color
        self.levels = levels

        if needsRebuild {
            rebuildLayers()
        }
        updateAppearance()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }

        switch style {
        case .bars, .neon, .symmetry, .threads, .level:
            layoutBars()
        case .dots:
            layoutDots()
        }
        startAnimationsIfNeeded()
    }

    private func rebuildLayers() {
        if let sublayers = layer?.sublayers {
            for sublayer in sublayers {
                sublayer.removeFromSuperlayer()
            }
        }
        barLayers.removeAll()

        barLayers = (0..<max(0, barCount)).map { _ in
            let bar = CALayer()
            bar.actions = Self.disabledActions
            layer?.addSublayer(bar)
            return bar
        }

        configuredStyle = style
        configuredBarCount = barCount
    }

    private var barGap: CGFloat {
        switch style {
        case .neon: return 1.4
        case .threads: return 1.6
        default: return 2
        }
    }

    private var barMinWidth: CGFloat {
        switch style {
        case .neon: return 1.1
        case .threads: return 1.2
        default: return 1.5
        }
    }

    private func layoutBars() {
        guard !barLayers.isEmpty else { return }

        let gap = barGap
        let minWidth = barMinWidth
        let barWidth = max(
            minWidth,
            (bounds.width - CGFloat(barLayers.count - 1) * gap) / CGFloat(barLayers.count)
        )
        let bottomAligned = style == .level

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in barLayers.enumerated() {
            let x = CGFloat(index) * (barWidth + gap)
            bar.bounds = CGRect(x: 0, y: 0, width: barWidth, height: bounds.height)
            bar.cornerRadius = barWidth / 2
            // The level style grows upward from the baseline, so its anchor sits
            // on the bottom edge and only the top corners stay rounded.
            // AppKit hands the layer tree a flipped geometry, so the layer's own
            // minY edge is the one that sits on screen's bottom: anchor there and
            // the bar grows upward from the baseline.
            bar.anchorPoint = CGPoint(x: 0.5, y: bottomAligned ? 0 : 0.5)
            bar.position = CGPoint(
                x: x + barWidth / 2,
                y: bottomAligned ? 0 : bounds.height / 2
            )
            bar.maskedCorners =
                bottomAligned
                ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                : [
                    .layerMinXMinYCorner, .layerMaxXMinYCorner,
                    .layerMinXMaxYCorner, .layerMaxXMaxYCorner,
                ]
        }
        CATransaction.commit()
    }

    private func layoutDots() {
        guard !barLayers.isEmpty else { return }

        let gap: CGFloat = 2
        let dotSize = max(
            2,
            min(
                bounds.height * 0.36,
                (bounds.width - CGFloat(barLayers.count - 1) * gap) / CGFloat(barLayers.count)
            )
        )
        let totalWidth = CGFloat(barLayers.count) * dotSize + CGFloat(barLayers.count - 1) * gap
        var x = (bounds.width - totalWidth) / 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bar in barLayers {
            bar.frame = CGRect(
                x: x,
                y: (bounds.height - dotSize) / 2,
                width: dotSize,
                height: dotSize
            )
            bar.cornerRadius = dotSize / 2
            x += dotSize + gap
        }
        CATransaction.commit()
    }

    private func updateAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        switch style {
        case .neon:
            for bar in barLayers {
                bar.backgroundColor = barColor.withAlphaComponent(0.96).cgColor
                bar.shadowColor = barColor.cgColor
                bar.shadowOpacity = 0.82
                bar.shadowRadius = 2.5
                bar.shadowOffset = .zero
            }
        default:
            for bar in barLayers {
                bar.backgroundColor = barColor.withAlphaComponent(0.92).cgColor
                bar.shadowOpacity = 0
            }
        }

        CATransaction.commit()
    }

    private func startAnimationsIfNeeded() {
        let now = CACurrentMediaTime()

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        switch style {
        case .bars, .symmetry, .threads:
            for (index, bar) in barLayers.enumerated() {
                guard bar.animation(forKey: "wave") == nil else { continue }
                let level = level(at: index)
                bar.transform = CATransform3DMakeScale(1, level, 1)

                let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
                animation.values = levelWalk(from: level, floor: 0.24, steps: 12)
                animation.keyTimes = evenKeyTimes(count: 14)
                animation.calculationMode = .linear
                animation.duration = 1.15 + Double(index % 4) * 0.16
                animation.repeatCount = .infinity
                animation.beginTime = now + Double(index) * 0.07
                animation.fillMode = .both
                bar.add(animation, forKey: "wave")
            }
        case .neon:
            for (index, bar) in barLayers.enumerated() {
                guard bar.animation(forKey: "neon") == nil else { continue }
                let level = level(at: index)
                bar.transform = CATransform3DMakeScale(1, level, 1)

                let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
                animation.values = levelWalk(from: level, floor: 0.18, steps: 12)
                animation.keyTimes = evenKeyTimes(count: 14)
                animation.calculationMode = .linear
                animation.duration = 0.88 + Double(index % 4) * 0.11
                animation.repeatCount = .infinity
                animation.beginTime = now + Double(index) * 0.035
                animation.fillMode = .both
                bar.add(animation, forKey: "neon")
            }
        case .dots:
            let travel = max(1.5, bounds.height * 0.18)
            for (index, bar) in barLayers.enumerated() {
                guard bar.animation(forKey: "bounce") == nil else { continue }
                let direction: CGFloat = index.isMultiple(of: 2) ? 1 : -1
                bar.transform = CATransform3DMakeTranslation(0, travel * direction, 0)

                let animation = CAKeyframeAnimation(keyPath: "transform.translation.y")
                animation.values = bounceWalk(travel: travel)
                animation.keyTimes = evenKeyTimes(count: 14)
                animation.calculationMode = .linear
                animation.duration = 0.82 + Double(index % 3) * 0.13
                animation.repeatCount = .infinity
                animation.beginTime = now + Double(index) * 0.05
                animation.fillMode = .both
                bar.add(animation, forKey: "bounce")
            }
        case .level:
            for (index, bar) in barLayers.enumerated() {
                guard bar.animation(forKey: "level") == nil else { continue }
                let level = level(at: index)
                bar.transform = CATransform3DMakeScale(1, level, 1)

                // A deeper floor than the centred styles: these bars have to fall
                // back towards the baseline, not shrink into a floating dot.
                let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
                animation.values = levelWalk(from: level, floor: 0.06, steps: 14)
                animation.keyTimes = evenKeyTimes(count: 16)
                animation.calculationMode = .linear
                animation.duration = 1.05 + Double(index % 5) * 0.13
                animation.repeatCount = .infinity
                animation.beginTime = now + Double(index) * 0.06
                animation.fillMode = .both
                bar.add(animation, forKey: "level")
            }
        }

        CATransaction.commit()
    }

    private func level(at index: Int) -> CGFloat {
        guard !levels.isEmpty else { return 0.6 }
        return min(max(levels[index % levels.count], 0), 1)
    }

    /// A short random walk of bar heights. Two fixed endpoints looping forever
    /// is exactly what makes a fake equaliser read as a metronome, so each bar
    /// wanders its own path and no two share a period.
    private func levelWalk(from start: CGFloat, floor: CGFloat, steps: Int) -> [CGFloat] {
        var values: [CGFloat] = [start]
        var current = start
        for _ in 0..<steps {
            current = min(1, max(floor, current + CGFloat.random(in: -0.34...0.30)))
            values.append(current)
        }
        values.append(start)
        return values
    }

    private func bounceWalk(travel: CGFloat) -> [CGFloat] {
        var values: [CGFloat] = [0]
        var current: CGFloat = 0
        for _ in 0..<12 {
            current = min(travel, max(-travel, current + CGFloat.random(in: -travel...travel) * 0.6))
            values.append(current)
        }
        values.append(0)
        return values
    }

    private func evenKeyTimes(count: Int) -> [NSNumber] {
        guard count > 1 else { return [0] }
        return (0..<count).map { NSNumber(value: Double($0) / Double(count - 1)) }
    }
}
