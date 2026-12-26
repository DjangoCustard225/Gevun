import SwiftUI
import GevunCore

struct ArtworkView: View {
    @Environment(\.appTheme) private var theme
    let id: String?
    var size: Int = 600
    var cornerRadius: CGFloat = Theme.artworkCornerRadius
    /// The faint outline that keeps small covers distinct; large covers draw their own edge.
    var bordered = true
    /// Whether another cover waits for the new one to load in place of the placeholder.
    var keepsLast = false
    var body: some View {
        CoverImage(id: id, size: size, keepsLast: keepsLast) { image in
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        PlaceholderPicture(size: size)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    if bordered {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(
                            theme.border, lineWidth: 1)
                    }
                }
        }
    }
}

/// Loads a cover and hands it to the view that draws it, or `nil` until it's there.
struct CoverImage<Content: View>: View {
    /// The cover on show. Not observed, since a cover that was in memory is already drawn and
    /// remembering it shouldn't draw it again.
    private final class Shown {
        var key: String?
        var image: UIImage?
    }

    @Environment(AppStore.self) private var store
    let id: String?
    let size: Int
    var keepsLast = false
    @ViewBuilder let content: (UIImage?) -> Content
    @State private var shown = Shown()
    /// Counts the covers that had to be loaded, which draws them.
    @State private var loads = 0

    private var key: String? {
        guard let id, let api = store.api else { return nil }
        return "\(api.instance.id):\(id):\(size)"
    }

    /// A cover in memory shows in the row's first frame, so scrolling back doesn't flash the placeholder.
    private func image(for key: String?) -> UIImage? {
        guard let key, let id, let api = store.api else { return nil }
        if shown.key == key, let image = shown.image { return image }
        guard let cached = store.artwork.cachedImage(id: id, api: api, size: size) else { return nil }
        shown.key = key
        shown.image = cached
        return cached
    }

    /// The same cover at another size, for the moment until this one has loaded.
    private var standIn: UIImage? {
        guard let id, let api = store.api else { return nil }
        return store.artwork.standIn(id: id, api: api, size: size)
    }

    var body: some View {
        let key = key
        let _ = loads
        content(image(for: key) ?? standIn ?? (keepsLast && id != nil ? shown.image : nil))
            // Covers that couldn't load offline try again once the connection is back.
            .task(id: "\(key ?? ""):\(store.downloads.connected)") {
                guard let key, let id, let api = store.api, image(for: key) == nil else { return }
                let image = await store.artwork.image(id: id, api: api, size: size)
                guard !Task.isCancelled, image != nil || shown.image != nil else { return }
                shown.key = key
                shown.image = image
                loads += 1
            }
            .accessibilityHidden(true)
    }
}

/// The placeholder as a picture, drawn once and shared, since a list shows many of them while covers load.
private struct PlaceholderPicture: View {
    private struct Look: Hashable {
        let side: CGFloat
        let scheme: ColorScheme
        let elevated: Color
        let surface: Color
    }

    @MainActor private static var pictures: [Look: UIImage] = [:]

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    /// The cover's size in pixels.
    let size: Int

    var body: some View {
        if let picture { Image(uiImage: picture).resizable() } else { ArtworkPlaceholder() }
    }

    private var picture: UIImage? {
        let look = Look(
            side: CGFloat(size) / max(1, scale), scheme: scheme, elevated: theme.elevated, surface: theme.surface)
        if let picture = Self.pictures[look] { return picture }
        let renderer = ImageRenderer(
            content: ArtworkPlaceholder().frame(width: look.side, height: look.side)
                .environment(\.appTheme, theme).environment(\.colorScheme, scheme))
        renderer.scale = scale
        renderer.isOpaque = true
        let picture = renderer.uiImage
        if Self.pictures.count > 12 { Self.pictures = [:] }
        Self.pictures[look] = picture
        return picture
    }
}

struct ArtworkPlaceholder: View {
    @Environment(\.appTheme) private var theme
    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            func circle(_ diameter: CGFloat) -> Path {
                Path(
                    ellipseIn: CGRect(
                        x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter))
            }
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(colors: [theme.elevated, theme.surface]), startPoint: .zero,
                    endPoint: CGPoint(x: size.width, y: size.height)))
            context.stroke(circle(side * 0.72), with: .color(.primary.opacity(0.06)), lineWidth: side * 0.10)
            context.stroke(circle(side * 0.54), with: .color(.primary.opacity(0.10)), lineWidth: 1)
            context.fill(circle(side * 0.30), with: .color(.black.opacity(0.35)))
            let note = context.resolve(
                Text(Image(systemName: "music.note")).font(.system(size: max(1, side * 0.14), weight: .medium))
                    .foregroundStyle(.primary.opacity(0.65)))
            context.draw(note, at: center, anchor: .center)
        }
    }
}
