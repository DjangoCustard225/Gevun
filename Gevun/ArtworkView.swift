import SwiftUI
import GevunCore

struct ArtworkView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    let id: String?
    var size: Int = 600
    var cornerRadius: CGFloat = Theme.artworkCornerRadius
    /// The faint outline that keeps small covers distinct; large covers draw their own edge.
    var bordered = true
    @State private var image: UIImage?
    @State private var loadedKey: String?
    var body: some View {
        // A cached cover shows in the row's first frame, so scrolling back doesn't flash the placeholder.
        let shown =
            id.flatMap { id in store.api.flatMap { store.artwork.cachedImage(id: id, api: $0, size: size) } } ?? image
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let shown { Image(uiImage: shown).resizable().scaledToFill() } else { ArtworkPlaceholder() }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                if bordered {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(
                        theme.border, lineWidth: 1)
                }
            }
            // Covers that couldn't load offline try again once the connection is back.
            .task(id: "\(store.activeID?.uuidString ?? ""):\(id ?? ""):\(size):\(store.downloads.connected)") {
                guard let id, let api = store.api else {
                    image = nil
                    loadedKey = nil
                    return
                }
                let key = "\(api.instance.id):\(id):\(size)"
                if let cached = store.artwork.cachedImage(id: id, api: api, size: size) {
                    image = cached
                    loadedKey = key
                    return
                }
                // Already showing this cover, so a change in connection doesn't flash the placeholder.
                if loadedKey == key, image != nil { return }
                image = nil
                let result = await store.artwork.image(id: id, api: api, size: size)
                guard !Task.isCancelled else { return }
                image = result
                loadedKey = result == nil ? nil : key
            }
            .accessibilityHidden(true)
    }
}

/// Drawn in one pass (no view tree per cover), since many show at once while covers load.
private struct ArtworkPlaceholder: View {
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
