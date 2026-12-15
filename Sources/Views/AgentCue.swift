import AppKit
import SwiftUI

/// The running cue the collapsed right wing shows while a local AI turn works.
///
/// Two faces, two jobs: `timer` says how long the turn has been running, `dots`
/// is the shape people already read as an assistant writing. Every loop is Core
/// Animation, so a turn lasting minutes costs no SwiftUI frames; the timer is the
/// one exception and ticks once a second like the clock reading.
struct AgentCue: View {
    let style: AgentAnimationStyle
    let activity: AgentActivity
    let isAnimating: Bool

    var body: some View {
        switch style {
        case .timer:
            AgentElapsedView(activity: activity, isAnimating: isAnimating)
        case .dots:
            AgentDotsView(color: NSColor(activity.kind.brandColor), isAnimating: isAnimating)
                .frame(width: 29, height: 14)
        case .beat:
            AgentBeatView(color: NSColor(activity.kind.brandColor), isAnimating: isAnimating)
                .frame(width: 34, height: 14)
        }
    }
}

// MARK: - Badge

/// A tool's mark on its tinted disc. While a turn runs the disc breathes, so the
/// badge reads as alive before anything else on it moves.
struct AgentBadge: View {
    let kind: AgentKind
    let diameter: CGFloat
    let markSize: CGFloat
    let isAnimating: Bool

    var body: some View {
        ZStack {
            AgentDiscView(color: NSColor(kind.brandColor), isAnimating: isAnimating)

            AgentMark(kind: kind, size: markSize)
        }
        .frame(width: diameter, height: diameter)
    }
}

struct AgentDiscView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentDiscNSView { AgentDiscNSView() }

    func updateNSView(_ nsView: AgentDiscNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentDiscNSView: NSView {
    /// Resting tint, plus the extra the breathing layer adds at its peak.
    private static let restingAlpha: CGFloat = 0.16
    private static let pulseAlpha: CGFloat = 0.15
    private static let period: CFTimeInterval = 2.6
    private static let tintDuration: CFTimeInterval = 0.3

    private let base = CAShapeLayer()
    private let pulse = CAShapeLayer()
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        pulse.opacity = 0
        layer?.addSublayer(base)
        layer?.addSublayer(pulse)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentDiscNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            let isRecolour = configuredColor != nil
            configuredColor = color
            let resting = color.withAlphaComponent(Self.restingAlpha).cgColor
            let peak = color.withAlphaComponent(Self.pulseAlpha).cgColor
            if isRecolour {
                // Let the light behind the mark move to the next tool's colour
                // while the mark itself cuts over.
                animate(fill: resting, on: base)
                animate(fill: peak, on: pulse)
            } else {
                base.fillColor = resting
                pulse.fillColor = peak
            }
        }
        if isAnimating != self.isAnimating {
            self.isAnimating = isAnimating
            updateAnimation()
        }
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for disc in [base, pulse] {
            disc.frame = bounds
            disc.path = CGPath(ellipseIn: bounds, transform: nil)
        }
        CATransaction.commit()
    }

    private func updateAnimation() {
        guard isAnimating else {
            pulse.removeAllAnimations()
            pulse.opacity = 0
            return
        }
        guard pulse.animation(forKey: "breathe") == nil else { return }

        // Inhale faster than it exhales and hold at the top for a moment: a
        // symmetric sine reads like a fading lamp rather than a breath.
        let breathe = CAKeyframeAnimation(keyPath: "opacity")
        breathe.values = [0, 1, 1, 0]
        breathe.keyTimes = [0, 0.22, 0.38, 1]
        breathe.duration = Self.period
        breathe.repeatCount = .infinity
        breathe.timingFunctions = [
            CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .easeInEaseOut),
        ]
        pulse.opacity = 0
        pulse.add(breathe, forKey: "breathe")
    }

    private func animate(fill color: CGColor, on layer: CAShapeLayer) {
        let animation = CABasicAnimation(keyPath: "fillColor")
        animation.fromValue = layer.fillColor
        animation.toValue = color
        animation.duration = Self.tintDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.fillColor = color
        layer.add(animation, forKey: "fill")
    }
}

