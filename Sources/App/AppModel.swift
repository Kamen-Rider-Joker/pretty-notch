import AppKit
import ApplicationServices
import Combine

/// User-selectable sampling cadence.
///
/// Slower intervals reduce wake-ups and IOKit traffic. Two seconds is the default
/// because it feels live without making the utility noticeable in Activity Monitor.
enum RefreshRate: Int, CaseIterable, Identifiable {
    case fast = 1
    case balanced = 2
    case efficient = 3
    case battery = 5

    var id: Int { rawValue }
    var seconds: TimeInterval { TimeInterval(rawValue) }

    var title: String {
        switch self {
        case .fast: return "1 秒"
        case .balanced: return "2 秒"
        case .efficient: return "3 秒"
        case .battery: return "5 秒"
        }
    }

    var detail: String {
        switch self {
        case .fast: return "实时"
        case .balanced: return "推荐"
        case .efficient: return "省电"
        case .battery: return "极省"
        }
    }
}

/// How long the pointer must rest over the collapsed island before it expands.
///
/// Without a dwell the panel opens the instant the cursor grazes the top edge,
/// which fires constantly while reaching for menu bar items. A few hundred
/// milliseconds is enough to tell "aiming at the notch" from "passing through".
enum HoverDelay: Double, CaseIterable, Identifiable {
    case instant = 0
    case quick = 0.15
    case balanced = 0.3
    case calm = 0.45
    case slow = 0.65

    var id: Double { rawValue }
    var seconds: TimeInterval { rawValue }

    var title: String {
        switch self {
        case .instant: return "0 秒"
        case .quick: return "0.15 秒"
        case .balanced: return "0.3 秒"
        case .calm: return "0.45 秒"
        case .slow: return "0.65 秒"
        }
    }
}

/// Single source of truth for everything the SwiftUI surface renders.
///
/// Mutations happen on the main actor only. Sampling itself runs on a background
/// queue inside SystemMonitor; this object receives already-coalesced snapshots.
@MainActor
final class AppModel: ObservableObject {
    // MARK: - Persisted preferences

    @Published var menuBarIcon: MenuBarIcon {
        didSet {
            guard oldValue != menuBarIcon else { return }
            defaults.set(menuBarIcon.rawValue, forKey: Keys.menuBarIcon)
        }
    }

    @Published var hoverToExpand: Bool {
        didSet {
            defaults.set(hoverToExpand, forKey: Keys.hoverToExpand)
        }
    }

    @Published var primaryWingContent: WingContent {
        didSet {
            guard oldValue != primaryWingContent else { return }
            defaults.set(primaryWingContent.rawValue, forKey: Keys.primaryWingContent)
        }
    }

    @Published var hoverDelay: HoverDelay {
        didSet {
            guard oldValue != hoverDelay else { return }
            defaults.set(hoverDelay.rawValue, forKey: Keys.hoverDelay)
        }
    }

    @Published var refreshRate: RefreshRate {
        didSet {
            guard oldValue != refreshRate else { return }
            defaults.set(refreshRate.rawValue, forKey: Keys.refreshRate)
        }
    }

    @Published var hideWhenMenuBarCrowded: Bool {
        didSet {
            guard oldValue != hideWhenMenuBarCrowded else { return }
            defaults.set(hideWhenMenuBarCrowded, forKey: Keys.hideWhenMenuBarCrowded)
            onMenuBarAwarenessChanged?()
            if hideWhenMenuBarCrowded && !accessibilityGranted {
                onRequestAccessibility?()
            }
        }
    }

    @Published var showLyrics: Bool {
        didSet {
            guard oldValue != showLyrics else { return }
            defaults.set(showLyrics, forKey: Keys.showLyrics)
            onLyricsPreferenceChanged?()
        }
    }

    @Published var waveformStyle: WaveformStyle {
        didSet {
            guard oldValue != waveformStyle else { return }
            defaults.set(waveformStyle.rawValue, forKey: Keys.waveformStyle)
        }
    }

    @Published var metricChartStyle: MetricChartStyle {
        didSet {
            guard oldValue != metricChartStyle else { return }
            defaults.set(metricChartStyle.rawValue, forKey: Keys.metricChartStyle)
        }
    }

    /// Opt-in diagnostics log. Written to
    /// ~/Library/Logs/PrettyNotch/diagnostics.log and never uploaded; it exists
    /// only to explain a timing problem after the fact.
    @Published var diagnosticsLogging: Bool {
        didSet {
            guard oldValue != diagnosticsLogging else { return }
            defaults.set(diagnosticsLogging, forKey: Keys.diagnosticsLogging)
            Diagnostics.setEnabled(diagnosticsLogging)
        }
    }

    // MARK: - Observable state

    @Published private(set) var metrics: SystemMetrics
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var gpuHistory: [Double] = []
    @Published private(set) var memoryHistory: [Double] = []
    @Published private(set) var track: NowPlayingTrack?
    @Published private(set) var inputMethod: InputMethod?
    @Published private(set) var lyrics: SyncedLyrics?
    @Published private(set) var musicAvailable = true
    @Published private(set) var musicPermissionDenied = false
    @Published private(set) var accessibilityGranted = AXIsProcessTrusted()
    @Published private(set) var isMenuBarCrowded = false
    @Published private(set) var reduceMotion: Bool
    @Published private(set) var reduceTransparency: Bool
    @Published var isExpanded = false
    /// The track shown in the transient "new song" tab under the notch.
    @Published private(set) var peekingTrack: NowPlayingTrack?
    @Published var layout: NotchLayout

