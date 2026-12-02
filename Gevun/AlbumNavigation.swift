import SwiftUI
import GevunCore

/// An album to open, and whether to show only its downloaded songs.
struct AlbumRoute: Hashable {
    let album: Album
    let downloadedOnly: Bool
}

/// An artist page pushed onto a navigation stack by value, such as one opened from the player.
struct ArtistRoute: Hashable {
    let artist: Artist
}

/// An album or artist page to open in the tab on screen, asked for from outside its navigation
/// stack, such as from the full-screen player.
enum PageRequest: Equatable {
    case album(Album)
    case artist(Artist)
}

extension EnvironmentValues {
    /// Pushes an album onto the surrounding `AlbumNavigationStack`, for menu items such as "Go to Album".
    @Entry var openAlbum: ((AlbumRoute) -> Void)? = nil
}

/// A navigation stack with stable routes for opening albums from menus and pages asked for by the
/// player. Only the stack in the tab on screen (`opensRequestedPages`) opens requested pages.
struct AlbumNavigationStack<Root: View>: View {
    @Environment(AppStore.self) private var store
    @State private var path = NavigationPath()
    var opensRequestedPages = false
    @ViewBuilder var root: Root

    var body: some View {
        NavigationStack(path: $path) {
            root
                .navigationDestination(for: AlbumRoute.self) { route in
                    AlbumDetailView(album: route.album, downloadedOnly: route.downloadedOnly)
                }
                .navigationDestination(for: ArtistRoute.self) { route in
                    ArtistDetailView(artist: route.artist)
                }
        }
        .environment(\.openAlbum) { path.append($0) }
        // Runs when a page is asked for, and when this tab comes on screen with one waiting.
        .task(id: opensRequestedPages ? store.pageRequest : nil) {
            guard opensRequestedPages, let request = store.pageRequest else { return }
            store.pageRequest = nil
            switch request {
            case .album(let album): path.append(AlbumRoute(album: album, downloadedOnly: false))
            case .artist(let artist): path.append(ArtistRoute(artist: artist))
            }
        }
    }
}

/// The long-press preview: a large cover with its details on a raised card, like the TV app.
struct AlbumPreview: View {
    @Environment(\.appTheme) private var theme
    let album: Album
    private var details: String {
        [album.year.map(String.init), album.genre].compactMap { $0 }.joined(separator: " · ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ArtworkView(id: album.coverArt, size: 600, cornerRadius: 10)
                .frame(width: 268, height: 268).padding(.bottom, 10)
            Text(album.name).font(.title3).foregroundStyle(.white).lineLimit(2)
            Text(album.artistName).font(.body).foregroundStyle(theme.secondary).lineLimit(1)
            if !details.isEmpty {
                Text(details).font(.subheadline).foregroundStyle(theme.secondary).lineLimit(1)
            }
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .background(Color(white: 0.12))
        .environment(\.colorScheme, .dark)
    }
}
