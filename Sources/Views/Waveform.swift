import AppKit
import QuartzCore
import SwiftUI

/// The visual treatments available for the now-playing indicator.
enum WaveformStyle: String, CaseIterable, Identifiable {
    case bars
    case dots
    case pulse
    case neon

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bars: return "柱状"
        case .dots: return "点阵"
        case .pulse: return "脉冲"
        case .neon: return "霓虹"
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
        style == .neon ? max(7, barCount * 2 - 1) : max(1, barCount)
    }

    var body: some View {
        Group {
            if animated && isPlaying {
                AnimatedWaveform(
                    style: style,
                    color: color,
                    barCount: resolvedBarCount,
                    levels: playingHeights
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
        let levels = isPlaying ? playingHeights : pausedHeights

        switch style {
        case .bars:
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
        case .pulse:
            drawPulse(in: context, size: size)
        case .neon:
            drawBars(
                in: context,
                size: size,
                count: resolvedBarCount,
                levels: levels,
                gap: 1.4,
                opacity: 0.96
            )
        }
    }

    private func drawBars(
        in context: GraphicsContext,
        size: CGSize,
        count: Int,
        levels: [CGFloat],
        gap: CGFloat,
        opacity: Double
    ) {
        guard size.width > 1, size.height > 1, count > 0, !levels.isEmpty else { return }

        let barWidth = max(1.2, (size.width - CGFloat(count - 1) * gap) / CGFloat(count))
        let alpha = isPlaying ? opacity : 0.32

        for index in 0..<count {
            let level = min(max(levels[index % levels.count], 0), 1)
            let barHeight = max(2, level * size.height)
            let rect = CGRect(
                x: CGFloat(index) * (barWidth + gap),
                y: (size.height - barHeight) / 2,
                width: barWidth,
                height: barHeight
            )
            context.fill(
                Path(roundedRect: rect, cornerRadius: barWidth / 2),
                with: .color(color.opacity(alpha))
            )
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

    private func drawPulse(in context: GraphicsContext, size: CGSize) {
        let diameter = min(size.width, size.height) * 0.88
        guard diameter > 2 else { return }

        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let alpha = isPlaying ? 1.0 : 0.34
        let lineWidth = max(1, diameter * 0.05)

        for ring in 0..<3 {
            let ringDiameter = diameter * (0.42 + CGFloat(ring) * 0.25)
            let rect = CGRect(
                x: center.x - ringDiameter / 2,
                y: center.y - ringDiameter / 2,
                width: ringDiameter,
                height: ringDiameter
            )
            context.stroke(
                Path(ellipseIn: rect),
                with: .color(color.opacity((0.55 - Double(ring) * 0.12) * alpha)),
                lineWidth: lineWidth
            )
        }

        let dotSize = diameter * 0.24
        let dot = CGRect(
            x: center.x - dotSize / 2,
            y: center.y - dotSize / 2,
            width: dotSize,
            height: dotSize
        )
        context.fill(Path(ellipseIn: dot), with: .color(color.opacity(0.92 * alpha)))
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
    private var pulseRings: [CAShapeLayer] = []
    private var pulseDot: CALayer?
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
        case .bars, .neon:
            layoutBars()
        case .dots:
            layoutDots()
        case .pulse:
            layoutPulse()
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
        pulseRings.removeAll()
        pulseDot = nil

        switch style {
        case .bars, .dots, .neon:
            barLayers = (0..<max(0, barCount)).map { _ in
                let bar = CALayer()
                bar.actions = Self.disabledActions
                layer?.addSublayer(bar)
                return bar
            }
        case .pulse:
            for _ in 0..<3 {
                let ring = CAShapeLayer()
                ring.fillColor = NSColor.clear.cgColor
                ring.actions = Self.disabledActions
                layer?.addSublayer(ring)
                pulseRings.append(ring)
            }

            let dot = CALayer()
            dot.actions = Self.disabledActions
            layer?.addSublayer(dot)
            pulseDot = dot
        }

        configuredStyle = style
        configuredBarCount = barCount
    }

    private func layoutBars() {
        guard !barLayers.isEmpty else { return }

        let gap: CGFloat = style == .neon ? 1.4 : 2
        let minWidth: CGFloat = style == .neon ? 1.1 : 1.5
        let barWidth = max(
            minWidth,
            (bounds.width - CGFloat(barLayers.count - 1) * gap) / CGFloat(barLayers.count)
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in barLayers.enumerated() {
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

    private func layoutPulse() {
        guard !pulseRings.isEmpty else { return }

        let diameter = min(bounds.width, bounds.height) * 0.88
        let rect = CGRect(
            x: (bounds.width - diameter) / 2,
            y: (bounds.height - diameter) / 2,
            width: diameter,
            height: diameter
        )
        let contentsScale = window?.backingScaleFactor ?? 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for ring in pulseRings {
            ring.frame = bounds
            ring.path = CGPath(ellipseIn: rect, transform: nil)
            ring.lineWidth = max(1, diameter * 0.05)
            ring.contentsScale = contentsScale
        }

        if let pulseDot {
            let dotSize = max(2, diameter * 0.24)
            pulseDot.frame = CGRect(
                x: (bounds.width - dotSize) / 2,
                y: (bounds.height - dotSize) / 2,
                width: dotSize,
                height: dotSize
            )
            pulseDot.cornerRadius = dotSize / 2
        }
        CATransaction.commit()
    }

    private func updateAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        switch style {
        case .bars, .dots:
            for bar in barLayers {
                bar.backgroundColor = barColor.withAlphaComponent(0.92).cgColor
                bar.shadowOpacity = 0
            }
        case .neon:
            for bar in barLayers {
                bar.backgroundColor = barColor.withAlphaComponent(0.96).cgColor
                bar.shadowColor = barColor.cgColor
                bar.shadowOpacity = 0.82
                bar.shadowRadius = 2.5
                bar.shadowOffset = .zero
            }
        case .pulse:
            for ring in pulseRings {
                ring.strokeColor = barColor.withAlphaComponent(0.82).cgColor
                ring.fillColor = NSColor.clear.cgColor
                ring.shadowColor = barColor.cgColor
                ring.shadowOpacity = 0.55
                ring.shadowRadius = 2
            }
            pulseDot?.backgroundColor = barColor.withAlphaComponent(0.92).cgColor
        }

        CATransaction.commit()
    }

    private func startAnimationsIfNeeded() {
        let now = CACurrentMediaTime()

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        switch style {
        case .bars:
            for (index, bar) in barLayers.enumerated() {
                guard bar.animation(forKey: "wave") == nil else { continue }
                let level = level(at: index)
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
        case .neon:
            for (index, bar) in barLayers.enumerated() {
                guard bar.animation(forKey: "neon") == nil else { continue }
                let level = level(at: index)
                bar.transform = CATransform3DMakeScale(1, level, 1)

                let animation = CABasicAnimation(keyPath: "transform.scale.y")
                animation.fromValue = level * 0.12
                animation.toValue = level
                animation.duration = 0.42 + Double(index % 4) * 0.08
                animation.autoreverses = true
                animation.repeatCount = .infinity
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                animation.beginTime = now + Double(index) * 0.045
                animation.fillMode = .both
                bar.add(animation, forKey: "neon")
            }
        case .dots:
            let travel = max(1.5, bounds.height * 0.18)
            for (index, bar) in barLayers.enumerated() {
                guard bar.animation(forKey: "bounce") == nil else { continue }
                let direction: CGFloat = index.isMultiple(of: 2) ? 1 : -1
                bar.transform = CATransform3DMakeTranslation(0, travel * direction, 0)

                let animation = CABasicAnimation(keyPath: "transform.translation.y")
                animation.fromValue = travel * direction
                animation.toValue = -travel * direction
                animation.duration = 0.42 + Double(index % 3) * 0.09
                animation.autoreverses = true
                animation.repeatCount = .infinity
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                animation.beginTime = now + Double(index) * 0.06
                animation.fillMode = .both
                bar.add(animation, forKey: "bounce")
            }
        case .pulse:
            for (index, ring) in pulseRings.enumerated() {
                guard ring.animation(forKey: "ripple") == nil else { continue }
                ring.opacity = 0.5

                let scale = CABasicAnimation(keyPath: "transform.scale")
                scale.fromValue = 0.35
                scale.toValue = 1.0

                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.62
                fade.toValue = 0.08

                let group = CAAnimationGroup()
                group.animations = [scale, fade]
                group.duration = 1.8
                group.repeatCount = .infinity
                group.timingFunction = CAMediaTimingFunction(name: .easeOut)
                group.beginTime = now + Double(index) * 0.6
                group.fillMode = .both
                ring.add(group, forKey: "ripple")
            }

            if let pulseDot, pulseDot.animation(forKey: "centerPulse") == nil {
                let animation = CABasicAnimation(keyPath: "transform.scale")
                animation.fromValue = 0.85
                animation.toValue = 1.15
                animation.duration = 0.9
                animation.autoreverses = true
                animation.repeatCount = .infinity
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                animation.beginTime = now
                animation.fillMode = .both
                pulseDot.add(animation, forKey: "centerPulse")
            }
        }

        CATransaction.commit()
    }

    private func level(at index: Int) -> CGFloat {
        guard !levels.isEmpty else { return 0.6 }
        return min(max(levels[index % levels.count], 0), 1)
    }
}
