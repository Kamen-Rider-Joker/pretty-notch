import SwiftUI

/// The optional second row on the right of the island. The first row is always
/// memory, mirroring CPU/GPU on the left; this is the reading you pair with it.
/// While a track is playing both rows give way to the waveform, so there is no
/// "now playing" choice to make here.
/// How the expanded cards draw a reading: a trend line or a fill ring.
enum MetricChartStyle: String, CaseIterable, Identifiable {
    case line
    case ring

    var id: String { rawValue }

    var title: String {
        switch self {
        case .line: return "折线"
        case .ring: return "环形"
        }
    }
}

enum WingContent: String, CaseIterable, Identifiable {
    case download
    case inputMethod
    case clock
    case network

    var id: String { rawValue }

    var title: String {
        switch self {
        case .download: return "下载速度"
        case .inputMethod: return "输入法"
        case .clock: return "时钟"
        case .network: return "局域网 IP"
        }
    }
}
