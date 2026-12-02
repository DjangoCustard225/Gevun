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

/// Hands its content whether the `ArtworkPage` around it shows the cover beside the content. Pages
/// build their heading outside the page, where the page's environment can't reach, so the heading
/// reads it through this instead.
struct ArtworkPageReader<Content: View>: View {
    @Environment(\.artworkPageSplit) private var split
    @ViewBuilder var content: (Bool) -> Content
    var body: some View { content(split) }
}

/// The scaffold shared by album, artist and playlist pages, in three shapes:
/// - Phone-width: a full-bleed cover that stretches on pull, with the heading and content below.
/// - Wide and upright, such as an iPad held upright: the cover with the heading beside it, then
///   the content across the full width, like Apple Music on iPad.
/// - Wider than tall, such as an iPad held sideways: the cover on the left and the heading,
///   buttons and content scrolling beside it.
struct ArtworkPage<Header: View, Content: View>: View {
    let coverArt: String?
    /// Artist pictures are round, like everywhere else artists appear.
    var round = false
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width > proxy.size.height {
                split
            } else if proxy.size.width >= 700 {
                headerRow
            } else {
                upright
            }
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
    /// share one row, so songs show without scrolling.
    private var split: some View {
        GeometryReader { proxy in
            let side = max(0, min(proxy.size.height - 16, proxy.size.width * 0.4, 640))
            HStack(alignment: .top, spacing: 28) {
                cover(side: side).padding(.top, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(alignment: .center, spacing: 16) { header }
                        content
                    }
                    .padding(.top, 12).padding(.bottom, 28).padding(.trailing, 20)
                    .background { NativeScrollToTop().frame(width: 0, height: 0) }
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
            .padding(.leading, 20)
        }
        .environment(\.artworkPageSplit, true)
        .background { ArtworkGlow(id: coverArt) }
    }

    /// The cover with the heading and buttons beside it, then the songs or sections full width.
    private var headerRow: some View {
        GeometryReader { proxy in
            let side = min(300, proxy.size.width * 0.32)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(alignment: .bottom, spacing: 28) {
                        cover(side: side)
                        VStack(alignment: .leading, spacing: 16) { header }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    content
                }
                .padding(.horizontal, 32).padding(.top, 16).padding(.bottom, 28)
                .frame(maxWidth: 1000).frame(maxWidth: .infinity)
                .background { NativeScrollToTop().frame(width: 0, height: 0) }
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
        .environment(\.artworkPageSplit, true)
        .background { ArtworkGlow(id: coverArt, fadesDown: true) }
    }

    private func cover(side: CGFloat) -> some View {
        ArtworkView(id: coverArt, size: 1200, cornerRadius: round ? 1000 : Theme.playerArtworkCornerRadius)
            .frame(width: side, height: side)
            .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
    }
}

/// The cover blurred into a soft wash of its colours behind the page, darkening towards the songs
/// (to the right, or downwards with `fadesDown`) so their text stays easy to read.
private struct ArtworkGlow: View {
    let id: String?
    var fadesDown = false

    var body: some View {
        GeometryReader { proxy in
            let side = max(proxy.size.width, proxy.size.height)
            ArtworkView(id: id, size: 1200, cornerRadius: 0)
                .frame(width: side, height: side)
                .position(
                    x: proxy.size.width * (fadesDown ? 0.3 : 0.25), y: proxy.size.height * (fadesDown ? 0.15 : 0.5)
                )
                .blur(radius: 60)
                .opacity(0.45)
        }
        .overlay {
            LinearGradient(
                stops: fadesDown
                    ? [
                        .init(color: .black.opacity(0.1), location: 0),
                        .init(color: .black.opacity(0.7), location: 0.4),
                        .init(color: .black, location: 0.75),
                    ]
                    : [
                        .init(color: .black.opacity(0.15), location: 0), .init(color: .black.opacity(0.8), location: 1),
                    ],
                startPoint: fadesDown ? .top : .leading, endPoint: fadesDown ? .bottom : .trailing)
        }
        .clipped()
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
