import Foundation

/// How the right wing shows a running turn while the agent is working.
///
/// All three are Core Animation loops, so a turn lasting minutes costs no
/// SwiftUI frames. The settings picker and the wing read the same value.
enum AgentAnimationStyle: String, CaseIterable, Identifiable {
    /// Three dots breathing in sequence.
    case dots
    /// A gradient comet sweeping around a faint ring.
    case comet
    /// Five slim bars, the same family as the music waveform.
    case wave
    /// A soft radial glow breathing around a small solid core.
    case glow
    /// Two crisp rings pinging out of a steady dot.
    case sonar
    /// A glowing core with sparks riding tilted orbits.
    case nebula
    /// Glowing rings turning around a bright core like a gyroscope.
    case rings
    /// A marble of drifting colour: soft blobs swirling inside a lit sphere.
    case plasma

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dots: return "呼吸点"
        case .comet: return "渐变彗星"
        case .wave: return "迷你波形"
        case .glow: return "呼吸光晕"
        case .sonar: return "声呐"
        case .nebula: return "粒子星云"
        case .rings: return "星环"
        case .plasma: return "极光球"
        }
    }
}
