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

    /// Announces local AI turns and keeps their badge in the collapsed wing.
    /// Off means the monitor stops watching entirely, not just the announcement.
    @Published var showAgentActivity: Bool {
        didSet {
            guard oldValue != showAgentActivity else { return }
            defaults.set(showAgentActivity, forKey: Keys.showAgentActivity)
        }
    }

    /// How the right wing draws a running turn. The settings preview and the
    /// notch read the same value, so what is picked there is what shows up.
    @Published var agentAnimationStyle: AgentAnimationStyle {
        didSet {
            guard oldValue != agentAnimationStyle else { return }
            defaults.set(agentAnimationStyle.rawValue, forKey: Keys.agentAnimationStyle)
        }
    }

    /// The tools allowed to take over the wings. Switching one off drops its
    /// running turns immediately; switching all of them off stops the monitor.
    @Published var enabledAgentKinds: Set<AgentKind> {
        didSet {
            guard oldValue != enabledAgentKinds else { return }
            defaults.set(enabledAgentKinds.map(\.rawValue).sorted(), forKey: Keys.enabledAgentKinds)
            applyAgentFilter(announceCompletion: false)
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
    @Published private(set) var agentActivities: [AgentActivity] = []
    /// Which running turn, or the playing track, the wings are showing. Turns and
    /// the track share one reel, so a single turn with no music never moves.
    @Published private(set) var agentCycleIndex = 0
    /// The tool that just finished. Kept for a moment so the wing can show a
    /// check instead of snapping straight back to the numbers.
    @Published private(set) var completedAgent: AgentActivity?
    @Published private(set) var musicAvailable = true
    @Published private(set) var musicPermissionDenied = false
    @Published private(set) var accessibilityGranted = AXIsProcessTrusted()
    @Published private(set) var isMenuBarCrowded = false
    @Published private(set) var reduceMotion: Bool
    @Published private(set) var reduceTransparency: Bool
    @Published var isExpanded = false
    /// The track shown in the transient "new song" tab under the notch.
    @Published private(set) var peekingTrack: NowPlayingTrack?
    /// The turn shown in the transient tab when an AI tool starts working.
    @Published private(set) var peekingAgent: AgentActivity?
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
    private var agentCycleTask: Task<Void, Never>?
    private var completionTask: Task<Void, Never>?
    private var lastActiveAgent: AgentActivity?
    /// Every turn the monitor reports, before the tool filter is applied.
    private var rawAgentActivities: [AgentActivity] = []

    private enum Keys {
        static let menuBarIcon = "menuBarIcon"
        static let hoverToExpand = "hoverToExpand"
        static let hoverDelay = "hoverDelay"
        static let primaryWingContent = "primaryWingContent"
        static let refreshRate = "refreshRate"
        static let hideWhenMenuBarCrowded = "hideWhenMenuBarCrowded"
        static let showLyrics = "showLyrics"
        static let showAgentActivity = "showAgentActivity"
        static let agentAnimationStyle = "agentAnimationStyle"
        static let enabledAgentKinds = "enabledAgentKinds"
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
        showAgentActivity = defaults.object(forKey: Keys.showAgentActivity) as? Bool ?? true
        agentAnimationStyle =
            AgentAnimationStyle(rawValue: defaults.string(forKey: Keys.agentAnimationStyle) ?? "")
            ?? .beat
        let savedKinds = defaults.stringArray(forKey: Keys.enabledAgentKinds)
        enabledAgentKinds = Set(
            (savedKinds ?? AgentKind.monitored.map(\.rawValue))
                .compactMap(AgentKind.init(rawValue:))
                .filter(AgentKind.monitored.contains)
        )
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
        agentCycleTask?.cancel()
        completionTask?.cancel()
    }

    // MARK: - Updates

    func apply(_ sample: SystemMetrics) {
        metrics = sample
        append(sample.cpuUsage, to: &cpuHistory)
        append(sample.gpuUsage, to: &gpuHistory)
        append(sample.memoryUsage, to: &memoryHistory)
    }

    func updateNowPlaying(_ track: NowPlayingTrack?) {
        let hadTrack = self.track != nil
        self.track = track
        guard hadTrack != (track != nil) else { return }

        restartAgentCycle()
        // Taking the slot as soon as a track starts means pressing play gets an
        // answer even with several tools running; the next tick hands over.
        if track != nil { agentCycleIndex = agentActivities.count }
    }

    /// Shows the transient "new song" tab under the notch.
    func beginPeek(_ track: NowPlayingTrack) {
        peekingAgent = nil
        peekingTrack = track
    }

    func endPeek() {
        peekingTrack = nil
        peekingAgent = nil
    }

    func beginAgentPeek(_ agent: AgentActivity) {
        peekingTrack = nil
        peekingAgent = agent
    }

    func updateAgentActivities(_ activities: [AgentActivity]) {
        rawAgentActivities = activities
        applyAgentFilter(announceCompletion: true)
    }

    /// Hides turns from tools the user switched off. `announceCompletion` is false
    /// when the filter itself changed: turning a tool off is not a finished task,
    /// so it must not leave a check blinking in the wing.
    private func applyAgentFilter(announceCompletion: Bool) {
        let visible = rawAgentActivities.filter { enabledAgentKinds.contains($0.kind) }
        if !agentActivities.isEmpty, let current = displayedAgent {
            lastActiveAgent = current
        }
        let wasRunning = !agentActivities.isEmpty
        agentActivities = visible

        if visible.isEmpty {
            if wasRunning, announceCompletion, showAgentActivity, !enabledAgentKinds.isEmpty,
                let finished = lastActiveAgent
            {
                showCompletion(finished)
            }
        } else {
            completionTask?.cancel()
            completionTask = nil
            completedAgent = nil
            lastActiveAgent = visible.first
        }

        // The check for the previous task may belong to a tool that was just
        // switched off; drop it instead of showing it for another 2.6 s.
        if let completed = completedAgent, !enabledAgentKinds.contains(completed.kind) {
            completionTask?.cancel()
            completionTask = nil
            completedAgent = nil
        }
        restartAgentCycle()
    }

    func toggleAgentKind(_ kind: AgentKind) {
        if enabledAgentKinds.contains(kind) {
            enabledAgentKinds.remove(kind)
        } else {
            enabledAgentKinds.insert(kind)
        }
    }

    /// Holds the finished tool for 2.6 s: long enough to read a check, short
    /// enough that the strip never feels stuck on an old task.
    private func showCompletion(_ agent: AgentActivity) {
        completionTask?.cancel()
        completedAgent = agent
        completionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard let self, !Task.isCancelled else { return }
            self.completedAgent = nil
        }
    }

    /// Slots on the wing reel: every running turn, plus the playing track.
    private var cycleSlotCount: Int {
        agentActivities.count + (track == nil ? 0 : 1)
    }

    /// True while the reel is on the track, so the wings show the cover and the
    /// waveform instead of the current tool.
    var showsTrackInCycle: Bool {
        track != nil && !agentActivities.isEmpty && agentCycleIndex >= agentActivities.count
    }

    /// The turn the right wing speaks for. With several tools running it cycles
    /// every five seconds, which is enough to show that more than one is working
    /// without turning the strip into a log. Nil while the track holds the reel.
    var displayedAgent: AgentActivity? {
        guard agentCycleIndex < agentActivities.count else { return nil }
        return agentActivities[agentCycleIndex]
    }

    private func restartAgentCycle() {
        agentCycleTask?.cancel()
        agentCycleTask = nil
        agentCycleIndex = 0
        guard cycleSlotCount > 1 else { return }

        agentCycleTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled, self.cycleSlotCount > 1 else { return }
                self.agentCycleIndex = (self.agentCycleIndex + 1) % self.cycleSlotCount
                #if DEBUG
                if CommandLine.arguments.contains("--log-agents") {
                    print("AGENT_CYCLE \(self.agentCycleIndex)/\(self.cycleSlotCount)")
                }
                #endif
            }
        }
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

    /// The turn the collapsed wing speaks for: the oldest running one, so the
    /// badge does not flicker between tools when two of them are busy.
    var primaryAgent: AgentActivity? {
        agentActivities.min { $0.startedAt < $1.startedAt }
    }

    var isAgentWorking: Bool {
        showAgentActivity && !agentActivities.isEmpty
    }

    /// Whether the wings can show anything at all. Used to keep the file watcher
    /// stopped instead of scanning for a tool the user has hidden.
    var shouldMonitorAgents: Bool {
        showAgentActivity && !enabledAgentKinds.isEmpty
    }
}
