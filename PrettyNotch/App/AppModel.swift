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
    @Published var isExpanded = false
    @Published var isPinned = false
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
        static let refreshRate = "refreshRate"
        static let hideWhenMenuBarCrowded = "hideWhenMenuBarCrowded"
        static let showLyrics = "showLyrics"
        static let waveformStyle = "waveformStyle"
    }

    init() {
        let savedIcon = MenuBarIcon(rawValue: defaults.string(forKey: Keys.menuBarIcon) ?? "")
        menuBarIcon = savedIcon ?? .waveform
        hoverToExpand = defaults.object(forKey: Keys.hoverToExpand) as? Bool ?? true
        refreshRate = RefreshRate(rawValue: defaults.integer(forKey: Keys.refreshRate)) ?? .balanced
        hideWhenMenuBarCrowded = defaults.object(forKey: Keys.hideWhenMenuBarCrowded) as? Bool ?? true
        showLyrics = defaults.object(forKey: Keys.showLyrics) as? Bool ?? true
        waveformStyle = WaveformStyle(rawValue: defaults.string(forKey: Keys.waveformStyle) ?? "") ?? .bars
        layout = NotchLayout.current()
        metrics = SystemMetrics.placeholder(memoryTotalBytes: hardware.memoryBytes)
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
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
