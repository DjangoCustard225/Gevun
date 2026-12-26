import SwiftUI

extension EnvironmentValues {
    /// The height of the tab bar and the mini player at their tallest, measured by the page's navigation stack.
    @Entry fileprivate var barsHeight: CGFloat = 0
}

extension View {
    /// Measures the bars at the bottom of a navigation stack for its pages. See `steadyBottom`.
    func measuresBottomBars() -> some View { modifier(BottomBarsReader()) }

    /// Gives a scrolling page room for the tab bar and the mini player that stays the same while they shrink and
    /// grow. If it followed them, a page would stop short of its end when the bars shrink, and jump up once they
    /// grow back. A photo that stretches with its page would also come loose from the top of the screen.
    func steadyBottom(ignoring edges: Edge.Set = .bottom) -> some View { modifier(SteadyBottom(edges: edges)) }
}

private struct SteadyBottom: ViewModifier {
    @Environment(\.barsHeight) private var height
    let edges: Edge.Set

    func body(content: Content) -> some View {
        content.contentMargins(.bottom, height, for: .scrollContent).ignoresSafeArea(.container, edges: edges)
    }
}

private struct BottomBarsReader: ViewModifier {
    @Environment(PlaybackInterfaceState.self) private var interface
    @State private var height: CGFloat = 0
    private struct Bars: Equatable {
        let page: CGSize
        let height: CGFloat
    }

    func body(content: Content) -> some View {
        // Without the mini player the bar keeps its height as it shrinks.
        let shrinks = interface.hasSong
        content.environment(\.barsHeight, height)
            .background {
                Color.clear
                    .onGeometryChange(for: Bars.self) {
                        Bars(page: $0.size, height: $0.safeAreaInsets.bottom)
                    } action: { old, new in
                        height = shrinks && old.page.width == new.page.width ? max(height, new.height) : new.height
                    }
                    .ignoresSafeArea(.keyboard)
            }
    }
}