    // MARK: - Dependencies

    let hardware = HardwareInfo.current()

    // MARK: - Action hooks

    var onOpenSettings: (() -> Void)?
    var onCollapseRequested: (() -> Void)?
    var onPlayPause: (() -> Void)?
    var onNextTrack: (() -> Void)?
    var onPreviousTrack: (() -> Void)?
    var onRetryMusicAccess: (() -> Void)?
    var onMenuBarAwarenessChanged: (() -> Void)?
    var onRequestAccessibility: (() -> Void)?
    var onOpenAccessibilitySettings: (() -> Void)?
    var onLyricsPreferenceChanged: (() -> Void)?

    // MARK: - Private

    private let defaults = UserDefaults.standard
    private var accessibilityObserver: NSObjectProtocol?

    private enum Keys {
        static let menuBarIcon = "menuBarIcon"
        static let hoverToExpand = "hoverToExpand"
        static let hoverDelay = "hoverDelay"
        static let primaryWingContent = "primaryWingContent"
        static let refreshRate = "refreshRate"
        static let hideWhenMenuBarCrowded = "hideWhenMenuBarCrowded"
        static let showLyrics = "showLyrics"
        static let waveformStyle = "waveformStyle"
        static let metricChartStyle = "metricChartStyle"
        static let diagnosticsLogging = "diagnosticsLogging"
    }

    init() {
        let savedIcon = MenuBarIcon(rawValue: defaults.string(forKey: Keys.menuBarIcon) ?? "")
        menuBarIcon = savedIcon ?? .waveform
        hoverToExpand = defaults.object(forKey: Keys.hoverToExpand) as? Bool ?? true
        hoverDelay = HoverDelay(rawValue: defaults.object(forKey: Keys.hoverDelay) as? Double ?? -1) ?? .balanced
        // "memory" is now the fixed first row on the right; older values map to the
        // speed reading that replaces it as the selectable second row.
        let storedWing = defaults.string(forKey: Keys.primaryWingContent) ?? ""
        primaryWingContent = WingContent(rawValue: storedWing) ?? .download
        refreshRate = RefreshRate(rawValue: defaults.integer(forKey: Keys.refreshRate)) ?? .balanced
        hideWhenMenuBarCrowded = defaults.object(forKey: Keys.hideWhenMenuBarCrowded) as? Bool ?? true
        showLyrics = defaults.object(forKey: Keys.showLyrics) as? Bool ?? true
        waveformStyle = WaveformStyle(rawValue: defaults.string(forKey: Keys.waveformStyle) ?? "") ?? .bars
        metricChartStyle =
            MetricChartStyle(rawValue: defaults.string(forKey: Keys.metricChartStyle) ?? "") ?? .line
        diagnosticsLogging = defaults.bool(forKey: Keys.diagnosticsLogging)
        layout = NotchLayout.current()
        metrics = SystemMetrics.placeholder(memoryTotalBytes: hardware.memoryBytes)
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self?.reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            }
        }
    }

    deinit {
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
        }
    }

    // MARK: - Updates

    func apply(_ sample: SystemMetrics) {
        metrics = sample
        append(sample.cpuUsage, to: &cpuHistory)
        append(sample.gpuUsage, to: &gpuHistory)
        append(sample.memoryUsage, to: &memoryHistory)
    }

    func updateNowPlaying(_ track: NowPlayingTrack?) {
        self.track = track
    }

    /// Shows the transient "new song" tab under the notch.
    func beginPeek(_ track: NowPlayingTrack) {
        peekingTrack = track
    }

    func endPeek() {
        peekingTrack = nil
    }

    func updateInputMethod(_ method: InputMethod?) {
        inputMethod = method
    }

    func updateLyrics(_ lyrics: SyncedLyrics?) {
        self.lyrics = lyrics
    }

    func updateMusicAvailability(_ isAvailable: Bool) {
        musicAvailable = isAvailable
    }

    func updateMusicPermissionDenied(_ isDenied: Bool) {
        musicPermissionDenied = isDenied
    }

    func updateAccessibilityGranted(_ isGranted: Bool) {
        accessibilityGranted = isGranted
    }

    func updateMenuBarCrowding(_ isCrowded: Bool) {
        isMenuBarCrowded = isCrowded
    }

    func updateLayout(_ newLayout: NotchLayout) {
        guard newLayout != layout else { return }
        layout = newLayout
    }

    /// Keeps the most recent 32 samples, enough for a legible trend line at 2 s cadence.
    private func append(_ value: Double?, to history: inout [Double]) {
        let resolved = value ?? history.last ?? 0
        history.append(min(max(resolved, 0), 100))
        if history.count > 32 {
            history.removeFirst(history.count - 32)
        }
    }

    // MARK: - Derived values

    var hardwareSummary: String {
        let memory = ByteCountFormatter.string(fromByteCount: Int64(hardware.memoryBytes), countStyle: .memory)
        return "\(hardware.chipName) · \(memory) 统一内存"
    }

    var refreshSummary: String {
        "每 \(refreshRate.rawValue) 秒刷新"
    }
}
