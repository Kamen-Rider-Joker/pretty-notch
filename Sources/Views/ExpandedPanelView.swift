import AppKit
import SwiftUI

/// The full island surface revealed on hover.
struct ExpandedPanelView: View {
    @ObservedObject var model: AppModel
    var layoutOverride: NotchLayout? = nil

    @State private var didCopyAddress = false
    @State private var isHoveringAddress = false
    @State private var copyFeedbackToken = 0

    private var layout: NotchLayout { layoutOverride ?? model.layout }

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
            // The notch already occupies the top centre; 20 pt under its lower
            // edge is enough breathing room and keeps the header from floating
            // in an empty band.
            Color.clear.frame(height: layout.notchHeight + 20)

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

            SymbolButton(systemName: "gearshape.fill", label: "打开设置") {
                model.onOpenSettings?()
            }

            SymbolButton(systemName: "chevron.up", label: "收起面板") {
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
                history: model.cpuHistory,
                chartStyle: model.metricChartStyle
            )
            MetricCard(
                kind: .gpu,
                value: model.metrics.gpuUsage,
                detail: gpuDetail,
                history: model.gpuHistory,
                chartStyle: model.metricChartStyle
            )
            MetricCard(
                kind: .memory,
                value: model.metrics.memoryUsage,
                detail: memoryDetail,
                history: model.memoryHistory,
                chartStyle: model.metricChartStyle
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

            menuBarBadge

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1, height: 8)

            addressBadge
        }
    }

    private var menuBarBadge: some View {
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

    /// The address of the interface other machines on the LAN would reach, kept in
    /// the corner where it is easy to read out. One click copies it.
    private var addressBadge: some View {
        Button(action: copyLocalAddress) {
            HStack(spacing: 5) {
                Image(systemName: addressSymbolName)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(didCopyAddress ? Theme.mint : Theme.tertiaryText)
                    .frame(width: 10)

                Text(addressText)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(
                        isHoveringAddress && addressAvailable
                            ? Theme.secondaryText
                            : Theme.tertiaryText
                    )
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!addressAvailable)
        .onHover { isHoveringAddress = $0 }
        .help(addressHelp)
        .accessibilityLabel("本机 IP 地址")
        .accessibilityValue(model.metrics.localNetwork?.ipv4 ?? "未连接")
        .accessibilityHint(addressAvailable ? "复制到剪贴板" : "未连接到局域网")
        .task(id: copyFeedbackToken) {
            guard copyFeedbackToken > 0 else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            didCopyAddress = false
        }
    }

    private var addressAvailable: Bool {
        model.metrics.localNetwork != nil
    }

    private var addressSymbolName: String {
        if didCopyAddress { return "checkmark" }
        return addressAvailable ? "network" : "network.slash"
    }

    private var addressText: String {
        guard let address = model.metrics.localNetwork?.ipv4 else { return "IP 未连接" }
        return "IP \(address)"
    }

    private var addressHelp: String {
        guard let network = model.metrics.localNetwork else {
            return "未连接到局域网"
        }
        return "\(network.interfaceName) · 点击复制 IP 地址"
    }

    private func copyLocalAddress() {
        guard let address = model.metrics.localNetwork?.ipv4 else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(address, forType: .string)
        copyFeedbackToken += 1
        didCopyAddress = true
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
