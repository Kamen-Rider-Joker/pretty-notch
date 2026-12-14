import SwiftUI

/// Native settings surface. It follows the system appearance and uses standard
/// controls for toggles and pickers; only the icon chooser is custom.
struct SettingsView: View {
    @ObservedObject var model: AppModel

    /// Reports the laid-out content height so the window can size itself instead
    /// of clipping the last row or scrolling for no reason.
    var onContentHeightChange: ((CGFloat) -> Void)?

    /// Cards are laid out in two columns and each one is only as tall as its
    /// content. Hard-coded heights used to clip the header as soon as a row grew.
    private enum Metrics {
        static let columnSpacing: CGFloat = 16
        static let rowSpacing: CGFloat = 16
        static let contentWidth: CGFloat = 840
    }

    /// Opaque card surface. `controlBackgroundColor` turns vibrant inside a
    /// material-backed window and lets the desktop bleed through the cards, so
    /// the surface is pinned to an explicit neutral that still follows the
    /// light/dark appearance.
    private var cardSurface: Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return isDark
                    ? NSColor(srgbRed: 0.129, green: 0.129, blue: 0.141, alpha: 1)
                    : NSColor(srgbRed: 0.988, green: 0.988, blue: 0.996, alpha: 1)
            }
        )
    }

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                // Rows rather than two independent columns. Each pair now shares
                // one height, so every card edge lines up with its neighbour
                // instead of drifting down the window. The pairs are chosen by
                // natural height — tall with tall, medium with medium, short with
                // short — so the stretched card borrows a few points, not a dead
                // band.
                Grid(
                    alignment: .topLeading,
                    horizontalSpacing: Metrics.columnSpacing,
                    verticalSpacing: Metrics.rowSpacing
                ) {
                    GridRow {
                        behaviorSection
                        menuBarSection
                    }
                    GridRow {
                        aiSection
                        musicSection
                    }
                    GridRow {
                        performanceSection
                        VStack(spacing: Metrics.rowSpacing) {
                            diagnosticsSection
                            aboutSection
                        }
                    }
                }
            }
            .padding(22)
            .frame(width: Metrics.contentWidth, alignment: .top)
            // Hug the content instead of the viewport. Without this the stack
            // fills the scroll view, the GeometryReader below reports the viewport
            // height rather than the content height, and the window keeps growing
            // until it settles with a band of empty space under the last row.
            .fixedSize(horizontal: false, vertical: true)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height)
                }
            )
        }
        .onPreferenceChange(ContentHeightKey.self) { height in
            onContentHeightChange?(height)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 13) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text("Pretty Notch")
                    .font(.system(size: 22, weight: .semibold))
                Text("刘海屏系统状态与音乐伴侣")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("v\(version)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
    }

    // MARK: - Sections

    private var behaviorSection: some View {
        settingsSection(
            title: "行为",
            subtitle: "悬停展开方式，以及展开面板里左右两翼显示什么。"
        ) {
            VStack(spacing: 12) {
                toggleRow(
                    title: "悬停刘海自动展开",
                    detail: "将指针移到屏幕顶部中央即可展开。",
                    isOn: $model.hoverToExpand
                )

                if model.hoverToExpand {
                    Divider()
                    hoverDelayRow
                }

                Divider()

                segmentedChoiceRow(
                    title: "右翼下行",
                    detail: "左翼为 CPU/GPU，右翼上行为内存；这里选下行的读数，播放歌曲时整块让位给波形。",
                    selection: $model.primaryWingContent,
                    values: WingContent.allCases.map { ($0.title, $0) }
                )
            }
        }
    }

    /// Everything that decides whether and how the wings speak for a local AI
    /// turn. The master switch sits in the card header, the way a macOS pane
    /// heads a feature, which leaves the three choices below it one glance apart.
    private var aiSection: some View {
        settingsSection(
            title: "AI 任务",
            subtitle: "开始执行时刘海下探提示一次；读取本机会话文件，不联网；多个任务每 3.5 秒轮换。",
            headerAccessory: AnyView(
                Toggle("显示 AI 任务状态", isOn: $model.showAgentActivity)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel(Text("显示 AI 任务状态"))
                    .help("关闭后停止读取本机会话，刘海完全回到系统读数")
            )
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Text(model.enabledAgentKinds.isEmpty ? "未选择工具" : "监控工具")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(
                            model.enabledAgentKinds.isEmpty ? Theme.peach : Color.secondary
                        )

                    Spacer(minLength: 8)

                    HStack(spacing: 6) {
                        ForEach(AgentKind.monitored) { kind in
                            AgentToolChip(
                                kind: kind,
                                isOn: model.enabledAgentKinds.contains(kind)
                            ) {
                                model.toggleAgentKind(kind)
                            }
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("进行中动效")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 12) {
                        Picker("进行中动效", selection: $model.agentAnimationStyle) {
                            ForEach(AgentAnimationStyle.allCases) { style in
                                Text(style.title).tag(style)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.small)
                        .fixedSize()

                        Spacer(minLength: 4)

                        AgentAnimationPreview(
                            style: model.agentAnimationStyle,
                            isAnimating: model.showAgentActivity && !model.reduceMotion
                        )
                    }
                }
            }
            .disabled(!model.showAgentActivity)
            .opacity(model.showAgentActivity ? 1 : 0.45)
        }
    }

    /// Dwell control for the hover gesture: the main knob against accidental
    /// expansion while the pointer crosses the menu bar.
    private var hoverDelayRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("悬停延迟")
                        .font(.system(size: 13, weight: .medium))
                    Text("指针需在刘海上停留这么久才展开；调高可减少误触。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 12)
            }

            Picker("悬停延迟", selection: $model.hoverDelay) {
                ForEach(HoverDelay.allCases) { delay in
                    Text(delay.title).tag(delay)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
    }

    private func segmentedChoiceRow<Value: Hashable & Identifiable>(
        title: String,
        detail: String,
        selection: Binding<Value>,
        values: [(String, Value)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Picker(title, selection: selection) {
                ForEach(values, id: \.1.id) { item in
                    Text(item.0).tag(item.1)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var musicSection: some View {
        settingsSection(
            title: "音乐",
            subtitle: "通过内置适配器读取；失败时回退到播放器自动化。",
            headerAccessory: AnyView(waveformStyleMenu)
        ) {
            VStack(spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(model.musicPermissionDenied ? Theme.peach : Theme.mint)
                                .frame(width: 5, height: 5)
                            Text(model.musicPermissionDenied ? "自动化权限未授予" : "自动读取系统 Now Playing")
                                .font(.system(size: 13, weight: .medium))
                        }
                        Text(
                            model.musicPermissionDenied
                                ? "前往 系统设置 › 隐私与安全性 › 自动化，允许 Pretty Notch 控制播放器。"
                                : "优先使用内置 MediaRemoteAdapter；适配器不可用时回退到 Music / Spotify / QuickTime 自动化。"
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 10)

                    Button("重新请求") {
                        model.onRetryMusicAccess?()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Divider()

                toggleRow(
                    title: "显示歌词",
                    detail: "仅发送歌名和歌手，在线匹配同步歌词。",
                    isOn: $model.showLyrics
                )
            }
        }
    }

    private var waveformStyleMenu: some View {
        HStack(spacing: 5) {
            Image(systemName: "waveform")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)

            Picker("波形样式", selection: $model.waveformStyle) {
                ForEach(WaveformStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
        }
        .help("选择波形样式")
    }

    /// Icons plus the crowding behaviour: both are menu-bar concerns, and
    /// pairing them keeps the tall left column filled instead of stretched.
    private var menuBarSection: some View {
        settingsSection(
            title: "菜单栏",
            subtitle: "20 款原生 SF Symbols，选择会立即应用。"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7),
                    spacing: 6
                ) {
                    ForEach(MenuBarIcon.allCases) { icon in
                        IconChoiceCell(
                            icon: icon,
                            isSelected: model.menuBarIcon == icon
                        ) {
                            model.menuBarIcon = icon
                        }
                    }

                    ResetIconCell {
                        model.menuBarIcon = .waveform
                    }
                }

                Divider()

                toggleRow(
                    title: "菜单栏拥挤时隐藏",
                    detail: "空间不足时只保留原生刘海（需辅助功能）。",
                    isOn: $model.hideWhenMenuBarCrowded
                )

                if model.hideWhenMenuBarCrowded && !model.accessibilityGranted {
                    accessibilityWarning
                }
            }
        }
    }

    private var accessibilityWarning: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(Theme.peach)
                .padding(.top, 1)

            Text("尚未授予辅助功能权限，此功能暂不生效。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            Button("系统设置") {
                model.onOpenAccessibilitySettings?()
            }
            .buttonStyle(.link)
            .font(.system(size: 11))
        }
    }

    /// Sampling cadence plus how the readings are drawn. Both are about the same
    /// numbers in the expanded panel, and keeping them together balances this row
    /// against 音乐.
    private var performanceSection: some View {
        settingsSection(
            title: "性能与读数",
            subtitle: "采样在后台队列完成，收起时仅保留刘海迷你波形。"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("刷新频率")
                        .font(.system(size: 13, weight: .medium))
                    Text("更长的间隔可以进一步降低功耗。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Picker("刷新频率", selection: $model.refreshRate) {
                    ForEach(RefreshRate.allCases) { rate in
                        Text(rate.title).tag(rate)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                Divider()

                segmentedChoiceRow(
                    title: "趋势图样式",
                    detail: "展开面板里 CPU / GPU / 内存 卡片的可视化方式：趋势折线，或按占用比例的环形。",
                    selection: $model.metricChartStyle,
                    values: MetricChartStyle.allCases.map { ($0.title, $0) }
                )
            }
        }
    }

    /// Troubleshooting only. Whether the compact bar shows depends on
    /// cross-process menu bar measurements, so a report like "it stayed collapsed
    /// on the new desktop" cannot be diagnosed without the numbers the app saw.
    private var diagnosticsSection: some View {
        settingsSection(
            title: "诊断",
            subtitle: "把刘海收放的判定过程写入本机日志，用于排查闪烁或收放不及时。"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                toggleRow(
                    title: "记录诊断日志",
                    detail: "仅写入本机文件，不会上传；关闭后立即停止写入。",
                    isOn: $model.diagnosticsLogging
                )

                if model.diagnosticsLogging {
                    Divider()

                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("日志位置")
                                .font(.system(size: 12, weight: .medium))
                            Text(
                                Diagnostics.fileURL.path.replacingOccurrences(
                                    of: NSHomeDirectory(),
                                    with: "~"
                                )
                            )
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        }

                        Spacer(minLength: 10)

                        Button("显示日志") {
                            Diagnostics.revealInFinder()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private var aboutSection: some View {
        settingsSection(
            title: "关于",
            subtitle: nil
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.mint)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("原生 SwiftUI · 无统计上报 · 歌词按需在线匹配")
                        Text("系统指标仅在本机处理；歌词匹配只发送歌名与歌手。")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 10)

                HStack {
                    Spacer()
                    Button("恢复默认设置") {
                        model.menuBarIcon = .waveform
                        model.hoverToExpand = true
                        model.hoverDelay = .balanced
                        model.refreshRate = .balanced
                        model.metricChartStyle = .line
                        model.hideWhenMenuBarCrowded = true
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                }
            }
        }
    }

    // MARK: - Building blocks

    private func settingsSection<Content: View>(
        title: String,
        subtitle: String?,
        headerAccessory: AnyView? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))

                    Spacer(minLength: 8)

                    if let headerAccessory {
                        headerAccessory
                    }
                }

                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.8)
        )
    }

    private func toggleRow(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}

private struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Window background

/// The settings window sits on a system material instead of an opaque fill, so
/// it picks up the current macOS window treatment and the desktop behind it.
///
/// This is a standard material, not Liquid Glass: glass belongs to the layer of
/// controls floating above content, while a settings card *is* content
/// (liquid-glass.md > Where the material belongs). Reduce Transparency falls
/// back to the opaque window color.
// MARK: - Icon choice

private struct IconChoiceCell: View {
    let icon: MenuBarIcon
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon.symbolName)
                    .font(.system(size: 18, weight: .regular))
                    .frame(height: 21)
                Text(icon.title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.12)
                            : Color.primary.opacity(isHovering ? 0.05 : 0)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        isSelected
                            ? Color.accentColor.opacity(0.7)
                            : Color(nsColor: .separatorColor).opacity(0.5),
                        lineWidth: isSelected ? 1.2 : 0.6
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(Text("\(icon.title)图标"))
        .accessibilityValue(Text(isSelected ? "已选择" : ""))
        .help(icon.title)
    }
}

/// The 21st cell in the icon grid. It restores the default waveform icon while
/// keeping the grid at exactly 7 × 3 cells, so every row stays aligned.
private struct ResetIconCell: View {
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 18, weight: .regular))
                    .frame(height: 21)
                Text("默认")
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(isHovering ? 0.05 : 0))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(Text("恢复默认图标"))
        .help("恢复默认图标")
    }
}

