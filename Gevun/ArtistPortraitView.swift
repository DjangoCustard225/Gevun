import GevunCore
import SwiftUI

/// Loads an artist's picture and hands it to the view that draws it, or `nil` until it's there. It's Apple
/// Music's photo if there is one, or else the server's picture.
struct ArtistPhoto<Content: View>: View {
    @Environment(AppStore.self) private var store
    @AppStorage(PreferenceKey.enrichArtistPage) private var enabled = true
    let artist: Artist
    /// Pixel size to decode.
    let size: Int
    /// Whether the artist's page is open, which looks them up at once.
    var isPage = false
    /// Whether the server's picture stands in when Apple Music has none.
    var usesServer = true
    @ViewBuilder let content: (UIImage?) -> Content
    @State private var loaded: UIImage?
    /// Whether the photo was found while the server's picture was on show, which then stays until it has loaded.
    @State private var wasMissing = false

    private struct Request: Equatable {
        let artist: String
        let enabled, connected: Bool
        var photo: URL?
    }

    var body: some View {
        let pictures = store.artistPictures
        let request = Request(artist: artist.id, enabled: enabled, connected: store.downloads.connected)
        let url = enabled ? pictures.photoURL(artist) : nil
        // A photo in memory shows in the first frame, so scrolling back doesn't flash the placeholder.
        let photo = url.flatMap { pictures.cachedPhoto($0, size: size) ?? loaded ?? pictures.standIn($0, size: size) }
        let waits = url != nil && !wasMissing
        CoverImage(id: usesServer && photo == nil && !waits ? artist.coverArt : nil, size: size) { picture in
            content(photo ?? picture)
        }
        .task(id: request) {
            guard enabled, request.connected else { return }
            if pictures.photoURL(artist) == nil { wasMissing = true }
            // Artists that only scroll past aren't looked up.
            if !isPage { guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return } }
            await pictures.find(artist, atOnce: isPage)
        }
        .task(id: Request(artist: artist.id, enabled: enabled, connected: request.connected, photo: url)) {
            let photo = url == nil ? nil : await pictures.photo(artist, size: size)
            if !Task.isCancelled { loaded = photo }
        }
        .accessibilityHidden(true)
    }
}

/// An artist's photo in a square, or a silhouette without one.
struct ArtistPortraitView: View {
    let artist: Artist
    /// Pixel size to decode; list rows pass a small one.
    var size = 1200
    var isPage = false

    var body: some View {
        ArtistPhoto(artist: artist, size: size, isPage: isPage) { photo in
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let photo { Image(uiImage: photo).resizable().scaledToFill() } else { ArtistPlaceholder() }
                }.clipped()
        }
    }
}

struct ArtistPlaceholder: View {
    var body: some View {
        GeometryReader { proxy in
            Color.primary.opacity(0.06).overlay {
                Image(systemName: "person.fill").resizable().scaledToFit()
                    .foregroundStyle(.primary.opacity(0.25)).padding(proxy.size.width * 0.28)
            }
        }
    }
}