// MARK: - Timer

/// The turn's elapsed time, set in the same numeric voice as the readings it
/// replaced, with a dot that breathes only to say the clock is still running.
struct AgentElapsedView: View {
    let activity: AgentActivity
    let isAnimating: Bool

    private var kind: AgentKind { activity.kind }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 4.5) {
                AgentPulseDotView(color: NSColor(kind.brandColor), isAnimating: isAnimating)
                    .frame(width: 5, height: 5)

                Text(Self.elapsed(since: activity.startedAt, now: context.date))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(kind.brandColor.opacity(0.95))
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(height: 16)
        }
        .accessibilityHidden(true)
    }

    /// Minutes and seconds, switching to hours only once a turn earns them.
    static func elapsed(since start: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        let minutes = seconds / 60
        guard minutes >= 60 else { return String(format: "%d:%02d", minutes, seconds % 60) }
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }
}

/// A single dot whose opacity breathes: the only motion the timer needs.
struct AgentPulseDotView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentPulseDotNSView { AgentPulseDotNSView() }

    func updateNSView(_ nsView: AgentPulseDotNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentPulseDotNSView: NSView {
    // The same clock as the disc, so the two pulses read as one breath.
    private static let period: CFTimeInterval = 2.6

    private let dot = CAShapeLayer()
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(dot)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentPulseDotNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            configuredColor = color
            dot.fillColor = color.cgColor
        }
        if isAnimating != self.isAnimating {
            self.isAnimating = isAnimating
            updateAnimation()
        }
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.frame = bounds
        dot.path = CGPath(ellipseIn: bounds, transform: nil)
        CATransaction.commit()
    }

    private func updateAnimation() {
        guard isAnimating else {
            dot.removeAllAnimations()
            dot.opacity = 1
            return
        }
        guard dot.animation(forKey: "breathe") == nil else { return }

        // A beat, not a sine: brighten quickly, ease back slowly, so the dot
        // reads as a pulse keeping time rather than as a lamp being dimmed.
        let beat = CAKeyframeAnimation(keyPath: "opacity")
        beat.values = [0.38, 1.0, 0.86, 0.38]
        beat.keyTimes = [0, 0.22, 0.38, 1]
        beat.duration = Self.period
        beat.repeatCount = .infinity
        beat.timingFunctions = [
            CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .easeInEaseOut),
        ]

        let swell = CAKeyframeAnimation(keyPath: "transform.scale")
        swell.values = [0.94, 1.06, 1.02, 0.94]
        swell.keyTimes = [0, 0.22, 0.38, 1]
        swell.duration = Self.period
        swell.repeatCount = .infinity
        swell.timingFunctions = [
            CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .easeInEaseOut),
        ]

        dot.opacity = 1
        dot.add(beat, forKey: "breathe")
        dot.add(swell, forKey: "swell")
    }
}

// MARK: - Beat