/// One tool the wings may speak for. Selected reads as a filled brand capsule so
/// the row answers "which of these are on" without a second label.
private struct AgentToolChip: View {
    let kind: AgentKind
    let isOn: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                AgentMark(kind: kind, size: 12, color: kind.adaptiveBrandColor)
                    .opacity(isOn ? 1 : 0.45)

                Text(kind.shortName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                Capsule().fill(
                    isOn
                        ? kind.adaptiveBrandColor.opacity(0.14)
                        : Color.primary.opacity(isHovering ? 0.08 : 0.045)
                )
            )
            .overlay(
                Capsule().stroke(
                    isOn
                        ? kind.adaptiveBrandColor.opacity(0.5)
                        : Color(nsColor: .separatorColor).opacity(0.55),
                    lineWidth: isOn ? 1 : 0.7
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(Text(kind.displayName))
        .accessibilityValue(Text(isOn ? "显示" : "隐藏"))
        .help(isOn ? "不再显示 \(kind.displayName) 的任务" : "显示 \(kind.displayName) 的任务")
    }
}

/// A miniature of the collapsed wings, so an animation can be judged before the
/// notch shows it: the same views, at the same scale relationship, on black.
private struct AgentAnimationPreview: View {
    let style: AgentAnimationStyle
    let isAnimating: Bool

