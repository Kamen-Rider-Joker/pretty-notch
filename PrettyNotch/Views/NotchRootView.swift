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
            let visibleHeight = max(0, proxy.size.height - NotchLayout.topInset)
            let radius = min(30, visibleHeight / 2)
            let shape = NotchIslandShape(
                topInset: NotchLayout.topInset,
                horizontalInset: 0,
                bottomInset: 0,
                cornerRadius: radius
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
        ZStack {
            shape.fill(Theme.panelGradient)

            shape
                .fill(
                    RadialGradient(
                        colors: [Theme.violet.opacity(0.15), .clear],
                        center: .topTrailing,
                        startRadius: 0,
                        endRadius: 380
                    )
                )
                .blendMode(.screen)

            shape
                .fill(
                    RadialGradient(
                        colors: [Theme.mint.opacity(0.07), .clear],
                        center: .topLeading,
                        startRadius: 0,
                        endRadius: 300
                    )
                )
                .blendMode(.screen)

            shape.stroke(Theme.specularStroke, lineWidth: 0.8)
        }
    }

    // MARK: - Content

    private func content(proxy: GeometryProxy, layout: NotchLayout, shape: NotchIslandShape) -> some View {
        let barHeight = max(layout.notchHeight, 34)
        let barWidth = max(0, proxy.size.width)

        return ZStack(alignment: .top) {
            NeckStatusBar(model: model, width: barWidth)
                .frame(width: barWidth, height: barHeight)
                .position(
                    x: proxy.size.width / 2,
                    y: NotchLayout.topInset + barHeight / 2
                )

            if model.isExpanded {
                ExpandedPanelView(model: model)
                    .frame(
                        width: layout.expandedVisibleSize.width,
                        height: layout.expandedVisibleSize.height
                    )
                    .position(
                        x: proxy.size.width / 2,
                        y: NotchLayout.topInset + layout.expandedVisibleSize.height / 2
                    )
                    .transition(.opacity.combined(with: .offset(y: -8)))
            }
        }
        .mask(shape.fill(Color.white))
        .animation(contentAnimation, value: model.isExpanded)
    }
}
