import SwiftUI

/// A notch-attached island silhouette with a soft seam against the screen edge.
///
/// The top edge is flush with the screen, but the vertical sides do not meet it at
/// a hard 90° angle. Each side flows into the top edge through a small concave
/// shoulder, so the black surface appears to grow out of the bezel. The bottom
/// corners stay convex and rounded.
struct NotchIslandShape: Shape {
    let horizontalInset: CGFloat
    let bottomInset: CGFloat
    let cornerRadius: CGFloat
    let topSeamRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let island = CGRect(
            x: rect.minX + horizontalInset,
            y: rect.minY,
            width: max(0, rect.width - horizontalInset * 2),
            height: max(0, rect.height - bottomInset)
        )
        guard island.width > 0, island.height > 0 else { return Path() }

        let shoulder = min(topSeamRadius, island.width / 2, island.height / 2)
        let bodyLeft = island.minX + shoulder
        let bodyRight = island.maxX - shoulder
        let bodyWidth = max(0, island.width - shoulder * 2)
        let radius = min(cornerRadius, bodyWidth / 2, island.height / 2)
        let control = shoulder * 0.5523

        var path = Path()
        path.move(to: CGPoint(x: island.minX, y: island.minY))
        path.addLine(to: CGPoint(x: island.maxX, y: island.minY))

        // Right shoulder: top edge flows into the right side.
        path.addCurve(
            to: CGPoint(x: bodyRight, y: island.minY + shoulder),
            control1: CGPoint(x: island.maxX - control, y: island.minY),
            control2: CGPoint(x: bodyRight, y: island.minY + shoulder - control)
        )
        path.addLine(to: CGPoint(x: bodyRight, y: island.maxY - radius))

        // Bottom-right corner.
        path.addArc(
            center: CGPoint(x: bodyRight - radius, y: island.maxY - radius),
            radius: radius,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: bodyLeft + radius, y: island.maxY))

        // Bottom-left corner.
        path.addArc(
            center: CGPoint(x: bodyLeft + radius, y: island.maxY - radius),
            radius: radius,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: bodyLeft, y: island.minY + shoulder))

        // Left shoulder, mirrored.
        path.addCurve(
            to: CGPoint(x: island.minX, y: island.minY),
            control1: CGPoint(x: bodyLeft, y: island.minY + shoulder - control),
            control2: CGPoint(x: island.minX + control, y: island.minY)
        )
        path.closeSubpath()
        return path
    }
}
