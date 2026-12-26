import GevunCore
import SwiftUI
import UIKit

/// The genres on the server as coloured tiles, for browsing from the search page like in Apple Music.
struct GenreTiles: View {
    let browser: GenreBrowser

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            ForEach(Array(browser.genres.enumerated()), id: \.element.id) { index, genre in
                NavigationLink(value: LibraryPage.genre(genre.value)) {
                    GenreTile(name: genre.value, index: index, browser: browser)
                }.buttonStyle(.card)
            }
        }
    }
}

private struct GenreTile: View {
    @Environment(AppStore.self) private var store
    let name: String
    /// Its place in the list, which decides its colour.
    let index: Int
    let browser: GenreBrowser
    @State private var picture: UIImage?
    private var color: UIColor { GenreBrowser.color(at: index) }
    private var key: NSString { "\(index):\(name)" as NSString }

    var body: some View {
        Color(color)
            .overlay {
                // A picture made earlier shows in the tile's first frame when it scrolls back in.
                if let picture = picture ?? browser.pictures.object(forKey: key) {
                    Image(uiImage: picture).resizable().scaledToFill().transition(.opacity)
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(name).font(.headline).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(
                    .leading
                )
                .shadow(color: .black.opacity(0.35), radius: 3).padding(12)
            }
            .frame(height: 96)
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12)) }
            .contentShape(.rect(cornerRadius: 14, style: .continuous))
            .task(id: store.downloads.connected) {
                guard picture == nil, browser.pictures.object(forKey: key) == nil,
                    let api = store.api, let id = await browser.cover(for: name, api: api),
                    let cover = await store.artwork.image(id: id, api: api, size: 300)
                else { return }
                let tinted = await cover.tinted(color)
                guard !Task.isCancelled else { return }
                browser.pictures.setObject(tinted, forKey: key)
                withAnimation(.easeOut(duration: 0.25)) { picture = tinted }
            }
    }
}

/// The server's genres, the ones with the most albums first, and a cover for each.
@MainActor @Observable
final class GenreBrowser {
    private(set) var genres: [Genre] = []
    private(set) var loading = false
    private(set) var message: String?
    @ObservationIgnored private var covers: [String: String] = [:]
    /// Finished tile pictures, about 0.6 MB each, so tiles don't tint their cover again.
    @ObservationIgnored let pictures = NSCache<NSString, UIImage>()

    init() { pictures.countLimit = 60 }

    func load(from store: AppStore) async {
        // Downloads still open while offline, but a genre's albums come from the server.
        guard let api = store.api, store.downloads.connected else { return }
        loading = true
        defer { loading = false }
        do {
            let genres = try await api.genres()
            guard store.api === api, !Task.isCancelled else { return }
            self.genres = genres.filter { $0.albumCount != 0 }.sorted {
                let first = $0.albumCount ?? 0, second = $1.albumCount ?? 0
                return first == second
                    ? $0.value.localizedStandardCompare($1.value) == .orderedAscending : first > second
            }
            message = nil
        } catch {
            guard store.api === api, !Task.isCancelled else { return }
            if genres.isEmpty { message = friendlyError(error) }
        }
    }

    /// The cover of one of the genre's albums, where possible one that no other tile has.
    func cover(for genre: String, api: NavidromeAPI) async -> String? {
        if let cover = covers[genre] { return cover }
        let albums = (try? await api.albums(type: "byGenre", genre: genre, size: 12)) ?? []
        let choices = albums.compactMap(\.coverArt)
        let cover = choices.first { !covers.values.contains($0) } ?? choices.first
        covers[genre] = cover
        return cover
    }

    static func color(at index: Int) -> UIColor { colors[index % colors.count] }

    private static let colors: [UIColor] = [
        (233, 51, 72), (227, 102, 138), (132, 133, 48), (206, 109, 41), (107, 139, 232), (172, 190, 46),
        (120, 84, 214), (38, 158, 150), (222, 172, 52), (92, 176, 70), (196, 72, 190),
    ].map { UIColor(red: $0 / 255, green: $1 / 255, blue: $2 / 255, alpha: 1) }
}

extension UIImage {
    /// The middle of the picture in shades of one colour. Drawn once, off the main thread, so scrolling
    /// doesn't have to blend anything.
    @concurrent fileprivate func tinted(_ color: UIColor) async -> UIImage {
        let canvas = CGSize(width: 540, height: 304),
            scale = max(canvas.width / size.width, canvas.height / size.height)
        let drawn = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            let all = CGRect(origin: .zero, size: canvas)
            draw(
                in: CGRect(
                    x: (canvas.width - drawn.width) / 2, y: (canvas.height - drawn.height) / 2, width: drawn.width,
                    height: drawn.height))
            // Grey, then lifted a little so dark covers still show the colour.
            UIColor.gray.setFill()
            context.fill(all, blendMode: .saturation)
            UIColor(white: 1, alpha: 0.3).setFill()
            context.fill(all, blendMode: .normal)
            color.setFill()
            context.fill(all, blendMode: .multiply)
        }
    }
}
