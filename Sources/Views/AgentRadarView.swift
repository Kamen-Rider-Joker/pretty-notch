import AppKit
import SwiftUI

/// A tiny radar scope: faint concentric rings, a sweep of light, and a few
/// echoes that light up as the beam passes over them.
///
/// The scope is static; only the beam rotates, and the echoes are keyframed to
/// the same period, so everything stays in the render server.
struct AgentRadarView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentRadarNSView { AgentRadarNSView() }

    func updateNSView(_ nsView: AgentRadarNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentRadarNSView: NSView {
    private static let size = CGSize(width: 34, height: 14)
    private static let centre = CGPoint(x: 17, y: 7)
    /// A true circle, seen from directly above. The cue is wide and short, so
    /// the scope is small and centred; an ellipse would read as a tilted dish.
    private static let radius: CGFloat = 13.5
    private static let period: CFTimeInterval = 3.2
    private static let beam: Double = 0.62

    private struct Echo {
        let point: CGPoint
        let size: CGFloat
        let phase: Double
    }

    private let clip = CALayer()
    private let rings = CAShapeLayer()
    private let crosshair = CAShapeLayer()
    private let sweep = CALayer()
    private let wedge = CAShapeLayer()
    private let edge = CAShapeLayer()
    private let spark = CAShapeLayer()
    private let centreDot = CAShapeLayer()
    private let echoLayers: [CAShapeLayer] = (0..<4).map { _ in CAShapeLayer() }
    private var echoes: [Echo] = AgentRadarNSView.makeEchoes()
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        clip.masksToBounds = false
        layer?.addSublayer(clip)

        rings.fillColor = NSColor.clear.cgColor
        rings.lineWidth = 0.7
        clip.addSublayer(rings)

        crosshair.fillColor = NSColor.clear.cgColor
        crosshair.lineWidth = 0.6
        clip.addSublayer(crosshair)

        sweep.masksToBounds = false
        clip.addSublayer(sweep)

        wedge.fillColor = NSColor.white.cgColor
        wedge.strokeColor = nil
        sweep.addSublayer(wedge)

        edge.fillColor = NSColor.clear.cgColor
        edge.lineWidth = 0.9
        edge.lineCap = .round
        edge.shadowOffset = .zero
        edge.shadowOpacity = 0.9
        edge.shadowRadius = 2.0
        sweep.addSublayer(edge)

        spark.fillColor = NSColor.white.cgColor
        spark.shadowOffset = .zero
        spark.shadowOpacity = 1.0
        spark.shadowRadius = 2.0
        sweep.addSublayer(spark)

        centreDot.fillColor = NSColor.white.cgColor
        centreDot.shadowOffset = .zero
        centreDot.shadowOpacity = 0.9
        centreDot.shadowRadius = 1.4
        clip.addSublayer(centreDot)

        for echo in echoLayers {
            echo.fillColor = NSColor.white.cgColor
            echo.shadowOffset = .zero
            echo.shadowOpacity = 0.9
            echo.shadowRadius = 1.8
            echo.opacity = 0
            clip.addSublayer(echo)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentRadarNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            configuredColor = color
            let pale = color.blended(withFraction: 0.5, of: .white) ?? color
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            rings.strokeColor = color.withAlphaComponent(0.16).cgColor
            crosshair.strokeColor = color.withAlphaComponent(0.10).cgColor
            wedge.fillColor = color.withAlphaComponent(0.18).cgColor
            edge.strokeColor = pale.withAlphaComponent(0.85).cgColor
            edge.shadowColor = pale.cgColor
            spark.fillColor = pale.withAlphaComponent(0.95).cgColor
            spark.shadowColor = pale.cgColor
            centreDot.fillColor = pale.withAlphaComponent(0.9).cgColor
            centreDot.shadowColor = pale.cgColor
            for echo in echoLayers {
                echo.fillColor = pale.withAlphaComponent(0.9).cgColor
                echo.shadowColor = pale.cgColor
            }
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
        let origin = CGPoint(
            x: (bounds.width - Self.size.width) / 2,
            y: (bounds.height - Self.size.height) / 2
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.frame = CGRect(origin: origin, size: Self.size)
        rings.frame = clip.bounds
        rings.path = makeRings()
        crosshair.frame = clip.bounds
        crosshair.path = makeCrosshair()
        sweep.frame = clip.bounds
        sweep.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        sweep.position = CGPoint(x: 17, y: 7)
        sweep.bounds = clip.bounds
        wedge.frame = sweep.bounds
        wedge.path = makeWedge()
        edge.frame = sweep.bounds
        edge.path = makeEdge()
        spark.frame = CGRect(x: 0, y: 0, width: 1.8, height: 1.8)
        spark.path = CGPath(ellipseIn: spark.bounds, transform: nil)
        let sparkAngle = CGFloat(Self.beam / 2)
        spark.position = CGPoint(
            x: Self.centre.x + cos(sparkAngle) * Self.radius,
            y: Self.centre.y + sin(sparkAngle) * Self.radius
        )
        centreDot.frame = CGRect(x: 0, y: 0, width: 1.3, height: 1.3)
        centreDot.path = CGPath(ellipseIn: centreDot.bounds, transform: nil)
        centreDot.position = Self.centre
        for (index, echo) in echoes.enumerated() {
            let layer = echoLayers[index]
            layer.bounds = CGRect(x: 0, y: 0, width: echo.size, height: echo.size)
            layer.path = CGPath(ellipseIn: layer.bounds, transform: nil)
            layer.position = echo.point
        }
        CATransaction.commit()
        updateAnimation()
    }

    private func updateAnimation() {
        guard isAnimating else {
            sweep.removeAllAnimations()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            sweep.transform = CATransform3DIdentity
            CATransaction.commit()
            for echo in echoLayers {
                echo.removeAllAnimations()
                echo.opacity = 0.35
            }
            return
        }

        if sweep.animation(forKey: "sweep") == nil {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = 2 * Double.pi
            turn.duration = Self.period
            turn.repeatCount = .infinity
            turn.timingFunction = CAMediaTimingFunction(name: .linear)
            sweep.add(turn, forKey: "sweep")
        }

        for (index, echo) in echoes.enumerated() {
            let layer = echoLayers[index]
            guard layer.animation(forKey: "echo") == nil else { continue }
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            pulse.values = [0, 0, 1, 0.25, 0]
            pulse.keyTimes = [0, 0.02, 0.06, 0.16, 0.30]
            pulse.duration = Self.period
            pulse.repeatCount = .infinity
            pulse.timingFunctions = [
                CAMediaTimingFunction(name: .linear),
                CAMediaTimingFunction(name: .easeOut),
                CAMediaTimingFunction(name: .easeIn),
                CAMediaTimingFunction(name: .linear),
            ]
            pulse.timeOffset = -echo.phase * Self.period + 0.06 * Self.period
            layer.add(pulse, forKey: "echo")
        }
    }

    private func makeRings() -> CGPath {
        let path = CGMutablePath()
        for fraction in [0.36, 0.68, 1.0] {
            let radius = Self.radius * CGFloat(fraction)
            path.addEllipse(
                in: CGRect(
                    x: Self.centre.x - radius,
                    y: Self.centre.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
            )
        }
        return path
    }

    private func makeCrosshair() -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: Self.centre.x - Self.radius, y: Self.centre.y))
        path.addLine(to: CGPoint(x: Self.centre.x + Self.radius, y: Self.centre.y))
        path.move(to: CGPoint(x: Self.centre.x, y: Self.centre.y - Self.radius))
        path.addLine(to: CGPoint(x: Self.centre.x, y: Self.centre.y + Self.radius))
        return path
    }

    private func makeWedge() -> CGPath {
        let path = CGMutablePath()
        path.move(to: Self.centre)
        let steps = 14
        for step in 0...steps {
            let angle = -Self.beam / 2 + Self.beam * Double(step) / Double(steps)
            path.addLine(
                to: CGPoint(
                    x: Self.centre.x + CGFloat(cos(angle)) * Self.radius,
                    y: Self.centre.y + CGFloat(sin(angle)) * Self.radius
                )
            )
        }
        path.closeSubpath()
        return path
    }

    private func makeEdge() -> CGPath {
        let path = CGMutablePath()
        let angle = Self.beam / 2
        path.move(to: Self.centre)
        path.addLine(
            to: CGPoint(
                x: Self.centre.x + CGFloat(cos(angle)) * Self.radius,
                y: Self.centre.y + CGFloat(sin(angle)) * Self.radius
            )
        )
        return path
    }

    private static func makeEchoes() -> [Echo] {
        let spots: [(CGFloat, CGFloat, CGFloat)] = [
            (-6.5, 2.5, 1.5),
            (5.0, -4.0, 1.2),
            (7.5, 4.5, 1.8),
            (-2.0, -1.5, 1.1),
        ]
        return spots.map { spot in
            let point = CGPoint(x: centre.x + spot.0, y: centre.y + spot.1)
            let phase = atan2(Double(spot.1), Double(spot.0))
            let normalised = phase < 0 ? phase + 2 * Double.pi : phase
            return Echo(
                point: point,
                size: spot.2,
                phase: normalised / (2 * Double.pi)
            )
        }
    }
}
