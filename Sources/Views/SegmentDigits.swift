import SwiftUI

/// A seven-segment readout drawn as strokes instead of set in a font.
///
/// Nothing to license or bundle, crisp at any size, and every digit keeps the
/// same advance width so a changing number never jitters.
struct SegmentDigits: View {
    let text: String
    var height: CGFloat
    var color: Color
    /// Stroke thickness as a fraction of the digit height.
    var weight: CGFloat = 0.095
    /// Break between two segments, as a fraction of the stroke thickness.
    var gap: CGFloat = 0.72

    private var digitWidth: CGFloat { height * 0.54 }
    private var spacing: CGFloat { height * 0.12 }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, character in
                SegmentDigit(
                    character: character,
                    width: digitWidth,
                    height: height,
                    weight: weight,
                    gap: gap,
                    color: color
                )
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

private struct SegmentDigit: View {
    let character: Character
    let width: CGFloat
    let height: CGFloat
    let weight: CGFloat
    let gap: CGFloat
    let color: Color

    var body: some View {
        Canvas { context, size in
            let thickness = size.height * weight
            let inset = thickness / 2
            let breakLength = thickness * gap
            let midY = size.height / 2
            let leftX = inset
            let rightX = size.width - inset
            let topY = inset
            let bottomY = size.height - inset
            let segments = Self.segments(for: character)

            var path = Path()
            if segments.contains(.top) {
                path.move(to: CGPoint(x: leftX + breakLength, y: topY))
                path.addLine(to: CGPoint(x: rightX - breakLength, y: topY))
            }
            if segments.contains(.middle) {
                path.move(to: CGPoint(x: leftX + breakLength, y: midY))
                path.addLine(to: CGPoint(x: rightX - breakLength, y: midY))
            }
            if segments.contains(.bottom) {
                path.move(to: CGPoint(x: leftX + breakLength, y: bottomY))
                path.addLine(to: CGPoint(x: rightX - breakLength, y: bottomY))
            }
            if segments.contains(.upperLeft) {
                path.move(to: CGPoint(x: leftX, y: topY + breakLength))
                path.addLine(to: CGPoint(x: leftX, y: midY - breakLength))
            }
            if segments.contains(.upperRight) {
                path.move(to: CGPoint(x: rightX, y: topY + breakLength))
                path.addLine(to: CGPoint(x: rightX, y: midY - breakLength))
            }
            if segments.contains(.lowerLeft) {
                path.move(to: CGPoint(x: leftX, y: midY + breakLength))
                path.addLine(to: CGPoint(x: leftX, y: bottomY - breakLength))
            }
            if segments.contains(.lowerRight) {
                path.move(to: CGPoint(x: rightX, y: midY + breakLength))
                path.addLine(to: CGPoint(x: rightX, y: bottomY - breakLength))
            }

            context.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(lineWidth: thickness, lineCap: .round)
            )
        }
        .frame(width: width, height: height)
    }

    private struct Segments: OptionSet {
        let rawValue: Int
        static let top = Segments(rawValue: 1 << 0)
        static let upperRight = Segments(rawValue: 1 << 1)
        static let lowerRight = Segments(rawValue: 1 << 2)
        static let bottom = Segments(rawValue: 1 << 3)
        static let lowerLeft = Segments(rawValue: 1 << 4)
        static let upperLeft = Segments(rawValue: 1 << 5)
        static let middle = Segments(rawValue: 1 << 6)

        static let all: Segments = [
            .top, .upperRight, .lowerRight, .bottom, .lowerLeft, .upperLeft, .middle,
        ]
    }

    private static func segments(for character: Character) -> Segments {
        switch character {
        case "0": return [.top, .upperRight, .lowerRight, .bottom, .lowerLeft, .upperLeft]
        case "1": return [.upperRight, .lowerRight]
        case "2": return [.top, .upperRight, .middle, .lowerLeft, .bottom]
        case "3": return [.top, .upperRight, .middle, .lowerRight, .bottom]
        case "4": return [.upperLeft, .middle, .upperRight, .lowerRight]
        case "5": return [.top, .upperLeft, .middle, .lowerRight, .bottom]
        case "6": return [.top, .upperLeft, .lowerLeft, .middle, .lowerRight, .bottom]
        case "7": return [.top, .upperRight, .lowerRight]
        case "8": return .all
        case "9": return [.top, .upperLeft, .middle, .upperRight, .lowerRight, .bottom]
        default: return []
        }
    }
}
