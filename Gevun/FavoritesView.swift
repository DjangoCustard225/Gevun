import SwiftUI
import GevunCore

/// Songs, albums and artists the user has favourited on the server, one kind at a time.
/// The last list loaded is kept on the device, so it opens instantly and works offline.
struct FavoritesView: View {
    private enum Kind: String, CaseIterable, Identifiable {
        case songs = "Songs", albums = "Albums", artists = "Artists"
        var id: Self { self }
    }

    private enum Order: String, CaseIterable, Identifiable {
        case recent, title, artist
        var id: Self { self }
        var title: String {
            switch self {
            case .recent: "Recently Added"
            case .title: "Title"
            case .artist: "Artist"
            }
        }
    }

    @Environment(AppStore.self) private var store
    @AppStorage(PreferenceKey.favoritesOrder) private var order = Order.recent
    @State private var favorites: Favorites?
    @State private var message: String?
    @State private var loading = true
    @State private var kind = Kind.songs

    // Items unfavourited from this page disappear straight away.
    private var songs: [Song] {
        sorted((favorites?.song ?? []).filter { store.isFavorite($0.id, starred: $0.starred) }) {
            ($0.starred, $0.title, $0.artistName)
        }
    }
    private var albums: [Album] {
        sorted((favorites?.album ?? []).filter { store.isFavorite($0.id, starred: $0.starred) }) {
            ($0.starred, $0.name, $0.artistName)
        }
    }
    private var artists: [Artist] {
        sorted((favorites?.artist ?? []).filter { store.isFavorite($0.id, starred: $0.starred) }) {
            ($0.starred, $0.name, $0.name)
        }
    }
    var body: some View {
        // Only the list on screen is filtered and sorted, and only once per update.
        let songs = kind == .songs ? self.songs : []
        let albums = kind == .albums ? self.albums : []
        let artists = kind == .artists ? self.artists : []
        let isEmpty =
            switch kind {
            case .songs: songs.isEmpty
            case .albums: albums.isEmpty
            case .artists: artists.isEmpty
            }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Favorites", selection: $kind) {
                    ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if let message {
                    ErrorState(message: message) { Task { await load() } }
                } else if loading && favorites == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(16)
                } else if isEmpty {
                    ContentUnavailableView(
                        "No favorite \(kind.rawValue.lowercased())", systemImage: "heart",
                        description: Text("Use Add to Favorites in a menu to keep them here."))
                } else {
                    switch kind {
                    case .songs: SongList(songs: songs)
                    case .albums: AlbumGrid(albums: albums)
                    case .artists: ArtistList(artists: artists)
                    }
                }
            }
            .scrollPageContent()
        }
        .navigationTitle("Favorites")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if kind == .songs && !songs.isEmpty {
                        Section { PlayActions(songs: songs) }
                    }
                    Section("Sort By") {
                        Picker("Sort By", selection: $order) {
                            ForEach(Order.allCases) { Text($0.title).tag($0) }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }.accessibilityLabel("Favorites options")
            }
        }
        .pageBackground()
        .task(id: "\(store.sessionID):\(store.downloads.connected)") { await load() }
        .refreshable { await load() }
        .sharePresentation()
    }

    /// Orders a list by the chosen sort. `fields` gives each item's favourited date, title and artist.
    private func sorted<Item>(_ items: [Item], by fields: (Item) -> (String?, String, String)) -> [Item] {
        items.sorted { lhs, rhs in
            let a = fields(lhs)
            let b = fields(rhs)
            switch order {
            // ISO 8601 dates in one format sort correctly as text.
            case .recent: return (a.0 ?? "") > (b.0 ?? "")
            case .title: return a.1.localizedStandardCompare(b.1) == .orderedAscending
            case .artist:
                if a.2 != b.2 { return a.2.localizedStandardCompare(b.2) == .orderedAscending }
                return a.1.localizedStandardCompare(b.1) == .orderedAscending
            }
        }
    }

    private func load() async {
        guard let api = store.api else { return }
        let namespace = DownloadKey.namespace(for: api.instance)
        loading = true
        defer { loading = false }
        if favorites == nil {
            favorites = await ServerCache.shared.load(Favorites.self, name: "favorites", namespace: namespace)
        }
        guard store.downloads.connected else {
            if favorites == nil { message = "Connect to your server to see your favorites." }
            return
        }
        do {
            let value = try await api.favorites()
            guard store.api === api, !Task.isCancelled else { return }
            favorites = value
            message = nil
            await ServerCache.shared.save(value, name: "favorites", namespace: namespace)
        } catch {
            guard store.api === api, !Task.isCancelled else { return }
            if favorites == nil { message = friendlyError(error) }
        }
    }
}
