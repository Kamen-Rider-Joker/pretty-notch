import SwiftUI

/// Root SwiftUI surface hosted inside the floating AppKit panel.
///
/// The background and every control are clipped to the live island silhouette.
/// During the spring resize, the shape is recalculated from the window's real
/// size, producing one continuous rounded-island morph.
struct NotchRootView: View {
    @ObservedObject var model: AppModel

    private var contentAnimation: Animation? {
        model.reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.84)
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = model.layout
            let showingNowPlaying = model.track != nil
            let visibleHeight = max(0, proxy.size.height)
            let collapsedHeight = layout.collapsedWindowSize.height
            let expandedHeight = layout.expandedWindowSize(showingNowPlaying: showingNowPlaying).height
            let expansionProgress =
                expandedHeight > collapsedHeight
                ? min(max((visibleHeight - collapsedHeight) / (expandedHeight - collapsedHeight), 0), 1)
                : 1
            let radius =
                NotchLayout.collapsedCornerRadius
                + (30 - NotchLayout.collapsedCornerRadius) * expansionProgress
            let shoulder = seamRadius(for: proxy.size.width, layout: layout)
            let shape = NotchIslandShape(
                horizontalInset: 0,
                bottomInset: 0,
                cornerRadius: radius,
                topSeamRadius: shoulder
            )

            ZStack(alignment: .top) {
                background(shape: shape)
                content(proxy: proxy, layout: layout, shape: shape)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Background

    private func background(shape: NotchIslandShape) -> some View {
        shape.fill(Theme.panelBackground)
    }

    // MARK: - Content

    private func content(proxy: GeometryProxy, layout: NotchLayout, shape: NotchIslandShape) -> some View {
        let barHeight = max(layout.notchHeight, 34)
        let barWidth = max(0, proxy.size.width - seamRadius(for: proxy.size.width, layout: layout) * 2)
        let wingWidth = max(0, (proxy.size.width - layout.notchWidth) / 2)
        let statusOpacity = min(1, wingWidth / 36)
        let expandedContentSize = layout.expandedVisibleSize(
            showingNowPlaying: model.track != nil
        )

        return ZStack(alignment: .top) {
            NeckStatusBar(model: model, width: barWidth)
                .frame(width: barWidth, height: barHeight)
                .opacity(statusOpacity)
                .position(
                    x: proxy.size.width / 2,
                    y: barHeight / 2
                )

            if let track = model.peekingTrack, !model.isExpanded {
                peekBar(track, width: barWidth)
                    .frame(width: max(0, barWidth - 24), height: 30)
                    .position(
                        x: proxy.size.width / 2,
                        y: proxy.size.height - 19
                    )
                    .transition(.opacity)
            }

            if let agent = model.peekingAgent, !model.isExpanded {
                agentPeekBar(agent, width: barWidth)
                    .frame(width: max(0, barWidth - 24), height: 30)
                    .position(
                        x: proxy.size.width / 2,
                        y: proxy.size.height - 19
                    )
                    .transition(.opacity)
            }

            if model.isExpanded {
                ExpandedPanelView(model: model)
                    .frame(
                        width: expandedContentSize.width,
                        height: expandedContentSize.height
                    )
                    .position(
                        x: proxy.size.width / 2,
                        y: expandedContentSize.height / 2
                    )
                    .transition(.identity)
            }
        }
        .mask(shape.fill(Color.white))
        // Deliberately no animation on isExpanded. The window resize is the
        // expansion: the panel is already laid out at its final size and the
        // growing mask reveals it. Animating the content in on top of that gave
        // the same 326 pt a second, differently paced transition — a fade and an
        // 8 pt slide riding a spring of their own — which is what made the
        // motion read as two things fighting rather than one reveal.
        .animation(contentAnimation, value: model.track == nil)
        .animation(contentAnimation, value: model.peekingTrack?.id)
        .animation(contentAnimation, value: model.peekingAgent?.id)
    }

    /// One line announcing the track that just started, revealed when the neck
    /// unfurls. It rides the bottom edge, so it appears to slide out of the notch.
    private func peekBar(_ track: NowPlayingTrack, width: CGFloat) -> some View {
        HStack(spacing: 7) {
            Text(track.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)

            if !track.artist.isEmpty {
                Text(track.artist)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: width, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在播放 \(track.title)，\(track.artist)")
    }

    /// The same tab, for an AI tool that just started a turn. The tool carries a
    /// glyph and its accent colour; the project folder plays the artist's part,
    /// so both announcements read as one gesture at two different subjects.
    private func agentPeekBar(_ agent: AgentActivity, width: CGFloat) -> some View {
        HStack(spacing: 7) {
            AgentMark(kind: agent.kind, size: 12)

            Text(agent.kind.displayName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)

            if !agent.title.isEmpty {
                // "DeepSeek Harness · pretty-notch": without the separator the
                // folder sits against the tool name and reads as a second product
                // name instead of the place the turn is running.
                Text("·  \(agent.title)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: width, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(agent.kind.displayName) 开始执行，\(agent.subtitle)")
    }

    /// The compact tab keeps a subtle shoulder so it never meets the screen edge
    /// at a hard 90°; the full panel flares a little wider while it expands.
    private func seamRadius(for windowWidth: CGFloat, layout: NotchLayout) -> CGFloat {
        let collapsedWidth = layout.collapsedWindowSize.width
        let expandedWidth = layout.expandedWindowSize(showingNowPlaying: model.track != nil).width
        guard expandedWidth > collapsedWidth else { return 0 }

        let progress = (windowWidth - collapsedWidth) / (expandedWidth - collapsedWidth)
        let clamped = min(max(progress, 0), 1)
        return NotchLayout.collapsedSeamRadius
            + (NotchLayout.topSeamRadius - NotchLayout.collapsedSeamRadius) * clamped
    }
}
