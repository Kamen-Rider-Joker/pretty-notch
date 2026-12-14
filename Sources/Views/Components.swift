import AppKit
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

/// Album artwork with a deterministic placeholder for services that omit artwork.
struct ArtworkView: View {
    let image: NSImage?
    let tint: Color
    let size: CGFloat
    var circular = false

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
        .clipShape(clipShape)
        .overlay(clipShape.stroke(Color.white.opacity(0.14), lineWidth: 0.8))
        .overlay(
            LinearGradient(
                colors: [.clear, .black.opacity(0.22)],
                startPoint: .center,
                endPoint: .bottom
            )
            .clipShape(clipShape)
        )
        .accessibilityHidden(true)
    }

    private var clipShape: AnyShape {
        circular
            ? AnyShape(Circle())
            : AnyShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
    }
}

/// A circular album tile that turns like a record while the track plays.
///
/// The rotation is a Core Animation on the layer, so a spinning cover costs the
/// app nothing per frame. Pausing freezes the layer at its current angle instead
/// of snapping back to the start of the turn.
struct SpinningArtworkView: NSViewRepresentable {
    let image: NSImage
    let size: CGFloat
    let isPlaying: Bool

    func makeNSView(context: Context) -> SpinningArtworkNSView {
        SpinningArtworkNSView()
    }

    func updateNSView(_ nsView: SpinningArtworkNSView, context: Context) {
        nsView.configure(image: image, size: size, isPlaying: isPlaying)
    }
}

final class SpinningArtworkNSView: NSView {
    /// One full turn per 16 s: fast enough to read as motion, slow enough to stay
    /// calm in the corner of the eye.
    private static let turnDuration: CFTimeInterval = 16

    private let disk = CALayer()
    private let rim = CAShapeLayer()
    private var configuredImage: NSImage?
    private var configuredSize: CGFloat = 0
    private var isSpinning = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        disk.masksToBounds = true
        disk.contentsGravity = .resizeAspectFill
        layer?.addSublayer(disk)

        rim.fillColor = NSColor.clear.cgColor
        rim.strokeColor = NSColor.white.withAlphaComponent(0.16).cgColor
        rim.lineWidth = 0.8
        layer?.addSublayer(rim)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SpinningArtworkNSView is created in code only")
    }

    func configure(image: NSImage, size: CGFloat, isPlaying: Bool) {
        if configuredImage !== image {
            configuredImage = image
            disk.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        if configuredSize != size {
            configuredSize = size
            needsLayout = true
        }
        if isPlaying != isSpinning {
            isSpinning = isPlaying
            updateSpin()
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: configuredSize, height: configuredSize)
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disk.frame = bounds
        disk.cornerRadius = bounds.width / 2
        rim.frame = bounds
        rim.path = CGPath(ellipseIn: bounds.insetBy(dx: 0.4, dy: 0.4), transform: nil)
        CATransaction.commit()
    }

    private func updateSpin() {
        if isSpinning {
            if disk.animation(forKey: "spin") == nil {
                // A negative turn reads clockwise on screen: the layer geometry
                // is y-up, so positive z rotation would spin the record backwards.
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = -2 * Double.pi
                spin.duration = Self.turnDuration
                spin.repeatCount = .infinity
                spin.isRemovedOnCompletion = false
                disk.add(spin, forKey: "spin")
            }
            resume(disk)
        } else {
            pause(disk)
        }
    }

    private func pause(_ layer: CALayer) {
        let pausedTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.speed = 0
        layer.timeOffset = pausedTime
    }

    private func resume(_ layer: CALayer) {
        let pausedTime = layer.timeOffset
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
        layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
    }
}

/// A local AI tool's mark: bundled brand artwork when there is some, an SF
/// Symbol otherwise, tinted with the tool's own colour.
///
/// The artwork is a white-on-transparent template, so it takes the brand colour
/// the same way the metric dots take theirs.
struct AgentMark: View {
    let kind: AgentKind
    let size: CGFloat
    /// Overrides the brand tint where the surface needs a different one.
    var color: Color? = nil

    var body: some View {
        Group {
            if let imageName = kind.imageName {
                Image(imageName)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: kind.symbolName)
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .foregroundStyle(color ?? kind.brandColor)
    }
}

/// The "still writing" cue for a running AI turn: three dots breathing in
/// sequence, the shape people already read as an assistant typing.
///
/// Core Animation owns the loop, so a turn lasting minutes costs no SwiftUI
/// frames — the same rule the waveform and the spinning cover follow.
struct AgentThinkingDotsView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentThinkingDotsNSView { AgentThinkingDotsNSView() }