/// A one-second heartbeat traced across the wing, the way a monitor draws a
/// pulse: the newest part enters on the right and drifts left as it ages.
///
/// The path is drawn once and translated by Core Animation, so the loop costs
/// nothing per frame. A beat a second is also the clock the badge is keeping, so
/// the motion says "still running" without stopping to be a spinner.
struct AgentBeatView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentBeatNSView { AgentBeatNSView() }

    func updateNSView(_ nsView: AgentBeatNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentBeatNSView: NSView {
    private static let size = CGSize(width: 34, height: 14)
    private static let beat: CFTimeInterval = 1.25
    private static let stroke: CGFloat = 1.5
    private static let baselineY: CGFloat = 4.2

    private let clip = CALayer()
    private let content = CALayer()
    private let wash = CAGradientLayer()
    private let washMask = CAShapeLayer()
    private let trace = CAShapeLayer()
    private let fade = CAGradientLayer()
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        clip.masksToBounds = true
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.colors = [
            NSColor.white.withAlphaComponent(0).cgColor,
            NSColor.white.withAlphaComponent(1.0).cgColor,
        ]
        fade.locations = [0.02, 0.78]
        clip.mask = fade

        // Brightest at the baseline and gone by the bottom edge, so the wash
        // hugs the trace instead of reading as a tinted box behind it.
        wash.startPoint = CGPoint(x: 0.5, y: 1)
        wash.endPoint = CGPoint(x: 0.5, y: 0)
        wash.locations = [0, 0.5, 1]
        washMask.fillColor = NSColor.black.cgColor
        washMask.strokeColor = NSColor.black.cgColor
        washMask.lineWidth = Self.stroke
        washMask.lineJoin = .round
        wash.mask = washMask

        trace.fillColor = NSColor.clear.cgColor
        trace.lineWidth = Self.stroke
        trace.lineJoin = .round
        trace.lineCap = .round

        content.addSublayer(wash)
        content.addSublayer(trace)
        clip.addSublayer(content)
        layer?.addSublayer(clip)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentBeatNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            configuredColor = color
            trace.strokeColor = color.withAlphaComponent(0.95).cgColor
            wash.colors = [
                color.withAlphaComponent(0.36).cgColor,
                color.withAlphaComponent(0.10).cgColor,
                color.withAlphaComponent(0).cgColor,
            ]
        }
        if isAnimating != self.isAnimating {
            self.isAnimating = isAnimating
            updateAnimation()
        }
    }

    override var intrinsicContentSize: NSSize { Self.size }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }

        let width = Self.size.width
        let height = Self.size.height
        let origin = CGPoint(
            x: (bounds.width - width) / 2,
            y: (bounds.height - height) / 2
        )
        let contentRect = CGRect(x: 0, y: 0, width: width * 3, height: height)
        let path = beatPath(width: width, height: height)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.frame = CGRect(origin: origin, size: Self.size)
        fade.frame = clip.bounds
        content.frame = contentRect
        wash.frame = contentRect
        washMask.frame = contentRect
        washMask.path = washPath(width: width, height: height)
        trace.frame = contentRect
        trace.path = path
        CATransaction.commit()

        updateAnimation()
    }

    private func beatPath(width: CGFloat, height: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let base = Self.baselineY
        for segment in 0..<3 {
            let x = CGFloat(segment) * width
            path.move(to: CGPoint(x: x, y: base))
            path.addLine(to: CGPoint(x: x + 14.0, y: base))
            // P wave: the small lift before the spike.
            path.addLine(to: CGPoint(x: x + 15.2, y: base + 1.3))
            path.addLine(to: CGPoint(x: x + 16.4, y: base))
            // QRS: the spike itself.
            path.addLine(to: CGPoint(x: x + 19.2, y: base))
            path.addLine(to: CGPoint(x: x + 20.3, y: base - 1.8))
            path.addLine(to: CGPoint(x: x + 21.9, y: base + 8.2))
            path.addLine(to: CGPoint(x: x + 23.5, y: base - 2.4))
            path.addLine(to: CGPoint(x: x + 24.7, y: base))
            // T wave: the recovery hump.
            path.addLine(to: CGPoint(x: x + 26.2, y: base))
            path.addLine(to: CGPoint(x: x + 27.8, y: base + 2.2))
            path.addLine(to: CGPoint(x: x + 29.4, y: base))
            path.addLine(to: CGPoint(x: x + width, y: base))
        }
        return path
    }

    /// The same profile closed along the baseline, so the area under the pulse
    /// can be filled with a fading wash instead of a bare hairline.
    private func washPath(width: CGFloat, height: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let base = Self.baselineY
        var first = true
        for segment in 0..<3 {
            let x = CGFloat(segment) * width
            let points: [(CGFloat, CGFloat)] = [
                (0, base), (14.0, base), (15.2, base + 1.3), (16.4, base),
                (19.2, base), (20.3, base - 1.8), (21.9, base + 8.2),
                (23.5, base - 2.4), (24.7, base), (26.2, base),
                (27.8, base + 2.2), (29.4, base), (width, base),
            ]
            for (dx, y) in points {
                let p = CGPoint(x: x + dx, y: y)
                if first {
                    path.move(to: p)
                    first = false
                } else {
                    path.addLine(to: p)
                }
            }
            path.addLine(to: CGPoint(x: x + width, y: 0))
            path.addLine(to: CGPoint(x: x, y: 0))
            path.closeSubpath()
            first = true
        }
        return path
    }

    private func updateAnimation() {
        guard isAnimating else {
            content.removeAllAnimations()
            return
        }
        guard content.animation(forKey: "scroll") == nil else { return }

        let scroll = CAKeyframeAnimation(keyPath: "transform.translation.x")
        scroll.values = [0, -Self.size.width]
        scroll.keyTimes = [0, 1]
        scroll.duration = Self.beat
        scroll.repeatCount = .infinity
        scroll.timingFunction = CAMediaTimingFunction(name: .linear)
        content.add(scroll, forKey: "scroll")
    }
}

