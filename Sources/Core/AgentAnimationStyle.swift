import Foundation

/// How the right wing shows a running turn while the agent is working.
///
/// Two faces, two jobs: how long this turn has been running, or the shape people
/// already read as an assistant writing. The settings picker and the wing read the
/// same value.
enum AgentAnimationStyle: String, CaseIterable, Identifiable {
    /// The turn's elapsed time next to a dot that breathes with the clock.
    case timer
    /// Three dots breathing in sequence.
    case dots

    var id: String { rawValue }

    var title: String {
        switch self {
        case .timer: return "计时"
        case .dots: return "呼吸点"
        }
    }

    /// One line under the picker, so the choice explains itself without a preview.
    var detail: String {
        switch self {
        case .timer: return "右翼显示本次任务已用时间，只用一个呼吸的点表示仍在运行。"
        case .dots: return "三个点依次呼吸，最容易读成「正在书写」。"
        }
    }
}