    func updateNSView(_ nsView: AgentThinkingDotsNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentThinkingDotsNSView: NSView {
    private static let diameter: CGFloat = 6
    private static let gap: CGFloat = 6
    private static let period: CFTimeInterval = 1.0
    private static let stagger: CFTimeInterval = 0.18

    private let dots = (0..<3).map { _ in CAShapeLayer() }
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        for dot in dots {
            dot.opacity = 0.4
            layer?.addSublayer(dot)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentThinkingDotsNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            configuredColor = color
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            for dot in dots {
                dot.fillColor = color.cgColor
                // A soft bloom keeps three small dots from reading as dust on
                // a black strip; the layer still costs one tiny shadow each.
                dot.shadowColor = color.cgColor
                dot.shadowOpacity = 0.35
                dot.shadowRadius = 2
                dot.shadowOffset = .zero
            }
            CATransaction.commit()
        }
        if isAnimating != self.isAnimating {
            self.isAnimating = isAnimating
            updateAnimation()
        }
    }

    override var intrinsicContentSize: NSSize {
        let width = Self.diameter * 3 + Self.gap * 2
        return NSSize(width: width, height: 14)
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
            let x = originX + CGFloat(index) * (Self.diameter + Self.gap)
            dot.frame = CGRect(x: x, y: originY, width: Self.diameter, height: Self.diameter)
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
                dot.opacity = 0.4
            }
            return
        }

        let now = CACurrentMediaTime()
        for (index, dot) in dots.enumerated() {
            guard dot.animation(forKey: "breathe") == nil else { continue }

            // A small vertical bob plus a fade reads as typing; scaling the dot
            // itself just made it blurry at 6 pt.
            let bob = CAKeyframeAnimation(keyPath: "transform.translation.y")
            bob.values = [0, -1.4, 0]
            bob.keyTimes = [0, 0.5, 1]
            bob.duration = Self.period
            bob.repeatCount = .infinity
            bob.beginTime = now + Double(index) * Self.stagger

            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.35, 1.0, 0.35]
            fade.keyTimes = [0, 0.5, 1]
            fade.duration = Self.period
            fade.repeatCount = .infinity
            fade.beginTime = now + Double(index) * Self.stagger

            dot.opacity = 1
            dot.add(bob, forKey: "bob")
            dot.add(fade, forKey: "fade")
        }
    }
}

/// A gradient comet sweeping around a faint ring.
///
/// The tail is a conic gradient masked to a circle, rotated by Core Animation;
/// it reads as work in progress without looking like a stock spinner.
struct AgentCometView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentCometNSView { AgentCometNSView() }

    func updateNSView(_ nsView: AgentCometNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentCometNSView: NSView {
    private let track = CAShapeLayer()
    private let gradient = CAGradientLayer()
    private let ring = CAShapeLayer()
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        track.fillColor = NSColor.clear.cgColor
        track.strokeColor = NSColor.white.withAlphaComponent(0.08).cgColor
        track.lineWidth = 2
        track.lineCap = .round

        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        gradient.mask = ring

        ring.fillColor = NSColor.clear.cgColor
        ring.strokeColor = NSColor.black.cgColor
        ring.lineWidth = 2
        ring.lineCap = .round

        layer?.addSublayer(track)
        layer?.addSublayer(gradient)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentCometNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            configuredColor = color
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            gradient.colors = [
                color.withAlphaComponent(0).cgColor,
                color.cgColor,
            ]
            gradient.locations = [0, 1]
            track.strokeColor = color.withAlphaComponent(0.10).cgColor
            CATransaction.commit()
        }
        if isAnimating != self.isAnimating {
            self.isAnimating = isAnimating
            updateRotation()
        }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 22, height: 22) }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        let rect = bounds.insetBy(dx: 1.4, dy: 1.4)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = bounds
        track.path = CGPath(ellipseIn: rect, transform: nil)
        gradient.frame = bounds
        ring.frame = gradient.bounds
        ring.path = CGPath(ellipseIn: rect, transform: nil)
        CATransaction.commit()
    }

    private func updateRotation() {
        guard isAnimating else {
            gradient.removeAnimation(forKey: "sweep")
            return
        }
        guard gradient.animation(forKey: "sweep") == nil else { return }
        let sweep = CABasicAnimation(keyPath: "transform.rotation.z")
        sweep.fromValue = 0
        sweep.toValue = 2 * Double.pi
        sweep.duration = 1.25
        sweep.repeatCount = .infinity
        sweep.isRemovedOnCompletion = false
        gradient.add(sweep, forKey: "sweep")
    }
}

