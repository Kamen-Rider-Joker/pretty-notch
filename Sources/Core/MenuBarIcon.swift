import Foundation

/// The twenty menu bar glyphs offered by the app.
///
/// SF Symbols are template-rendered by AppKit, so they automatically follow the
/// menu bar's light/dark appearance and accessibility contrast settings.
enum MenuBarIcon: String, CaseIterable, Identifiable {
    case waveform
    case musicNote = "music.note"
    case sparkles
    case bolt = "bolt.fill"
    case moon = "moon.stars.fill"
    case sun = "sun.max.fill"
    case cloud = "cloud.fill"
    case heart = "heart.fill"
    case leaf = "leaf.fill"
    case flame = "flame.fill"
    case drop = "drop.fill"
    case command
    case disc = "opticaldisc.fill"
    case radio = "radio.fill"
    case metronome = "metronome.fill"
    case dial = "dial.medium.fill"
    case airQuality = "aqi.medium"
    case aperture = "camera.aperture"
    case cpu
    case gauge = "gauge.with.dots.needle.50percent"

    var id: String { rawValue }
    var symbolName: String { rawValue }

    var title: String {
        switch self {
        case .waveform: return "声波"
        case .musicNote: return "音符"
        case .sparkles: return "星光"
        case .bolt: return "闪电"
        case .moon: return "月夜"
        case .sun: return "日光"
        case .cloud: return "云朵"
        case .heart: return "心形"
        case .leaf: return "叶子"
        case .flame: return "火焰"
        case .drop: return "水滴"
        case .command: return "命令键"
        case .disc: return "光盘"
        case .radio: return "电台"
        case .metronome: return "节拍器"
        case .dial: return "仪表"
        case .airQuality: return "空气"
        case .aperture: return "光圈"
        case .cpu: return "芯片"
        case .gauge: return "速度表"
        }
    }
}
