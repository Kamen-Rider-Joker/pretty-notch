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
