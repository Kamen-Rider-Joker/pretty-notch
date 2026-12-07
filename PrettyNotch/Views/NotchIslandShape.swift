import SwiftUI

/// The signature silhouette: a narrow neck around the camera housing that flares
/// into a wide, softly rounded island.
///
/// The shape is computed from the live window size, so the same path animates
/// continuously during the spring resize instead of cross-fading between sizes.
struct NotchIslandShape: Shape {
    let notchWidth: CGFloat
    let topBarWidth: CGFloat
    let shadowInset: CGFloat
    let bottomInset: CGFloat

    func path(in rect: CGRect) -> Path {
        let island = CGRect(
            x: rect.minX + shadowInset,
            y: rect.minY,
            width: max(0, rect.width - shadowInset * 2),
            height: max(0, rect.height - bottomInset)
        )
        let width = island.width
        let height = island.height
        guard width > 0, height > 0 else { return Path() }

        let neckWidth = min(width, topBarWidth)
        let neckLeft = island.minX + (width - neckWidth) / 2
        let neckRight = neckLeft + neckWidth
        let topRadius = min(12, neckWidth / 2, height / 2)
        let bottomRadius = min(30, width / 2, height / 2)
        let flareY = min(
            height - min(24, height * 0.3),
            max(64, height * 0.18)
        )
        let hasFlare = neckWidth < width - 0.5

        var path = Path()
        path.move(to: CGPoint(x: neckLeft + topRadius, y: island.minY))
        path.addLine(to: CGPoint(x: neckRight - topRadius, y: island.minY))
        path.addQuadCurve(
            to: CGPoint(x: neckRight, y: island.minY + topRadius),
            control: CGPoint(x: neckRight, y: island.minY)
        )

        if hasFlare {
            path.addLine(to: CGPoint(x: neckRight, y: island.minY + flareY - 10))
            path.addCurve(
                to: CGPoint(x: island.maxX, y: island.minY + flareY),
                control1: CGPoint(x: neckRight, y: island.minY + flareY * 0.55),
                control2: CGPoint(x: island.maxX, y: island.minY + flareY * 0.58)
            )
        } else {
            path.addLine(to: CGPoint(x: island.maxX, y: island.minY + topRadius))
        }

        path.addLine(to: CGPoint(x: island.maxX, y: island.maxY - bottomRadius))
        path.addQuadCurve(
            to: CGPoint(x: island.maxX - bottomRadius, y: island.maxY),
            control: CGPoint(x: island.maxX, y: island.maxY)
        )
        path.addLine(to: CGPoint(x: island.minX + bottomRadius, y: island.maxY))
        path.addQuadCurve(
            to: CGPoint(x: island.minX, y: island.maxY - bottomRadius),
            control: CGPoint(x: island.minX, y: island.maxY)
        )

        if hasFlare {
            path.addLine(to: CGPoint(x: island.minX, y: island.minY + flareY))
            path.addCurve(
                to: CGPoint(x: neckLeft, y: island.minY + topRadius),
                control1: CGPoint(x: island.minX, y: island.minY + flareY * 0.58),
                control2: CGPoint(x: neckLeft, y: island.minY + flareY * 0.55)
            )
        } else {
            path.addLine(to: CGPoint(x: island.minX, y: island.minY + topRadius))
        }

        path.addQuadCurve(
            to: CGPoint(x: neckLeft + topRadius, y: island.minY),
            control: CGPoint(x: neckLeft, y: island.minY)
        )
        path.closeSubpath()
        return path
    }
}