    /// The previewed turn is DeepSeek's, the tool this project runs on.
    private let kind = AgentKind.dsh

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(kind.brandColor.opacity(0.16))
                    .frame(width: 22, height: 22)
                AgentMark(kind: kind, size: 13)
            }

            animation
        }
        .frame(width: 84, height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
        )
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var animation: some View {
        switch style {
        case .dots:
            AgentThinkingDotsView(color: NSColor(kind.brandColor), isAnimating: isAnimating)
                .frame(width: 30, height: 14)
        case .comet:
            AgentCometView(color: NSColor(kind.brandColor), isAnimating: isAnimating)
                .frame(width: 18, height: 18)
        case .wave:
            WaveformView(
                isPlaying: true,
                color: kind.brandColor,
                style: .bars,
                barCount: 5,
                animated: isAnimating
            )
            .frame(width: 28, height: 14)
        case .glow:
            AgentGlowView(color: NSColor(kind.brandColor), isAnimating: isAnimating)
                .frame(width: 22, height: 22)
        case .sonar:
            AgentSonarView(color: NSColor(kind.brandColor), isAnimating: isAnimating)
                .frame(width: 20, height: 20)
        case .nebula:
            AgentNebulaView(color: NSColor(kind.brandColor), isAnimating: isAnimating)
                .frame(width: 24, height: 24)
        case .rings:
            AgentRingsView(color: NSColor(kind.brandColor), isAnimating: isAnimating)
                .frame(width: 24, height: 24)
        case .plasma:
            AgentPlasmaView(color: NSColor(kind.brandColor), isAnimating: isAnimating)
                .frame(width: 24, height: 24)
        }
    }
}
