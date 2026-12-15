import AppKit
import SwiftUI

/// The running cue the collapsed right wing shows while a local AI turn works.
///
/// Three faces, three shapes: a heartbeat drawn fresh for every strip, a tiny
/// radar scope, and a small pixel grid. Every loop is Core Animation, so a turn
/// lasting minutes costs no SwiftUI frames; only the heartbeat redraws, once
/// every eighteen seconds.
struct AgentCue: View {
    let style: AgentAnimationStyle
    let activity: AgentActivity
    let isAnimating: Bool

    var body: some View {
        switch style {
        case .beat:
            AgentBeatView(color: NSColor(activity.kind.brandColor), isAnimating: isAnimating)
                .frame(width: 34, height: 14)
        case .radar:
            AgentRadarView(color: NSColor(activity.kind.brandColor), isAnimating: isAnimating)
                .frame(width: 34, height: 14)
        case .matrix:
            AgentMatrixView(color: NSColor(activity.kind.brandColor), isAnimating: isAnimating)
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

// MARK: - Beat

/// A random heartbeat traced across the wing, the way a monitor draws a pulse:
/// the newest part enters on the right and drifts left as it ages.
///
/// The interval between beats, the height of every spike and the shape of the P
/// and T waves are drawn fresh. One strip lasts about eighteen seconds; when it
/// runs out the view draws the next one and starts again, so the trace never
/// settles into the same loop twice. The scroll itself is a single transform,
/// which keeps the animation in the render server.
struct AgentBeatView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentBeatNSView { AgentBeatNSView() }

    func updateNSView(_ nsView: AgentBeatNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentBeatNSView: NSView, CAAnimationDelegate {
    private static let size = CGSize(width: 34, height: 14)
    /// The trace walks one wing width every 1.25 seconds, the pace the fixed
    /// beat used to keep.
    private static let pointsPerSecond: CGFloat = 27
    private static let stripSeconds: CFTimeInterval = 18
    private static let baselineY: CGFloat = 4.2
    private static let stripWidth = CGFloat(stripSeconds) * pointsPerSecond + size.width
    private static let scrollKey = "scroll"

    private let clip = CALayer()
    private let content = CALayer()
    private let halo = CAShapeLayer()
    private let trace = CAShapeLayer()
    private let fade = CAGradientLayer()
    private var configuredColor: NSColor?
    private var isAnimating = false
    private var width: CGFloat = AgentBeatNSView.stripWidth
    private var hasPath = false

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
        fade.locations = [0.02, 0.62]
        clip.mask = fade

        // The wide, dim stroke is the glow the thin bright one sits in. Two
        // shapes instead of a shadow keeps the halo even around the sharp
        // spikes, where a shadow would bloom unevenly.
        halo.fillColor = NSColor.clear.cgColor
        halo.lineWidth = 3.6
        halo.lineJoin = .round
        halo.lineCap = .round

        trace.fillColor = NSColor.clear.cgColor
        trace.lineWidth = 1.4
        trace.lineJoin = .round
        trace.lineCap = .round

        content.addSublayer(halo)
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
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            halo.strokeColor = color.withAlphaComponent(0.22).cgColor
            trace.strokeColor = color.withAlphaComponent(0.96).cgColor
            trace.shadowColor = color.cgColor
            trace.shadowOpacity = 0.55
            trace.shadowRadius = 2.0
            trace.shadowOffset = .zero
            CATransaction.commit()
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
        if !hasPath {
            rebuildTrace()
        }
        layoutLayers()
    }

    private func layoutLayers() {
        let origin = CGPoint(
            x: (bounds.width - Self.size.width) / 2,
            y: (bounds.height - Self.size.height) / 2
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.frame = CGRect(origin: origin, size: Self.size)
        fade.frame = clip.bounds
        content.frame = CGRect(x: 0, y: 0, width: width, height: Self.size.height)
        halo.frame = content.bounds
        trace.frame = content.bounds
        CATransaction.commit()
    }

    private func rebuildTrace() {
        width = Self.stripWidth
        let path = Self.makeTrace(width: width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.path = path
        trace.path = path
        trace.shadowPath = path
        CATransaction.commit()
        hasPath = true
        layoutLayers()
    }

    private func updateAnimation() {
        guard isAnimating else {
            content.removeAnimation(forKey: Self.scrollKey)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.transform = CATransform3DIdentity
            CATransaction.commit()
            return
        }
        guard content.animation(forKey: Self.scrollKey) == nil else { return }
        if !hasPath { rebuildTrace() }
        startScroll()
    }

    private func startScroll() {
        guard width > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.transform = CATransform3DIdentity
        CATransaction.commit()

        let scroll = CABasicAnimation(keyPath: "transform.translation.x")
        let distance = max(0, width - Self.size.width)
        scroll.fromValue = 0
        scroll.toValue = -distance
        scroll.duration = CFTimeInterval(distance / Self.pointsPerSecond)
        scroll.timingFunction = CAMediaTimingFunction(name: .linear)
        scroll.fillMode = .forwards
        scroll.isRemovedOnCompletion = false
        scroll.delegate = self
        content.add(scroll, forKey: Self.scrollKey)
    }

    /// Draws the next strip the moment the previous one runs out. Both ends of
    /// every strip are quiet baseline, so the swap reads as the pause between
    /// beats rather than as a cut.
    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        guard flag, (anim as? CABasicAnimation)?.keyPath == "transform.translation.x"
        else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isAnimating else { return }
            self.content.removeAnimation(forKey: Self.scrollKey)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.content.transform = CATransform3DIdentity
            CATransaction.commit()
            self.rebuildTrace()
            self.startScroll()
        }
    }

    // MARK: - Trace

    private static func makeTrace(width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let scale = pointsPerSecond

        // A slow wander keeps every beat from sitting on the same straight
        // line; the two periods never line up, so the drift does not pulse.
        let wanderA = CGFloat(Double.random(in: 0.08...0.22))
        let wanderB = CGFloat(Double.random(in: 0.05...0.14))
        let periodA = CGFloat(Double.random(in: 38...82))
        let periodB = CGFloat(Double.random(in: 17...31))
        let phaseA = CGFloat(Double.random(in: 0...(2 * Double.pi)))
        let phaseB = CGFloat(Double.random(in: 0...(2 * Double.pi)))
        func baseline(_ x: CGFloat) -> CGFloat {
            let a = wanderA * sin(2 * CGFloat.pi * x / periodA + phaseA)
            let b = wanderB * sin(2 * CGFloat.pi * x / periodB + phaseB)
            return baselineY + a + b
        }

        var points: [CGPoint] = [CGPoint(x: 0, y: baseline(0))]
        let lead = CGFloat(Double.random(in: 0.42...0.72)) * scale
        appendBaseline(from: 0, to: lead, baseline: baseline, points: &points)

        let tail = CGFloat(Double.random(in: 1.3...1.6)) * scale
        var x = lead
        while x < width - tail {
            appendBeat(at: x, baseline: baseline, points: &points)
            x += CGFloat(nextInterval()) * scale
        }
        appendBaseline(from: x, to: width, baseline: baseline, points: &points)

        path.addLines(between: points)
        return path
    }

    private static func appendBaseline(
        from start: CGFloat,
        to end: CGFloat,
        baseline: (CGFloat) -> CGFloat,
        points: inout [CGPoint]
    ) {
        var x = start
        while x < end {
            x = min(end, x + 5)
            points.append(CGPoint(x: x, y: baseline(x)))
        }
    }

    private static func appendBeat(
        at rX: CGFloat,
        baseline: (CGFloat) -> CGFloat,
        points: inout [CGPoint]
    ) {
        let lastX = points.last?.x ?? 0
        let scale = pointsPerSecond

        // P wave: the small lift that starts every beat, sometimes too faint
        // to see. It is skipped when a quick beat leaves no room for it.
        if Double.random(in: 0...1) < 0.7 {
            let start = rX - CGFloat(Double.random(in: 0.17...0.22)) * scale
            let span = CGFloat(Double.random(in: 0.06...0.10)) * scale
            if start > lastX + 0.8 {
                points.append(CGPoint(x: start, y: baseline(start)))
                let middle = start + span * 0.46
                points.append(
                    CGPoint(
                        x: middle,
                        y: baseline(middle) + CGFloat(Double.random(in: 0.5...1.3))
                    )
                )
                points.append(CGPoint(x: start + span, y: baseline(start + span)))
            }
        }

        let qX = rX - CGFloat(Double.random(in: 0.7...1.4))
        let sX = rX + CGFloat(Double.random(in: 0.8...1.6))
        let backX = sX + CGFloat(Double.random(in: 1.0...1.8))
        let qDepth = CGFloat(Double.random(in: 0.7...2.0))
        let sDepth = CGFloat(Double.random(in: 0.9...2.8))
        let rHeight = CGFloat(Double.random(in: 4.8...7.9))

        // QRS: the spike itself, with a different height and width every beat.
        points.append(CGPoint(x: qX, y: baseline(qX) - qDepth))
        points.append(CGPoint(x: rX, y: baseline(rX) + rHeight))
        points.append(CGPoint(x: sX, y: baseline(sX) - sDepth))
        points.append(CGPoint(x: backX, y: baseline(backX)))

        // T wave: the recovery hump after the spike.
        if Double.random(in: 0...1) < 0.88 {
            let start = backX + CGFloat(Double.random(in: 0.10...0.17)) * scale
            let span = CGFloat(Double.random(in: 0.08...0.14)) * scale
            let height = CGFloat(Double.random(in: 0.9...2.2))
            points.append(CGPoint(x: start, y: baseline(start)))
            let middle = start + span * 0.5
            points.append(CGPoint(x: middle, y: baseline(middle) + height))
            points.append(CGPoint(x: start + span, y: baseline(start + span)))
        }
    }

    /// Most beats keep a human pace, with occasional slow beats and the odd
    /// early one; the spread is what makes the trace feel alive.
    private static func nextInterval() -> Double {
        let roll = Double.random(in: 0...1)
        if roll < 0.08 { return Double.random(in: 0.58...0.66) }
        if roll < 0.20 { return Double.random(in: 1.15...1.55) }
        if roll < 0.42 { return Double.random(in: 0.92...1.12) }
        return Double.random(in: 0.70...0.90)
    }
}
