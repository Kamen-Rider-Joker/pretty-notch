import SwiftUI

/// The full island surface revealed on hover.
struct ExpandedPanelView: View {
    @ObservedObject var model: AppModel

    private var layout: NotchLayout { model.layout }

    private var contentSize: CGSize {
        layout.expandedVisibleSize(showingNowPlaying: model.track != nil)
    }

    private var cpuDetail: String {
        "\(model.hardware.cpuCoreCount) 核"
    }

    private var gpuDetail: String {
        if let cores = model.hardware.gpuCoreCount {
            return "\(cores) 核"
        }
        return model.metrics.gpuUsage == nil ? "不可用" : "图形"
    }

    private var memoryDetail: String {
        "\(model.metrics.memoryUsedShortText) / \(model.metrics.memoryTotalShortText)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(
                height: layout.notchHeight + (model.track != nil ? 40 : 20)
            )

            header
                .frame(height: 26)

            Color.clear.frame(height: 8)

            metrics
                .frame(height: 94)

            Color.clear.frame(height: 12)

            if model.track != nil {
                nowPlayingHeader
                    .frame(height: 18)

                Color.clear.frame(height: 6)

                NowPlayingView(model: model)
                    .frame(height: 124)
            }

            Spacer(minLength: 0)

            footer
                .frame(height: 14)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 8)
        .frame(
            width: contentSize.width,
            height: contentSize.height,
            alignment: .topLeading
        )
        .accessibilityElement(children: .contain)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(Theme.mint.opacity(0.18))
                    .frame(width: 14, height: 14)
                Circle()
                    .fill(Theme.mint)
                    .frame(width: 4.5, height: 4.5)
            }

            Text("系统状态")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.primaryText)

            Text(model.refreshSummary)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.tertiaryText)

            Spacer(minLength: 8)

            SymbolButton(
                systemName: model.isPinned ? "pin.fill" : "pin",
                label: model.isPinned ? "取消固定" : "固定展开",
                isActive: model.isPinned
            ) {
                model.isPinned.toggle()
            }

            SymbolButton(systemName: "gearshape.fill", label: "打开设置") {
                model.onOpenSettings?()
            }

            SymbolButton(systemName: "chevron.up", label: "收起面板") {
                model.isPinned = false
                model.onCollapseRequested?()
            }
        }
    }

    // MARK: - Metrics

    private var metrics: some View {
        HStack(spacing: 10) {
            MetricCard(
                kind: .cpu,
                value: model.metrics.cpuUsage,
                detail: cpuDetail,
                history: model.cpuHistory
            )
            MetricCard(
                kind: .gpu,
                value: model.metrics.gpuUsage,
                detail: gpuDetail,
                history: model.gpuHistory
            )
            MetricCard(
                kind: .memory,
                value: model.metrics.memoryUsage,
                detail: memoryDetail,
                history: model.memoryHistory
            )
        }
    }

    // MARK: - Now playing

    private var nowPlayingHeader: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Theme.rose)
                .frame(width: 4, height: 4)
            Text("正在播放")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)

            if let track = model.track {
                Text(track.isPlaying ? "播放中" : "已暂停")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(track.isPlaying ? Theme.mint : Theme.tertiaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(
                            track.isPlaying
                                ? Theme.mint.opacity(0.10)
                                : Color.white.opacity(0.05)
                        )
                    )
            }

            Spacer(minLength: 4)

            if let track = model.track {
                Text(track.sourceName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Text(model.hardwareSummary)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Circle()
                    .fill(menuBarStatus.color)
                    .frame(width: 4, height: 4)

                Text(menuBarStatus.text)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(menuBarStatus.warning ? Theme.peach : Theme.tertiaryText)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("菜单栏保护")
            .accessibilityValue(menuBarStatus.text)
        }
    }

    private var menuBarStatus: (text: String, color: Color, warning: Bool) {
        if !model.hideWhenMenuBarCrowded {
            return ("菜单栏保护：关", Theme.tertiaryText, false)
        }
        if !model.accessibilityGranted {
            return ("菜单栏保护：待授权", Theme.peach, true)
        }
        if model.isMenuBarCrowded {
            return ("菜单栏保护：拥挤", Theme.peach, true)
        }
        return ("菜单栏保护：开", Theme.mint, false)
    }
}
