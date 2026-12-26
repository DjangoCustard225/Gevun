import SwiftUI
import GevunCore

extension EnvironmentValues {
    @Entry var openAlbum: OpenAlbum? = nil
}

/// Pushes an album onto the surrounding `AlbumNavigationStack`, for menu items such as "Go to Album".
/// Comparable, unlike a closure, so album cards aren't redrawn whenever a page opens or closes.
struct OpenAlbum: Equatable {
    let navigation: AppNavigation
    let tab: AppTab

    @MainActor func callAsFunction(_ album: Album, _ downloadedOnly: Bool) {
        navigation.paths[tab, default: []].append(.album(album, downloadedOnly: downloadedOnly))
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.navigation === rhs.navigation && lhs.tab == rhs.tab }
}

/// A tab's navigation stack, with stable routes for opening albums from menus and pages the
/// player asks for (see `AppStore.pageRequest`).
struct AlbumNavigationStack<Root: View>: View {
    @Environment(AppStore.self) private var store
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.appTheme) private var theme
    let tab: AppTab
    @ViewBuilder var root: Root

    var body: some View {
        NavigationStack(path: navigation.path(tab)) {
            root.navigationDestination(for: LibraryPage.self) { page in
                switch page {
                case .section(let section): section.destination(store)
                case .album(let album, let downloadedOnly):
                    AlbumDetailView(
                        album: album, downloadedOnly: downloadedOnly, known: store.pages[album: album.id])
                case .artist(let artist): ArtistDetailView(artist: artist, known: store.pages[artist: artist.id])
                case .playlist(let playlist):
                    PlaylistDetailView(playlist: playlist, known: store.pages[playlist: playlist.id])
                case .genre(let genre): GenreAlbumsView(genre: genre, known: store.pages[genre: genre])
                case .songs(let songs, let title): ShelfPage(title: title) { SongList(songs: songs) }
                case .albums(let albums, let title): ShelfPage(title: title) { AlbumGrid(albums: albums) }
                case .artists(let artists, let title): ShelfPage(title: title) { ArtistList(artists: artists) }
                }
            }
        }
        .id("\(store.sessionID):\(navigation.revisions[tab] ?? 0)")
        .tint(theme.accent)
        .measuresBottomBars()
        .floatingPlayer()
        .reportsTabBarPlacement(for: tab)
        .environment(\.openAlbum, OpenAlbum(navigation: navigation, tab: tab))
        .modifier(PageRequests(tab: tab))
    }
}

/// Opens the pages the player asks for. Apart from the stack, so its pages aren't updated as the player moves.
private struct PageRequests: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(AppNavigation.self) private var navigation
    @Environment(PlaybackInterfaceState.self) private var interface
    let tab: AppTab

    /// Whether this stack's tab is showing with the player closed, so a requested page slides in
    /// where it can be seen.
    private var isActive: Bool { navigation.tab == tab && !interface.expanded }

    func body(content: Content) -> some View {
        content
            .onChange(of: store.pageRequest, initial: true) { openRequestedPage() }
            .onChange(of: isActive) { openRequestedPage() }
    }

    private func openRequestedPage() {
        guard isActive, let page = store.pageRequest else { return }
        store.pageRequest = nil
        navigation.paths[tab, default: []].append(page)
    }
}

extension AppStore {
    /// The album a song is on, with whatever is known about it so far.
    func albumPage(for song: Song) -> Album? {
        if let album = albums.first(where: { $0.id == song.albumId }) { return album }
        if let id = song.albumId, let namespace = downloadNamespace,
            let album = downloads.savedAlbum(id, namespace: namespace)
        {
            return album
        }
        return Album(song: song)
    }

    /// The artist a song is by, asking the server when the song doesn't say.
    func artistPage(for song: Song) async throws -> Artist {
        let known = artists.first { $0.name.localizedCaseInsensitiveCompare(song.artistName) == .orderedSame }
        var id = song.albumArtists?.compactMap(\.id).first ?? albumPage(for: song)?.artistId ?? known?.id
        var failure: (any Error)?
        if id == nil, let albumID = song.albumId, let api {
            do { id = try await api.album(albumID).artistId } catch { failure = error }
        }
        if id == nil, song.artistName == song.artist { id = song.artistId }
        guard let id, !id.isEmpty else {
            throw failure ?? DownloadFailure("This song has no linked artist on your server.")
        }
        return artists.first { $0.id == id } ?? Artist(id: id, name: song.artistName)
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