// MARK: - Dots

/// Three dots breathing in sequence: the shape people already read as an
/// assistant writing. Opacity and scale share one rhythm, and `CAShapeLayer`
/// owns the loop, so a turn lasting minutes costs no SwiftUI frames.
struct AgentDotsView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentDotsNSView { AgentDotsNSView() }

    func updateNSView(_ nsView: AgentDotsNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentDotsNSView: NSView {
    private static let diameter: CGFloat = 5.8
    private static let gap: CGFloat = 6.2
    private static let period: CFTimeInterval = 1.1
    private static let stagger: CFTimeInterval = 0.22
    /// Dim is still clearly visible: the cue must never look like it switched
    /// itself off between two beats.
    private static let restingOpacity: Float = 0.42

    private let dots = (0..<3).map { _ in CAShapeLayer() }
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        for dot in dots {
            dot.opacity = Self.restingOpacity
            layer?.addSublayer(dot)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentDotsNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            configuredColor = color
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            for dot in dots {
                dot.fillColor = color.cgColor
            }
            CATransaction.commit()
        }
        // Always reconcile: the first configure can land with motion already off
        // (the reduce-motion setting), where no state change would fire.
        self.isAnimating = isAnimating
        updateAnimation()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.diameter * 3 + Self.gap * 2, height: 14)
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        let width = Self.diameter * 3 + Self.gap * 2
        let originX = (bounds.width - width) / 2
        let originY = (bounds.height - Self.diameter) / 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, dot) in dots.enumerated() {
            dot.frame = CGRect(
                x: originX + CGFloat(index) * (Self.diameter + Self.gap),
                y: originY,
                width: Self.diameter,
                height: Self.diameter
            )
            dot.path = CGPath(
                ellipseIn: CGRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter),
                transform: nil
            )
        }
        CATransaction.commit()
    }

    private func updateAnimation() {
        guard isAnimating else {
            for dot in dots {
                dot.removeAllAnimations()
                dot.opacity = 1
            }
            return
        }

        let now = CACurrentMediaTime()
        let timing = CAMediaTimingFunction(name: .easeInEaseOut)

        for (index, dot) in dots.enumerated() {
            guard dot.animation(forKey: "breathe") == nil else { continue }

            // Pop in fast, hold for a beat, then fall away slowly. The hold is
            // what makes three dots read as someone typing instead of as a row
            // of lights being dimmed.
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [Self.restingOpacity, 1.0, 1.0, Self.restingOpacity]
            fade.keyTimes = [0, 0.16, 0.26, 0.62]
            fade.duration = Self.period
            fade.repeatCount = .infinity
            fade.timingFunctions = [timing, timing, timing]
            fade.beginTime = now + Double(index) * Self.stagger

            let swell = CAKeyframeAnimation(keyPath: "transform.scale")
            swell.values = [0.9, 1.12, 1.12, 0.9]
            swell.keyTimes = [0, 0.16, 0.26, 0.62]
            swell.duration = Self.period
            swell.repeatCount = .infinity
            swell.timingFunctions = [timing, timing, timing]
            swell.beginTime = now + Double(index) * Self.stagger

            dot.opacity = 1
            dot.add(fade, forKey: "breathe")
            dot.add(swell, forKey: "swell")
        }
    }
}
