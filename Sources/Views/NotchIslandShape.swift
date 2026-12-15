import SwiftUI

/// A notch-attached island silhouette with a soft seam against the screen edge.
///
/// The top edge is flush with the screen, but the vertical sides do not meet it at
/// a hard 90° angle. Each side flows into the top edge through a small concave
/// shoulder, so the black surface appears to grow out of the bezel. The bottom
/// corners stay convex and rounded.
///
/// Every corner is a continuous corner, the same curve macOS draws on its own
/// surfaces: it runs further along each straight edge and reaches that edge with
/// zero curvature. A circular arc instead starts turning at full rate the moment
/// it leaves the edge, and the outline visibly steps from straight to round — at
/// 14 pt on a 38 pt bar that step is what makes a corner read as a circle glued
/// onto a line rather than one surface.
struct NotchIslandShape: Shape {
    let horizontalInset: CGFloat
    let bottomInset: CGFloat
    let cornerRadius: CGFloat

    /// How far the concave seam reaches along the top edge and down the side.
    /// It is a reach, not a radius: the collapsed bar is only 38 pt tall, and a
    /// continuous corner runs 1.53 × its radius along each edge, so a seam of
    /// 12 pt is a continuous radius of 7.8 pt.
    let topSeamRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let island = CGRect(
            x: rect.minX + horizontalInset,
            y: rect.minY,
            width: max(0, rect.width - horizontalInset * 2),
            height: max(0, rect.height - bottomInset)
        )
        guard island.width > 0, island.height > 0 else { return Path() }

        let seamReach = min(topSeamRadius, island.width / 2, island.height / 2)
        let bodyLeft = island.minX + seamReach
        let bodyRight = island.maxX - seamReach
        let bodyWidth = max(0, island.width - seamReach * 2)

        // A continuous corner needs 1.53 × its radius of edge on both sides, so
        // the radius is what has to give when the bar is short or the island is
        // narrowing through the spring.
        let radius = min(
            cornerRadius,
            bodyWidth / 2 / IslandCorner.reachPerRadius,
            max(0, island.height - seamReach) / IslandCorner.reachPerRadius
        )
        let cornerReach = radius * IslandCorner.reachPerRadius

        var path = Path()
        path.move(to: CGPoint(x: island.minX, y: island.minY))
        path.addLine(to: CGPoint(x: island.maxX, y: island.minY))

        // Right seam: the top edge flows into the right side.
        IslandCorner(
            vertex: CGPoint(x: bodyRight, y: island.minY),
            leaving: CGVector(dx: 0, dy: 1),
            arriving: CGVector(dx: 1, dy: 0),
            reach: seamReach
        ).add(to: &path)
        path.addLine(to: CGPoint(x: bodyRight, y: island.maxY - cornerReach))

        // Bottom-right corner.
        IslandCorner(
            vertex: CGPoint(x: bodyRight, y: island.maxY),
            leaving: CGVector(dx: -1, dy: 0),
            arriving: CGVector(dx: 0, dy: -1),
            reach: cornerReach
        ).add(to: &path)
        path.addLine(to: CGPoint(x: bodyLeft + cornerReach, y: island.maxY))

        // Bottom-left corner.
        IslandCorner(
            vertex: CGPoint(x: bodyLeft, y: island.maxY),
            leaving: CGVector(dx: 0, dy: -1),
            arriving: CGVector(dx: 1, dy: 0),
            reach: cornerReach
        ).add(to: &path)
        path.addLine(to: CGPoint(x: bodyLeft, y: island.minY + seamReach))

        // Left seam, mirrored.
        IslandCorner(
            vertex: CGPoint(x: bodyLeft, y: island.minY),
            leaving: CGVector(dx: -1, dy: 0),
            arriving: CGVector(dx: 0, dy: 1),
            reach: seamReach
        ).add(to: &path)
        path.closeSubpath()
        return path
    }
}

/// One corner of the island, drawn in the frame of its two straight edges.
///
/// The three cubics are the ones SwiftUI returns for
/// `RoundedRectangle(cornerRadius:style:.continuous).path(in:)`, normalised by
/// the corner's reach: (0, 1) where the outline arrives, (1, 0) where it leaves.
/// They are symmetric about the diagonal, have zero curvature at both
/// ends, and are scale invariant, so one set of constants covers the 14 pt
/// corner and the 30 pt one.
private struct IslandCorner {
    /// Reach per unit of radius: a continuous corner runs 1.5287 × its radius
    /// along each edge, where a circular arc runs exactly its radius.
    static let reachPerRadius: CGFloat = 1.5286649465560913

    let vertex: CGPoint
    /// Unit vector along the edge the outline leaves on.
    let leaving: CGVector
    /// Unit vector along the edge the outline arrives on.
    let arriving: CGVector
    let reach: CGFloat

    private func point(_ alongLeaving: CGFloat, _ alongArriving: CGFloat) -> CGPoint {
        CGPoint(
            x: vertex.x + leaving.dx * alongLeaving * reach + arriving.dx * alongArriving * reach,
            y: vertex.y + leaving.dy * alongLeaving * reach + arriving.dy * alongArriving * reach
        )
    }

    func add(to path: inout Path) {
        path.addCurve(
            to: point(0.049004460, 0.413101633),
            control1: point(0, 0.712052704),
            control2: point(0, 0.568081981)
        )
        path.addCurve(
            to: point(0.413101633, 0.049004460),
            control1: point(0.110593238, 0.243888639),
            control2: point(0.243888639, 0.110593238)
        )
        path.addCurve(
            to: point(1, 0),
            control1: point(0.568081981, 0),
            control2: point(0.712052704, 0)
        )
    }
}