/// A soft living light: a radial glow breathing around a small solid core.
///
/// The glow is a radial gradient whose scale and opacity breathe together, so the
/// cue reads as a slow pulse rather than as a progress indicator.
struct AgentGlowView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentGlowNSView { AgentGlowNSView() }

    func updateNSView(_ nsView: AgentGlowNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentGlowNSView: NSView {
    private let glow = CAGradientLayer()
    private let core = CAShapeLayer()
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        layer?.addSublayer(glow)

        core.shadowOffset = .zero
        core.shadowOpacity = 0.45
        core.shadowRadius = 2
        layer?.addSublayer(core)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentGlowNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            configuredColor = color
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            glow.colors = [
                color.withAlphaComponent(0.55).cgColor,
                color.withAlphaComponent(0).cgColor,
            ]
            core.fillColor = color.cgColor
            core.shadowColor = color.cgColor
            CATransaction.commit()
        }
        if isAnimating != self.isAnimating {
            self.isAnimating = isAnimating
            updateAnimation()
        }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 24, height: 24) }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        let side = min(bounds.width, bounds.height)
        let coreSide = (side * 0.34).rounded()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = CGRect(
            x: (bounds.width - side) / 2,
            y: (bounds.height - side) / 2,
            width: side,
            height: side
        )
        core.frame = CGRect(
            x: (bounds.width - coreSide) / 2,
            y: (bounds.height - coreSide) / 2,
            width: coreSide,
            height: coreSide
        )
        core.path = CGPath(ellipseIn: core.bounds, transform: nil)
        CATransaction.commit()
    }

    private func updateAnimation() {
        guard isAnimating else {
            glow.removeAllAnimations()
            core.removeAllAnimations()
            glow.opacity = 0.7
            core.opacity = 0.9
            return
        }

        let now = CACurrentMediaTime()
        let breathe = CABasicAnimation(keyPath: "transform.scale")
        breathe.fromValue = 0.78
        breathe.toValue = 1.0
        breathe.duration = 1.5
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breathe.beginTime = now
        glow.add(breathe, forKey: "breathe")

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.55
        fade.toValue = 0.95
        fade.duration = 1.5
        fade.autoreverses = true
        fade.repeatCount = .infinity
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        fade.beginTime = now
        glow.add(fade, forKey: "fade")

        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 0.94
        pulse.toValue = 1.08
        pulse.duration = 1.5
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulse.beginTime = now
        core.add(pulse, forKey: "pulse")
    }
}

/// Two crisp rings pinging out of a steady dot, like a signal being sent.
struct AgentSonarView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentSonarNSView { AgentSonarNSView() }

    func updateNSView(_ nsView: AgentSonarNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentSonarNSView: NSView {
    private static let period: CFTimeInterval = 2.0

    private let core = CAShapeLayer()
    private let rings = [CAShapeLayer(), CAShapeLayer()]
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        for ring in rings {
            ring.fillColor = NSColor.clear.cgColor
            ring.lineWidth = 1
            ring.opacity = 0
            layer?.addSublayer(ring)
        }
        layer?.addSublayer(core)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentSonarNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            configuredColor = color
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            core.fillColor = color.cgColor
            core.shadowColor = color.cgColor
            core.shadowOpacity = 0.5
            core.shadowRadius = 2
            core.shadowOffset = .zero
            for ring in rings {
                ring.strokeColor = color.cgColor
            }
            CATransaction.commit()
        }
        if isAnimating != self.isAnimating {
            self.isAnimating = isAnimating
            updateAnimation()
        }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 22, height: 22) }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        let side = min(bounds.width, bounds.height)
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let coreSide = (side * 0.28).rounded()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for ring in rings {
            ring.frame = rect
            ring.path = CGPath(ellipseIn: rect.insetBy(dx: 0.5, dy: 0.5), transform: nil)
        }
        core.frame = CGRect(
            x: (bounds.width - coreSide) / 2,
            y: (bounds.height - coreSide) / 2,
            width: coreSide,
            height: coreSide
        )
        core.path = CGPath(ellipseIn: core.bounds, transform: nil)
        CATransaction.commit()
    }

    private func updateAnimation() {
        guard isAnimating else {
            for ring in rings {
                ring.removeAllAnimations()
                ring.opacity = 0
            }
            core.removeAllAnimations()
            return
        }

        let now = CACurrentMediaTime()
        for (index, ring) in rings.enumerated() {
            ring.removeAllAnimations()

            let expand = CAKeyframeAnimation(keyPath: "transform.scale")
            expand.values = [0.3, 1.0]
            expand.keyTimes = [0, 1]
            expand.duration = Self.period
            expand.repeatCount = .infinity
            expand.timingFunction = CAMediaTimingFunction(name: .easeOut)
            expand.beginTime = now + Double(index) * (Self.period / 2)
            ring.add(expand, forKey: "ping")

            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.85, 0.0]
            fade.keyTimes = [0, 1]
            fade.duration = Self.period
            fade.repeatCount = .infinity
            fade.beginTime = now + Double(index) * (Self.period / 2)
            ring.add(fade, forKey: "fade")
        }
    }
}

