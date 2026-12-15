import Foundation

/// How the right wing shows a running turn while the agent is working.
///
/// Three faces, three jobs: a pulse that says "still alive" without stopping to
/// spin, the elapsed time, or the shape people already read as an assistant
/// writing. The settings picker and the wing read the same value.
enum AgentAnimationStyle: String, CaseIterable, Identifiable {
    /// A heartbeat traced across the wing, one beat every 1.25 seconds.
    case beat
    /// The turn's elapsed time next to a dot that breathes with the clock.
    case timer
    /// Three dots breathing in sequence.
    case dots

    var id: String { rawValue }

    var title: String {
        switch self {
        case .beat: return "心跳"
        case .timer: return "计时"
        case .dots: return "呼吸点"
        }
    }

    /// One line under the picker, so the choice explains itself without a preview.
    var detail: String {
        switch self {
        case .beat:
            return "一条每秒走一格的心电轨迹，越靠右越新——像监视器上的脉搏，不用转圈也能看出它还活着。"
        case .timer:
            return "右翼显示本次任务已用时间，只用一个呼吸的点表示仍在运行。"
        case .dots:
            return "三个点依次呼吸，最容易读成「正在书写」。"
        }
    }
}
