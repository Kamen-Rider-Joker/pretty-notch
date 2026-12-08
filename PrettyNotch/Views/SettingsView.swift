import SwiftUI

/// Native settings surface. It follows the system appearance and uses standard
/// controls for toggles and pickers; only the icon chooser is custom.
struct SettingsView: View {
    @ObservedObject var model: AppModel

    /// The settings window is fixed at 840 × 700 pt. These three row heights
    /// let both columns share the same card top and bottom edges.
    private enum Metrics {
        static let rowSpacing: CGFloat = 16
        static let columnSpacing: CGFloat = 16
        static let firstRowHeight: CGFloat = 260
        static let secondRowHeight: CGFloat = 123
        static let thirdRowHeight: CGFloat = 142
    }

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header

                VStack(spacing: Metrics.rowSpacing) {
                    settingsRow(height: Metrics.firstRowHeight) {
                        behaviorSection
                    } right: {
                        iconSection
                    }

                    settingsRow(height: Metrics.secondRowHeight) {
                        musicSection
                    } right: {
                        lyricsSection
                    }

                    settingsRow(height: Metrics.thirdRowHeight) {
                        performanceSection
                    } right: {
                        aboutSection
                    }
                }
            }
            .padding(22)
            .frame(width: 840, height: 700, alignment: .top)
        }
        .scrollIndicators(.hidden)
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
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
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
            subtitle: "面板在鼠标离开后自动收起，也可以固定常驻。"
        ) {
            VStack(spacing: 12) {
                toggleRow(
                    title: "悬停刘海自动展开",
                    detail: "将指针移到屏幕顶部中央即可展开。",
                    isOn: $model.hoverToExpand
                )

                Divider()

                toggleRow(
                    title: "固定展开",
                    detail: "保持面板可见，直到手动收起。",
                    isOn: $model.isPinned
                )

                Divider()

                toggleRow(
                    title: "菜单栏拥挤时隐藏",
                    detail: "空间不足时只保留原生刘海（需辅助功能）。",
                    isOn: $model.hideWhenMenuBarCrowded
                )

                if model.hideWhenMenuBarCrowded && !model.accessibilityGranted {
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
            }
        }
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

    private var lyricsSection: some View {
        settingsSection(
            title: "歌词",
            subtitle: "按歌名/歌手在线匹配同步歌词。"
        ) {
            toggleRow(
                title: "显示歌词",
                detail: "仅发送歌名和歌手到在线歌词服务。",
                isOn: $model.showLyrics
            )
        }
    }

    private var iconSection: some View {
        settingsSection(
            title: "菜单栏图标",
            subtitle: "20 款原生 SF Symbols，选择会立即应用。"
        ) {
            VStack(alignment: .leading, spacing: 10) {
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
            }
        }
    }

    private var performanceSection: some View {
        settingsSection(
            title: "性能",
            subtitle: "采样在后台队列完成，收起时仅保留刘海迷你波形。"
        ) {
            VStack(alignment: .leading, spacing: 10) {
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
                        model.refreshRate = .balanced
                        model.isPinned = false
                        model.hideWhenMenuBarCrowded = true
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                }
            }
        }
    }

    // MARK: - Building blocks

    private func settingsRow<Left: View, Right: View>(
        height: CGFloat,
        @ViewBuilder left: () -> Left,
        @ViewBuilder right: () -> Right
    ) -> some View {
        HStack(alignment: .top, spacing: Metrics.columnSpacing) {
            left().frame(maxWidth: .infinity)
            right().frame(maxWidth: .infinity)
        }
        .frame(height: height)
    }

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
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.7)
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