/// A glowing core with sparks riding tilted orbits: a tiny swarm, not a widget.
///
/// Every spark follows its own elliptical path at its own speed, so the motion
/// never repeats as a loop you can read. Core Animation owns all of it.
struct AgentNebulaView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentNebulaNSView { AgentNebulaNSView() }

    func updateNSView(_ nsView: AgentNebulaNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentNebulaNSView: NSView {
    private struct Spark {
        let radiusX: CGFloat
        let radiusY: CGFloat
        let tilt: CGFloat
        let duration: CFTimeInterval
        let offset: CFTimeInterval
        let diameter: CGFloat
        let alpha: CGFloat
        let reversed: Bool
    }

    /// Hand-tuned so the orbits cross at different angles: a few rings read as a
    /// machine, a swarm of ones reads as something alive.
    private static let sparks: [Spark] = [
        Spark(
            radiusX: 9.6, radiusY: 5.2, tilt: -24, duration: 3.6, offset: 0, diameter: 2.4,
            alpha: 1.0, reversed: false),
        Spark(
            radiusX: 8.4, radiusY: 4.4, tilt: 32, duration: 2.9, offset: 1.1, diameter: 2.0,
            alpha: 0.85, reversed: true),
        Spark(
            radiusX: 10.4, radiusY: 6.4, tilt: 64, duration: 4.4, offset: 2.3, diameter: 1.8,
            alpha: 0.7, reversed: false),
        Spark(
            radiusX: 7.4, radiusY: 6.8, tilt: 8, duration: 5.1, offset: 0.6, diameter: 1.7,
            alpha: 0.6, reversed: true),
        Spark(
            radiusX: 6.4, radiusY: 3.4, tilt: -52, duration: 2.4, offset: 1.8, diameter: 2.1,
            alpha: 0.9, reversed: false),
        Spark(
            radiusX: 9.0, radiusY: 7.4, tilt: 48, duration: 3.9, offset: 2.9, diameter: 1.6,
            alpha: 0.65, reversed: true),
        Spark(
            radiusX: 5.6, radiusY: 5.0, tilt: -8, duration: 2.7, offset: 0.4, diameter: 1.9,
            alpha: 0.8, reversed: false),
        Spark(
            radiusX: 8.0, radiusY: 3.0, tilt: 20, duration: 3.2, offset: 1.4, diameter: 1.6,
            alpha: 0.7, reversed: true),
    ]

    private static let designSide: CGFloat = 24

    private let halo = CAGradientLayer()
    private let core = CAShapeLayer()
    private var sparkLayers: [CAShapeLayer] = []
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        halo.type = .radial
        halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        halo.endPoint = CGPoint(x: 1, y: 1)
        layer?.addSublayer(halo)

        core.shadowOffset = .zero
        core.shadowOpacity = 0.6
        core.shadowRadius = 2
        layer?.addSublayer(core)

        sparkLayers = Self.sparks.map { _ in CAShapeLayer() }
        for spark in sparkLayers {
            layer?.addSublayer(spark)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentNebulaNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            configuredColor = color
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            let light = color.blended(withFraction: 0.55, of: .white) ?? color
            halo.colors = [
                color.withAlphaComponent(0.28).cgColor,
                color.withAlphaComponent(0).cgColor,
            ]
            core.fillColor = light.cgColor
            core.shadowColor = color.cgColor
            for (spark, layer) in zip(Self.sparks, sparkLayers) {
                layer.fillColor =
                    (color.blended(withFraction: 0.55, of: .white) ?? color).withAlphaComponent(spark.alpha)
                    .cgColor
                layer.shadowColor = color.cgColor
                layer.shadowOpacity = 0.8
                layer.shadowRadius = 2
                layer.shadowOffset = .zero
            }
            CATransaction.commit()
        }
        if isAnimating != self.isAnimating {
            self.isAnimating = isAnimating
            updateAnimation()
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.designSide, height: Self.designSide)
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        let scale = min(bounds.width, bounds.height) / Self.designSide
        let center = CGPoint(x: bounds.midX, y: bounds.midY)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let haloSide = Self.designSide * scale * 0.72
        halo.frame = CGRect(
            x: center.x - haloSide / 2,
            y: center.y - haloSide / 2,
            width: haloSide,
            height: haloSide
        )

        let coreSide = 4.2 * scale
        core.frame = CGRect(
            x: center.x - coreSide / 2,
            y: center.y - coreSide / 2,
            width: coreSide,
            height: coreSide
        )
        core.path = CGPath(ellipseIn: core.bounds, transform: nil)

        for (spark, layer) in zip(Self.sparks, sparkLayers) {
            let side = spark.diameter * scale
            layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            layer.path = CGPath(ellipseIn: layer.bounds, transform: nil)
            layer.position = orbitPath(spark, center: center, scale: scale).currentPoint
        }

        CATransaction.commit()

        if isAnimating {
            updateAnimation()
        }
    }

    private func orbitPath(_ spark: Spark, center: CGPoint, scale: CGFloat) -> CGPath {
        let radiusX = spark.radiusX * scale
        let radiusY = spark.radiusY * scale
        let ellipse = CGPath(
            ellipseIn: CGRect(
                x: center.x - radiusX,
                y: center.y - radiusY,
                width: radiusX * 2,
                height: radiusY * 2
            ),
            transform: nil
        )

        var transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: spark.tilt * .pi / 180)
            .translatedBy(x: -center.x, y: -center.y)
        if spark.reversed {
            transform = transform.concatenating(
                CGAffineTransform(translationX: center.x * 2, y: 0).scaledBy(x: -1, y: 1)
            )
        }
        return ellipse.copy(using: &transform) ?? ellipse
    }

    private func updateAnimation() {
        guard isAnimating else {
            halo.removeAllAnimations()
            core.removeAllAnimations()
            for spark in sparkLayers {
                spark.removeAllAnimations()
            }
            halo.opacity = 0.85
            return
        }

        let now = CACurrentMediaTime()
        let scale = min(bounds.width, bounds.height) / Self.designSide
        guard scale > 0 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)

        let breathe = CABasicAnimation(keyPath: "transform.scale")
        breathe.fromValue = 0.92
        breathe.toValue = 1.08
        breathe.duration = 1.8
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breathe.beginTime = now
        halo.add(breathe, forKey: "breathe")

        let corePulse = CABasicAnimation(keyPath: "transform.scale")
        corePulse.fromValue = 0.92
        corePulse.toValue = 1.1
        corePulse.duration = 1.8
        corePulse.autoreverses = true
        corePulse.repeatCount = .infinity
        corePulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        corePulse.beginTime = now
        core.add(corePulse, forKey: "pulse")

        for (spark, layer) in zip(Self.sparks, sparkLayers) {
            let path = orbitPath(spark, center: center, scale: scale)
            let orbit = CAKeyframeAnimation(keyPath: "position")
            orbit.path = path
            orbit.duration = spark.duration
            orbit.repeatCount = .infinity
            orbit.calculationMode = .paced
            orbit.beginTime = now - spark.offset
            layer.add(orbit, forKey: "orbit")

            let twinkle = CAKeyframeAnimation(keyPath: "opacity")
            twinkle.values = [0.35, 1.0, 0.35]
            twinkle.keyTimes = [0, 0.5, 1]
            twinkle.duration = spark.duration
            twinkle.repeatCount = .infinity
            twinkle.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            twinkle.beginTime = now - spark.offset
            layer.add(twinkle, forKey: "twinkle")
        }
    }
}

