import SwiftUI

struct ArtworkHeaderView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.displayScale) private var displayScale
    let id: String?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let pull = max(0, proxy.frame(in: .scrollView(axis: .vertical)).minY)
            // Cover fractional-pixel gaps while the native scroll view restores its top inset.
            let overlap = 1 / max(1, displayScale)
            let side = width + pull + 2 * overlap
            let extensionHeight: CGFloat = 140
            ZStack(alignment: .top) {
                // Continue the artwork's colors beneath the title before fading into OLED black.
                artwork.frame(width: side, height: side)
                    .scaleEffect(x: 1.12, y: 1 + (extensionHeight + 64) / max(1, side), anchor: .top)
                    .blur(radius: 32)
                    .frame(width: side, height: side + extensionHeight, alignment: .top)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .clear, location: 0.32),
                                .init(color: .white, location: 0.55),
                                .init(color: .white, location: 0.78),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .top, endPoint: .bottom)
                    }
                artwork.frame(width: side, height: side)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .white, location: 0),
                                .init(color: .white, location: 0.5),
                                .init(color: .white.opacity(0.7), location: 0.72),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .top, endPoint: .bottom)
                    }
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .clear, location: 0.48),
                        .init(color: theme.background.opacity(0.15), location: 0.65),
                        .init(color: theme.background.opacity(0.7), location: 0.85),
                        .init(color: theme.background, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: side + extensionHeight)
                LinearGradient(colors: [.black.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 140)
            }
            .frame(width: side, height: side + extensionHeight).clipped()
            .frame(width: width, height: width, alignment: .top)
            .offset(y: -pull - overlap)
        }.aspectRatio(1, contentMode: .fit)
            .transaction { $0.animation = nil }
            .accessibilityHidden(true)
    }

    private var artwork: some View {
        ArtworkView(id: id, size: 1200, cornerRadius: 0)
    }

}

struct ArtworkScrollEdges: ViewModifier {
    func body(content: Content) -> some View {
        content
            // Full-bleed artwork handles the top edge itself. Keep its viewport fixed as
            // navigation controls minimize, and avoid switching a second edge backdrop.
            .toolbarMinimizationSafeAreaAdjustment(.disabled, for: .navigationBar)
            .scrollEdgeEffectHidden(true, for: .top)
    }
}

extension EnvironmentValues {
    /// True when an `ArtworkPage` shows its cover beside the content, so headings align to the
    /// leading edge and sit in one row with their buttons.
    @Entry var artworkPageSplit = false
}

/// The scaffold shared by album, artist and playlist pages. Upright, a full-bleed cover stretches on
/// pull above the heading and content. On a phone held sideways there's little height, so the cover
/// sits on the left and the heading, buttons and content scroll beside it.
struct ArtworkPage<Header: View, Content: View>: View {
    let coverArt: String?
    /// Artist pictures are round, like everywhere else artists appear.
    var round = false
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        Group {
            if verticalSizeClass == .compact { split } else { upright }
        }
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .pageBackground()
        .tint(.white)
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    private var upright: some View {
        ScrollView {
            VStack(spacing: 0) {
                ArtworkHeaderView(id: coverArt)
                VStack(spacing: 24) {
                    header
                    content
                }
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 28)
            }.frame(maxWidth: 640).frame(maxWidth: .infinity)
                .background { NativeScrollToTop().frame(width: 0, height: 0) }
        }
        .ignoresSafeArea(.container, edges: .top)
        .modifier(ArtworkScrollEdges())
    }

    /// The cover as tall as the space allows, level with the heading. The heading and its buttons
    /// share one row, so songs show without scrolling even under the tab bar and mini player.
    private var split: some View {
        GeometryReader { proxy in
            let side = max(0, min(proxy.size.height - 16, proxy.size.width * 0.4))
            HStack(alignment: .top, spacing: 28) {
                ArtworkView(
                    id: coverArt, size: 1200, cornerRadius: round ? 1000 : Theme.playerArtworkCornerRadius
                )
                .frame(width: side, height: side)
                .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
                .padding(.top, 8)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(alignment: .center, spacing: 16) { header }
                        content
                    }
                    .padding(.top, 8).padding(.bottom, 28).padding(.trailing, 4)
                    .background { NativeScrollToTop().frame(width: 0, height: 0) }
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
            .padding(.leading, 8)
        }
        .environment(\.artworkPageSplit, true)
        .background { ArtworkGlow(id: coverArt) }
    }
}

/// The cover blurred into a soft wash of its colours behind a sideways page, darkening towards the
/// songs so their text stays easy to read.
private struct ArtworkGlow: View {
    let id: String?

    var body: some View {
        GeometryReader { proxy in
            let side = max(proxy.size.width, proxy.size.height)
            ArtworkView(id: id, size: 1200, cornerRadius: 0)
                .frame(width: side, height: side)
                .position(x: proxy.size.width * 0.25, y: proxy.size.height / 2)
                .blur(radius: 60)
                .opacity(0.45)
        }
        .overlay {
            LinearGradient(
                colors: [.black.opacity(0.15), .black.opacity(0.8)], startPoint: .leading, endPoint: .trailing)
        }
        .clipped()
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
