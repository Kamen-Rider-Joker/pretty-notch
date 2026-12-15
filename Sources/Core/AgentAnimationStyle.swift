import Foundation

/// How the right wing shows a running turn while the agent is working.
///
/// Three faces that do not share a shape: a random pulse drawn as a line, a tiny
/// radar scope, and a small grid of pixels. The settings picker and the wing
/// read the same value.
enum AgentAnimationStyle: String, CaseIterable, Identifiable {
    /// A random heartbeat: a line whose rhythm and spikes never repeat.
    case beat
    /// A radar scope: rings, a sweeping beam and echoes.
    case radar
    /// A ten-by-four grid of pixels crossed by a diagonal wave.
    case matrix

    var id: String { rawValue }

    var title: String {
        switch self {
        case .beat: return "心跳"
        case .radar: return "雷达"
        case .matrix: return "矩阵"
        }
    }

    /// One line under the picker, so the choice explains itself without a preview.
    var detail: String {
        switch self {
        case .beat:
            return "随机的心电轨迹：节拍有快有慢，波峰有高有低，看久了也找不到循环。"
        case .radar:
            return "一圈刻度与十字线，一道光弧扫过，几点回波依次亮起。"
        case .matrix:
            return "十列四行的像素格：一道亮带斜着扫过，偶尔有格子自己闪一下。"
        }
    }
}