/// Glowing rings turning around a bright core: a small gyroscope rather than a
/// progress ring. Each ring turns at its own speed with a spark riding it, so the
/// shape keeps resolving into new intersections.
struct AgentRingsView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentRingsNSView { AgentRingsNSView() }

    func updateNSView(_ nsView: AgentRingsNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentRingsNSView: NSView {
    private struct Ring {
        let width: CGFloat
        let height: CGFloat
        let tilt: CGFloat
        let duration: CFTimeInterval
        let reversed: Bool
        let alpha: CGFloat
        let nodeAngle: CGFloat
        let nodeSize: CGFloat
    }

    private static let rings: [Ring] = [
        Ring(
            width: 22, height: 8.5, tilt: 0, duration: 3.4, reversed: false, alpha: 0.55,
            nodeAngle: -0.7, nodeSize: 2.0),
        Ring(
            width: 19, height: 11.5, tilt: 62, duration: 4.6, reversed: true, alpha: 0.42,
            nodeAngle: 2.3, nodeSize: 1.7),
        Ring(
            width: 16.5, height: 14, tilt: 122, duration: 5.8, reversed: false, alpha: 0.34,
            nodeAngle: 4.1, nodeSize: 1.4),
    ]

    private static let designSide: CGFloat = 26

    private let halo = CAGradientLayer()
    private let core = CAShapeLayer()
    private var ringLayers: [CAShapeLayer] = []
    private var nodeLayers: [CAShapeLayer] = []
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        halo.type = .radial
        halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        halo.endPoint = CGPoint(x: 1, y: 1)
        layer?.addSublayer(halo)

        for _ in Self.rings {
            let ring = CAShapeLayer()
            ring.fillColor = NSColor.clear.cgColor
            ring.lineCap = .round
            layer?.addSublayer(ring)
            ringLayers.append(ring)

            let node = CAShapeLayer()
            node.shadowOffset = .zero
            node.shadowOpacity = 0.7
            node.shadowRadius = 2
            ring.addSublayer(node)
            nodeLayers.append(node)
        }

        core.shadowOffset = .zero
        core.shadowOpacity = 0.65
        core.shadowRadius = 3
        layer?.addSublayer(core)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentRingsNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            configuredColor = color
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            let light = color.blended(withFraction: 0.6, of: .white) ?? color
            halo.colors = [
                color.withAlphaComponent(0.45).cgColor,
                color.withAlphaComponent(0).cgColor,
            ]
            core.fillColor = light.cgColor
            core.shadowColor = color.cgColor
            for (ring, layer) in zip(Self.rings, ringLayers) {
                layer.strokeColor = color.withAlphaComponent(ring.alpha).cgColor
                layer.lineWidth = 0.9
            }
            for layer in nodeLayers {
                layer.fillColor = light.cgColor
                layer.shadowColor = color.cgColor
            }
            CATransaction.commit()
        }
        if isAnimating != self.isAnimating {
            self.isAnimating = isAnimating
            updateAnimation()
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.designSide, height: Self.designSide)
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        let scale = min(bounds.width, bounds.height) / Self.designSide
        let center = CGPoint(x: bounds.midX, y: bounds.midY)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let haloSide = Self.designSide * scale * 0.75
        halo.frame = CGRect(
            x: center.x - haloSide / 2,
            y: center.y - haloSide / 2,
            width: haloSide,
            height: haloSide
        )

        let coreSide = 4.6 * scale
        core.frame = CGRect(
            x: center.x - coreSide / 2,
            y: center.y - coreSide / 2,
            width: coreSide,
            height: coreSide
        )
        core.path = CGPath(ellipseIn: core.bounds, transform: nil)

        for (ring, layer) in zip(Self.rings, ringLayers) {
            layer.frame = bounds
            layer.path = ringPath(ring, center: center, scale: scale)
        }

        for (ring, node) in zip(Self.rings, nodeLayers) {
            let side = ring.nodeSize * scale
            node.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            node.path = CGPath(ellipseIn: node.bounds, transform: nil)
            node.position = nodePosition(ring, center: center, scale: scale)
        }

        CATransaction.commit()

        if isAnimating {
            updateAnimation()
        }
    }

    private func ringPath(_ ring: Ring, center: CGPoint, scale: CGFloat) -> CGPath {
        let width = ring.width * scale
        let height = ring.height * scale
        let base = CGPath(
            ellipseIn: CGRect(
                x: center.x - width / 2,
                y: center.y - height / 2,
                width: width,
                height: height
            ),
            transform: nil
        )
        var transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: ring.tilt * .pi / 180)
            .translatedBy(x: -center.x, y: -center.y)
        return base.copy(using: &transform) ?? base
    }

    private func nodePosition(_ ring: Ring, center: CGPoint, scale: CGFloat) -> CGPoint {
        let radiusX = ring.width * scale / 2
        let radiusY = ring.height * scale / 2
        let local = CGPoint(
            x: center.x + radiusX * cos(ring.nodeAngle),
            y: center.y + radiusY * sin(ring.nodeAngle)
        )
        let transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: ring.tilt * .pi / 180)
            .translatedBy(x: -center.x, y: -center.y)
        return local.applying(transform)
    }

    private func updateAnimation() {
        guard isAnimating else {
            halo.removeAllAnimations()
            core.removeAllAnimations()
            for layer in ringLayers {
                layer.removeAllAnimations()
                layer.transform = CATransform3DIdentity
            }
            return
        }

        let now = CACurrentMediaTime()

        let breathe = CABasicAnimation(keyPath: "transform.scale")
        breathe.fromValue = 0.85
        breathe.toValue = 1.05
        breathe.duration = 2.0
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breathe.beginTime = now
        halo.add(breathe, forKey: "breathe")

        let corePulse = CABasicAnimation(keyPath: "transform.scale")
        corePulse.fromValue = 0.94
        corePulse.toValue = 1.1
        corePulse.duration = 2.0
        corePulse.autoreverses = true
        corePulse.repeatCount = .infinity
        corePulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        corePulse.beginTime = now
        core.add(corePulse, forKey: "pulse")

        for (ring, layer) in zip(Self.rings, ringLayers) {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            if ring.reversed {
                spin.fromValue = 2 * Double.pi
                spin.toValue = 0
            } else {
                spin.fromValue = 0
                spin.toValue = 2 * Double.pi
            }
            spin.duration = ring.duration
            spin.repeatCount = .infinity
            spin.timingFunction = CAMediaTimingFunction(name: .linear)
            spin.beginTime = now
            layer.add(spin, forKey: "spin")
        }
    }
}

