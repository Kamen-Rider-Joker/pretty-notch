import SwiftUI

/// A compact visual language for the island.
///
/// The panel is always dark, because it visually merges with the hardware notch.
/// Color is used semantically: mint = CPU, periwinkle = GPU, peach = memory.
enum Theme {
    static let islandTop = Color(red: 0.047, green: 0.050, blue: 0.063)
    static let islandBottom = Color(red: 0.016, green: 0.017, blue: 0.023)
    static let mint = Color(red: 0.40, green: 0.94, blue: 0.76)
    static let periwinkle = Color(red: 0.57, green: 0.66, blue: 1.00)
    static let peach = Color(red: 1.00, green: 0.76, blue: 0.52)
    static let violet = Color(red: 0.72, green: 0.56, blue: 1.00)
    static let rose = Color(red: 1.00, green: 0.48, blue: 0.62)

    static let primaryText = Color.white.opacity(0.96)
    static let secondaryText = Color.white.opacity(0.64)
    static let tertiaryText = Color.white.opacity(0.50)
    static let hairline = Color.white.opacity(0.09)
    static let cardFill = Color.white.opacity(0.052)
    static let cardStroke = Color.white.opacity(0.075)
    static let softHighlight = Color.white.opacity(0.13)

    static let panelGradient = LinearGradient(
        colors: [islandTop, islandBottom],
        startPoint: .top,
        endPoint: .bottom
    )

    static let specularStroke = LinearGradient(
        colors: [Color.white.opacity(0.20), Color.white.opacity(0.035), Color.white.opacity(0.08)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func accent(for kind: MetricKind) -> Color {
        switch kind {
        case .cpu: return mint
        case .gpu: return periwinkle
        case .memory: return peach
        }
    }
}

enum MetricKind: CaseIterable, Identifiable {
    case cpu
    case gpu
    case memory

    var id: Self { self }

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "内存"
        }
    }

    var symbolName: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "square.stack.3d.up.fill"
        case .memory: return "memorychip"
        }
    }

    var accent: Color { Theme.accent(for: self) }
}

extension Color {
    /// Converts a sampled artwork color into a luminous accent that stays readable on black.
    init(artworkTint tint: NSColor?) {
        guard let tint else {
            self = Theme.violet
            return
        }
        let rgb = tint.usingColorSpace(.deviceRGB) ?? NSColor(calibratedRed: 0.72, green: 0.56, blue: 1, alpha: 1)
        let boost: CGFloat = 0.28
        self = Color(
            red: min(1, rgb.redComponent * (1 - boost) + boost),
            green: min(1, rgb.greenComponent * (1 - boost) + boost),
            blue: min(1, rgb.blueComponent * (1 - boost) + boost)
        )
    }
}
