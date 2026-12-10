import SwiftUI

/// A compact visual language for the island.
///
/// The outer panel is strict black (#000000), exactly like the hardware notch.
/// Color is reserved for content and semantics: mint = CPU, periwinkle = GPU,
/// peach = memory.
enum Theme {
    static let panelBackground = Color.black
    static let mint = Color(red: 0.40, green: 0.94, blue: 0.76)
    static let periwinkle = Color(red: 0.57, green: 0.66, blue: 1.00)
    static let peach = Color(red: 1.00, green: 0.76, blue: 0.52)
    static let violet = Color(red: 0.72, green: 0.56, blue: 1.00)
    static let rose = Color(red: 1.00, green: 0.48, blue: 0.62)

    static let primaryText = Color.white.opacity(0.96)
    static let secondaryText = Color.white.opacity(0.64)
    static let tertiaryText = Color.white.opacity(0.50)
    /// Cards sit on a pure black panel, so their surface has to be a clear step
    /// lighter than the panel or the boundary disappears on an OLED display.
    static let cardFill = Color.white.opacity(0.078)
    static let cardStroke = Color.white.opacity(0.145)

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
