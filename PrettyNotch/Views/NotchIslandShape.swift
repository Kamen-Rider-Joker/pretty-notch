import SwiftUI

/// A clean, floating island silhouette.
///
/// It is intentionally a continuous rounded rectangle rather than a funnel-shaped
/// neck: the physical camera housing supplies the top-notch silhouette, while the
/// software surface stays simple and predictable.
struct NotchIslandShape: Shape {
    let topInset: CGFloat
    let horizontalInset: CGFloat
    let bottomInset: CGFloat
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let island = CGRect(
            x: rect.minX + horizontalInset,
            y: rect.minY + topInset,
            width: max(0, rect.width - horizontalInset * 2),
            height: max(0, rect.height - topInset - bottomInset)
        )
        guard island.width > 0, island.height > 0 else { return Path() }

        return RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .path(in: island)
    }
}
