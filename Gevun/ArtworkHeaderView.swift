import SwiftUI

struct ArtworkHeaderView: View {
    @Environment(\.displayScale) private var displayScale
    let id: String?
    /// The colour the artwork fades into.
    let fade: Color

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let pull = max(0, proxy.frame(in: .scrollView(axis: .vertical)).minY)
            // Cover fractional-pixel gaps while the native scroll view restores its top inset.
            let overlap = 1 / max(1, displayScale)
            let side = width + pull + 2 * overlap
            let extensionHeight: CGFloat = 140
            ZStack(alignment: .top) {
                // Continue the artwork's colors beneath the title before fading into the page colour.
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
                        .init(color: fade.opacity(0.15), location: 0.65),
                        .init(color: fade.opacity(0.7), location: 0.85),
                        .init(color: fade, location: 1),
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

/// The scaffold shared by album, artist and playlist pages, with the page's heading and content below
/// the cover and a transparent navigation bar above. Album and playlist pages show the cover as a card
/// on a page coloured from it, and stay dark. Artist pages show a full-bleed photo that stretches on
/// pull and fades into the page background, so they follow the appearance setting.
struct ArtworkPage<Header: View, Content: View>: View {
    let coverArt: String?
    var coverCard = false
    /// The heading, given the alignment to lay it out with.
    @ViewBuilder var header: (HorizontalAlignment) -> Header
    @ViewBuilder var content: Content
    @Environment(\.appTheme) private var theme
    @Environment(\.wideLayout) private var wide

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                CollectionHeader {
                    if coverCard {
                        CoverHeaderView(id: coverArt, card: true)
                    } else {
                        ArtworkView(id: coverArt, size: 600, cornerRadius: 0, bordered: false).clipShape(Circle())
                            .shadow(color: .black.opacity(0.2), radius: 14, y: 8)
                    }
                } details: { alignment in
                    header(alignment)
                } compact: {
                    if coverCard {
                        CoverHeaderView(id: coverArt)
                    } else {
                        ArtworkHeaderView(id: coverArt, fade: theme.background)
                    }
                }
                VStack(spacing: 24) { content }
                    .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 28)
            }.frame(maxWidth: wide ? 1000 : 640).frame(maxWidth: .infinity)
                .background { NativeScrollToTop().frame(width: 0, height: 0) }
        }
        .modifier(CoverBackground(enabled: coverCard, id: coverArt))
        .artworkPage(alwaysDark: coverCard)
    }
}

extension View {
    fileprivate func artworkPage(alwaysDark: Bool) -> some View {
        ignoresSafeArea(.container, edges: .top)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .pageBackground()
            .modifier(ArtworkScrollEdges())
            .tint(.primary)
            .toolbarBackground(.hidden, for: .navigationBar)
            .modifier(DarkScheme(enabled: alwaysDark))
    }
}

/// Keeps pages filled with a cover's colour dark in light mode, with the tab bar left light.
private struct DarkScheme: ViewModifier {
    @Environment(AppNavigation.self) private var navigation
    let enabled: Bool
    /// The app's appearance, read from above this page's own dark override.
    @Environment(\.colorScheme) private var appearance

    func body(content: Content) -> some View {
        if enabled && !navigation.hasSidebar {
            content.toolbarColorScheme(.dark, for: .navigationBar).environment(\.colorScheme, .dark)
                .toolbarColorScheme(appearance == .light ? .light : nil, for: .tabBar)
        } else {
            content
        }
    }
}

/// Applies `CoverPageBackground` only to pages that show the cover as a card.
private struct CoverBackground: ViewModifier {
    let enabled: Bool
    let id: String?
    func body(content: Content) -> some View {
        if enabled { content.modifier(CoverPageBackground(id: id)) } else { content }
    }
}

/// The top of an album or playlist page, laid out like Apple Music: the cover as a card below the
/// navigation bar. The page behind it takes the cover's colour (see `CoverPageBackground`).
struct CoverHeaderView: View {
    let id: String?
    /// Only the cover, for the wide layout, which places it itself.
    var card = false

    @ViewBuilder var body: some View {
        if card {
            framed
        } else {
            framed
                // About 65% of an iPhone's width, at most 280 points.
                .frame(maxWidth: 280)
                .padding(.horizontal, 68)
                // Clears the status bar and the navigation bar's buttons.
                .padding(.top, 127)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity)
        }
    }

    private var framed: some View {
        ArtworkView(id: id, size: 1200, cornerRadius: 0, bordered: false)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                // A faint light outline, so the cover stands out on dark pages.
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.1))
            }
            .shadow(color: .black.opacity(0.2), radius: 14, y: 8)
            .accessibilityHidden(true)
    }
}

/// Fills an album or playlist page with a colour taken from its cover, as Apple Music does on iPhone.
/// Beside the sidebar pages keep the plain background, as they do on iPad.
struct CoverPageBackground: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(\.appTheme) private var theme
    @Environment(AppNavigation.self) private var navigation
    let id: String?
    @State private var color: Color?

    func body(content: Content) -> some View {
        content
            .environment(\.appTheme, navigation.hasSidebar ? theme : theme.onCoverColor)
            .background { if !navigation.hasSidebar { (color ?? .black).ignoresSafeArea() } }
            .task(id: "\(store.sessionID):\(id ?? "")") {
                guard let id, let api = store.api,
                    let image = await store.artwork.image(id: id, api: api, size: 600)
                else {
                    color = nil
                    return
                }
                let value = await Task.detached(priority: .userInitiated) { CoverColor.page(from: image) }.value
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { color = value }
            }
    }
}

enum CoverColor {
    /// The cover's background colour: the average of its outer edge, which is usually the backdrop
    /// the artwork sits on, darkened the way Apple Music does. Vivid edges keep more of their
    /// colour (a navy stays navy); pale or white edges become a dark slate; a black edge stays black.
    static func page(from image: UIImage) -> Color? {
        guard let source = image.cgImage else { return nil }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var total: (r: Double, g: Double, b: Double) = (0, 0, 0)
        var count = 0.0
        for y in 0..<side {
            for x in 0..<side where x < 2 || y < 2 || x >= side - 2 || y >= side - 2 {
                let offset = (y * side + x) * 4
                total.r += Double(pixels[offset])
                total.g += Double(pixels[offset + 1])
                total.b += Double(pixels[offset + 2])
                count += 1
            }
        }
        let average = UIColor(
            red: total.r / count / 255, green: total.g / count / 255, blue: total.b / count / 255, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        let tinted = min(1, saturation * 1.5)
        return Color(hue: hue, saturation: tinted, brightness: min(brightness, 0.2 + 0.12 * tinted))
    }
}
