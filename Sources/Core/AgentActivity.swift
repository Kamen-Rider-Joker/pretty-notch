import Foundation
import SwiftUI

/// A local AI coding tool the island can observe.
///
/// The collapsed right wing is only about 51 pt wide, so a running turn shows
/// just its mark and spinner; the announcement tab uses `displayName` because
/// it has the full bar to itself.
enum AgentKind: String, CaseIterable, Identifiable, Sendable {
    case dsh
    case chatgpt
    case claude
    case other

    var id: String { rawValue }

    /// The tools the settings can switch on and off. `.other` is only a fallback
    /// for a source this build does not recognise, so it never appears in a menu.
    static let monitored: [AgentKind] = [.dsh, .chatgpt, .claude]

    var displayName: String {
        switch self {
        case .dsh: return "DeepSeek Harness"
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude Code"
        case .other: return "AI"
        }
    }

    /// The label used where the width is a caption rather than a sentence.
    var shortName: String {
        switch self {
        case .dsh: return "DeepSeek"
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude"
        case .other: return "AI"
        }
    }

    /// The tool's own colour, so a mark reads as that product rather than as a
    /// slot in the metric palette. ChatGPT has no colour on black, so its mark
    /// stays white like the other text.
    var brandColor: Color {
        switch self {
        case .dsh: return Color(red: 0.30, green: 0.42, blue: 1.00)
        case .chatgpt: return Color.white.opacity(0.92)
        case .claude: return Color(red: 0.85, green: 0.47, blue: 0.34)
        case .other: return Theme.violet
        }
    }

    /// `brandColor` for a surface that follows the system appearance. The white
    /// ChatGPT mark is invisible on the light settings card, so it falls back to
    /// the label colour there; every other brand keeps its own tint.
    var adaptiveBrandColor: Color {
        switch self {
        case .chatgpt: return Color.primary
        default: return brandColor
        }
    }

    var symbolName: String {
        switch self {
        case .claude: return "asterisk"
        default: return "cpu"
        }
    }

    /// Bundled brand marks, drawn as template images so the accent colour tints
    /// them. Falls back to `symbolName` for a tool without artwork.
    var imageName: String? {
        switch self {
        case .dsh: return "AgentDeepSeek"
        case .chatgpt: return "AgentOpenAI"
        case .claude: return "AgentClaude"
        case .other: return nil
        }
    }

    init(raw: String) {
        switch raw.lowercased() {
        case "dsh", "deepseek", "harness": self = .dsh
        case "chatgpt", "codex", "openai": self = .chatgpt
        case "claude", "claude-code": self = .claude
        default: self = .other
        }
    }
}

/// One running turn, as reported either by the tool itself or by its transcript.
struct AgentActivity: Identifiable, Equatable, Sendable {
    let id: String
    let kind: AgentKind
    var title: String
    var startedAt: Date
    var updatedAt: Date

    init(
        id: String,
        kind: AgentKind,
        title: String,
        startedAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.startedAt = startedAt
        self.updatedAt = updatedAt
    }

    /// What the announcement tab says under the tool name: the project folder,
    /// mirroring how the track tab pairs a title with its artist.
    var subtitle: String {
        title.isEmpty ? "开始执行" : title
    }
}