/// A lit marble: soft colour blobs drifting inside a masked sphere, like a pocket
/// aurora. The colour does the "alive" work a spinner cannot.
struct AgentPlasmaView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentPlasmaNSView { AgentPlasmaNSView() }

    func updateNSView(_ nsView: AgentPlasmaNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentPlasmaNSView: NSView {
    private struct Blob {
        let mix: NSColor
        let fraction: CGFloat
        let diameter: CGFloat
        let orbitX: CGFloat
        let orbitY: CGFloat
        let period: CFTimeInterval
        let phase: CFTimeInterval
        let alpha: CGFloat
    }

    private static let blobs: [Blob] = [
        Blob(
            mix: .cyan, fraction: 0.55, diameter: 15, orbitX: 4, orbitY: 3, period: 4.4,
            phase: 0, alpha: 0.85),
        Blob(
            mix: .systemPurple, fraction: 0.5, diameter: 13, orbitX: 5, orbitY: 4, period: 5.8,
            phase: 1.9, alpha: 0.8),
        Blob(
            mix: .white, fraction: 0.35, diameter: 9, orbitX: 3, orbitY: 5, period: 3.6,
            phase: 3.1, alpha: 0.7),
    ]

    private static let designSide: CGFloat = 24

    private let glow = CAGradientLayer()
    private let orb = CALayer()
    private let maskShape = CAShapeLayer()
    private let base = CAGradientLayer()
    private let rim = CAShapeLayer()
    private var blobLayers: [CAGradientLayer] = []
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        layer?.addSublayer(glow)

        orb.masksToBounds = true
        base.type = .radial
        base.startPoint = CGPoint(x: 0.5, y: 0.5)
        base.endPoint = CGPoint(x: 1, y: 1)
        orb.addSublayer(base)
        maskShape.fillColor = NSColor.black.cgColor
        orb.mask = maskShape

        blobLayers = Self.blobs.map { _ in
            let layer = CAGradientLayer()
            layer.type = .radial
            layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            layer.endPoint = CGPoint(x: 1, y: 1)
            return layer
        }
        for blob in blobLayers {
            orb.addSublayer(blob)
        }
        layer?.addSublayer(orb)

        rim.fillColor = NSColor.clear.cgColor
        layer?.addSublayer(rim)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentPlasmaNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            configuredColor = color
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            glow.colors = [
                color.withAlphaComponent(0.4).cgColor,
                color.withAlphaComponent(0).cgColor,
            ]
            base.colors = [
                color.withAlphaComponent(0.75).cgColor,
                color.withAlphaComponent(0.16).cgColor,
            ]
            rim.strokeColor = NSColor.white.withAlphaComponent(0.18).cgColor
            for (blob, layer) in zip(Self.blobs, blobLayers) {
                let tint = color.blended(withFraction: blob.fraction, of: blob.mix) ?? color
                layer.colors = [
                    tint.withAlphaComponent(blob.alpha).cgColor,
                    tint.withAlphaComponent(0).cgColor,
                ]
            }
            CATransaction.commit()
        }
        if isAnimating != self.isAnimating {
            self.isAnimating = isAnimating
            updateAnimation()
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.designSide, height: Self.designSide)
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        let scale = min(bounds.width, bounds.height) / Self.designSide
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let orbSide = Self.designSide * scale * 0.9
        let orbRect = CGRect(
            x: center.x - orbSide / 2,
            y: center.y - orbSide / 2,
            width: orbSide,
            height: orbSide
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let haloSide = Self.designSide * scale * 1.25
        glow.frame = CGRect(
            x: center.x - haloSide / 2,
            y: center.y - haloSide / 2,
            width: haloSide,
            height: haloSide
        )

        orb.frame = orbRect
        maskShape.frame = orb.bounds
        maskShape.path = CGPath(ellipseIn: orb.bounds, transform: nil)
        base.frame = orb.bounds

        for (blob, layer) in zip(Self.blobs, blobLayers) {
            let side = blob.diameter * scale
            layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            layer.position = blobPath(blob, in: orb.bounds, scale: scale).currentPoint
        }

        rim.frame = orbRect
        rim.path = CGPath(ellipseIn: rim.bounds.insetBy(dx: 0.35, dy: 0.35), transform: nil)

        CATransaction.commit()

        if isAnimating {
            updateAnimation()
        }
    }

    private func blobPath(_ blob: Blob, in rect: CGRect, scale: CGFloat) -> CGPath {
        let radiusX = blob.orbitX * scale
        let radiusY = blob.orbitY * scale
        return CGPath(
            ellipseIn: CGRect(
                x: rect.midX - radiusX,
                y: rect.midY - radiusY,
                width: radiusX * 2,
                height: radiusY * 2
            ),
            transform: nil
        )
    }

    private func updateAnimation() {
        guard isAnimating else {
            glow.removeAllAnimations()
            for layer in blobLayers {
                layer.removeAllAnimations()
            }
            return
        }

        let now = CACurrentMediaTime()
        let scale = min(bounds.width, bounds.height) / Self.designSide
        guard scale > 0, orb.bounds.width > 1 else { return }

        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = 0.55
        breathe.toValue = 1.0
        breathe.duration = 2.2
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breathe.beginTime = now
        glow.add(breathe, forKey: "breathe")

        for (blob, layer) in zip(Self.blobs, blobLayers) {
            let path = blobPath(blob, in: orb.bounds, scale: scale)
            let drift = CAKeyframeAnimation(keyPath: "position")
            drift.path = path
            drift.duration = blob.period
            drift.repeatCount = .infinity
            drift.calculationMode = .paced
            drift.beginTime = now - blob.phase
            layer.add(drift, forKey: "drift")

            let swell = CABasicAnimation(keyPath: "transform.scale")
            swell.fromValue = 0.85
            swell.toValue = 1.15
            swell.duration = blob.period * 0.7
            swell.autoreverses = true
            swell.repeatCount = .infinity
            swell.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            swell.beginTime = now
            layer.add(swell, forKey: "swell")
        }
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

/// A donut gauge for a single 0–100 reading.
///
/// Drawn with SwiftUI shapes rather than Core Animation: it only exists while the
/// panel is open and repaints at the sampling cadence, not per frame.
struct RingGauge: View {
    let value: Double?
    let accent: Color
    var lineWidth: CGFloat = 5.5

    private var fraction: CGFloat {
        guard let value else { return 0 }
        return CGFloat(min(max(value, 0), 100) / 100)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(accent.opacity(0.16), lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: fraction)
                .stroke(
                    accent,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.55), value: fraction)
        }
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }
}

// MARK: - Card surface

/// The one surface shared by every card in the panel: a raised slab on the pure
/// black island, lit from the top, with a hairline edge. Cards must agree on
/// this, or the panel reads as a patchwork of greys.
struct CardSurface: ViewModifier {
    var cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                shape
                    .fill(Theme.cardFill)
                    .overlay(
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.055),
                                    Color.white.opacity(0.012),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    )
            )
            .overlay(shape.stroke(Theme.cardStroke, lineWidth: 0.8))
    }
}

extension View {
    func cardSurface(cornerRadius: CGFloat) -> some View {
        modifier(CardSurface(cornerRadius: cornerRadius))
    }
}
