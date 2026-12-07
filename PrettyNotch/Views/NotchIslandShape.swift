import SwiftUI

/// A notch-attached island silhouette.
///
/// The top edge is deliberately square and flush with the screen's top edge so the
/// black surface merges with the camera housing instead of floating below it. Only
/// the bottom corners are rounded, matching the way the hardware notch opens into
/// the menu bar.
struct NotchIslandShape: Shape {
    let horizontalInset: CGFloat
    let bottomInset: CGFloat
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let island = CGRect(
            x: rect.minX + horizontalInset,
            y: rect.minY,
            width: max(0, rect.width - horizontalInset * 2),
            height: max(0, rect.height - bottomInset)
        )
        guard island.width > 0, island.height > 0 else { return Path() }

        return UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: cornerRadius,
            bottomTrailingRadius: cornerRadius,
            topTrailingRadius: 0,
            style: .continuous
        ).path(in: island)
    }
}
