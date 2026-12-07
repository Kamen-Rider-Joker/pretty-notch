import SwiftUI

/// Root SwiftUI surface hosted inside the floating AppKit panel.
///
/// The background and every control are clipped to the live island silhouette.
/// During the spring resize, the shape is recalculated from the window's real
/// size, which produces one continuous morph rather than a fade between states.
struct NotchRootView: View {
    @ObservedObject var model: AppModel

    private var contentAnimation: Animation? {
        model.reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.84)
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = model.layout
            let shape = NotchIslandShape(
                notchWidth: layout.notchWidth,
                topBarWidth: layout.topBarWidth,
                shadowInset: NotchLayout.shadowInset,
                bottomInset: NotchLayout.bottomInset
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
        .compositingGroup()
        .shadow(color: .black.opacity(0.58), radius: 24, x: 0, y: 12)
    }

    // MARK: - Content

    private func content(proxy: GeometryProxy, layout: NotchLayout, shape: NotchIslandShape) -> some View {
        ZStack(alignment: .top) {
            NeckStatusBar(model: model)
                .frame(
                    width: layout.topBarWidth,
                    height: max(layout.notchHeight, 34)
                )
                .position(
                    x: proxy.size.width / 2,
                    y: max(layout.notchHeight, 34) / 2
                )

            if model.isExpanded {
                ExpandedPanelView(model: model)
                    .frame(
                        width: layout.expandedVisibleSize.width,
                        height: layout.expandedVisibleSize.height
                    )
                    .position(
                        x: proxy.size.width / 2,
                        y: layout.expandedVisibleSize.height / 2
                    )
                    .transition(.opacity.combined(with: .offset(y: -8)))
            }
        }
        .mask(shape.fill(Color.white))
        .animation(contentAnimation, value: model.isExpanded)
    }
}
