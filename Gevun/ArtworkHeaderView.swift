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

/// The scaffold shared by album, artist and playlist pages. Upright, a full-bleed cover stretches on
/// pull above the heading and content. On a phone held sideways there's little height, so the page
/// either puts the cover beside a scrolling column (`split`, for albums and playlists) or shortens it
/// to a banner (`banner`, for artist photos).
struct ArtworkPage<Header: View, Content: View>: View {
    enum LandscapeLayout { case split, banner }

    let coverArt: String?
    var landscapeLayout = LandscapeLayout.split
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        Group {
            if verticalSizeClass != .compact {
                upright
            } else if landscapeLayout == .split {
                split
            } else {
                banner
            }
        }
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .pageBackground()
        .tint(.white)
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    private var sections: some View {
        VStack(spacing: 24) {
            header
            content
        }
    }

    private var upright: some View {
        ScrollView {
            VStack(spacing: 0) {
                ArtworkHeaderView(id: coverArt)
                sections.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 28)
            }.frame(maxWidth: 640).frame(maxWidth: .infinity)
                .background { NativeScrollToTop().frame(width: 0, height: 0) }
        }
        .ignoresSafeArea(.container, edges: .top)
        .modifier(ArtworkScrollEdges())
    }

    /// The cover as tall as the screen allows on the left; heading, buttons and songs scroll on the right.
    private var split: some View {
        GeometryReader { proxy in
            let side = max(0, min(proxy.size.height - 24, proxy.size.width * 0.42))
            HStack(spacing: 0) {
                ArtworkView(id: coverArt, size: 1200, cornerRadius: Theme.playerArtworkCornerRadius)
                    .frame(width: side, height: side)
                    .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
                    .padding(.horizontal, 20)
                    .frame(maxHeight: .infinity)
                ScrollView {
                    sections.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 28)
                        .background { NativeScrollToTop().frame(width: 0, height: 0) }
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
    }

    /// The photo cut to a banner of about half the screen, with the page's content below it.
    private var banner: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ArtworkBanner(id: coverArt, width: proxy.size.width, height: proxy.size.height * 0.58)
                    sections.padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
                        .frame(maxWidth: 1000).frame(maxWidth: .infinity)
                }
                .background { NativeScrollToTop().frame(width: 0, height: 0) }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .modifier(ArtworkScrollEdges())
    }
}

/// A wide, short crop of square artwork that fades into the page. Faces usually sit in the upper
/// half of an artist photo, so the crop keeps more of the top than the bottom.
private struct ArtworkBanner: View {
    @Environment(\.appTheme) private var theme
    let id: String?
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ArtworkView(id: id, size: 1200, cornerRadius: 0)
            .frame(width: width, height: width)
            .offset(y: -max(0, width - height) * 0.3)
            .frame(width: width, height: height, alignment: .top)
            .clipped()
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.3), location: 0),
                        .init(color: .clear, location: 0.25),
                        .init(color: .clear, location: 0.55),
                        .init(color: theme.background, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
            .accessibilityHidden(true)
    }
}
