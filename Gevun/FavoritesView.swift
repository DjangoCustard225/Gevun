import SwiftUI
import GevunCore

/// Songs, albums and artists the user has favourited on the server, one kind at a time.
/// The last list loaded is kept on the device, so it opens instantly and works offline.
struct FavoritesView: View {
    private enum Kind: String, CaseIterable, Identifiable {
        case songs = "Songs", albums = "Albums", artists = "Artists"
        var id: Self { self }
    }

    enum Order: String, CaseIterable, Identifiable {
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
    @AppStorage(PreferenceKey.favoritesKind) private var kind = Kind.songs

    /// Sorted once when the lists or the order change, rather than with every update of the page.
    @State private var sorted = Sorted()

    struct Sorted: Sendable {
        var songs: [Song] = [], albums: [Album] = [], artists: [Artist] = []
    }

    /// The lists as they were last shown.
    struct Lists {
        let favorites: Favorites
        let sorted: Sorted
        let order: Order
    }

    init(known: Lists? = nil) {
        guard let known, known.order == order else { return }
        _favorites = State(initialValue: known.favorites)
        _sorted = State(initialValue: known.sorted)
        _loading = State(initialValue: false)
    }

    // Items unfavourited from this page disappear straight away.
    private var songs: [Song] { sorted.songs.filter { store.isFavorite($0.id, starred: $0.starred) } }
    private var albums: [Album] { sorted.albums.filter { store.isFavorite($0.id, starred: $0.starred) } }
    private var artists: [Artist] { sorted.artists.filter { store.isFavorite($0.id, starred: $0.starred) } }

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
                if let message {
                    ErrorState(message: message) { Task { await load() } }
                } else if loading && favorites == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(16)
                } else if isEmpty {
                    ContentUnavailableView(
                        "No favorite \(kind.rawValue.lowercased())", systemImage: "star",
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
        .steadyBottom()
        .safeAreaBar(edge: .top) {
            GlassPicker(title: "Favorites", options: Kind.allCases, selection: $kind, label: \.rawValue)
                .padding(.horizontal, 16).padding(.vertical, 6)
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
        .onChange(of: order) { Task { if let favorites { await show(favorites) } } }
        .refreshable { await load() }
        .sharePresentation()
    }

    /// Shows new lists, or the same ones in a new order.
    private func show(_ favorites: Favorites) async {
        let order = order
        let sorted = await Self.sort(favorites, by: order)
        guard !Task.isCancelled else { return }
        // The order was changed meanwhile.
        if order != self.order { return await show(favorites) }
        self.sorted = sorted
        self.favorites = favorites
        store.pages.favorites = Lists(favorites: favorites, sorted: sorted, order: order)
    }

    /// Comparing names takes a while in a long list, so it's done off the main thread.
    @concurrent private static func sort(_ favorites: Favorites, by order: Order) async -> Sorted {
        Sorted(
            songs: sort(favorites.song ?? [], by: order) { ($0.starred, $0.title, $0.artistName) },
            albums: sort(favorites.album ?? [], by: order) { ($0.starred, $0.name, $0.artistName) },
            artists: sort(favorites.artist ?? [], by: order) { ($0.starred, $0.name, $0.name) })
    }

    /// Orders a list by the chosen sort. `fields` gives each item's favourited date, title and artist.
    private nonisolated static func sort<Item>(
        _ items: [Item], by order: Order, fields: (Item) -> (String?, String, String)
    ) -> [Item] {
        items.map { ($0, fields($0)) }.sorted { lhs, rhs in
            let a = lhs.1
            let b = rhs.1
            switch order {
            // ISO 8601 dates in one format sort correctly as text.
            case .recent: return (a.0 ?? "") > (b.0 ?? "")
            case .title: return a.1.localizedStandardCompare(b.1) == .orderedAscending
            case .artist:
                if a.2 != b.2 { return a.2.localizedStandardCompare(b.2) == .orderedAscending }
                return a.1.localizedStandardCompare(b.1) == .orderedAscending
            }
        }.map(\.0)
    }

    private func load() async {
        guard let api = store.api else { return }
        let namespace = DownloadKey.namespace(for: api.instance)
        loading = true
        defer { loading = false }
        if favorites == nil {
            if let saved = await ServerCache.shared.load(Favorites.self, name: "favorites", namespace: namespace) {
                await show(saved)
            }
        }
        guard store.downloads.connected else {
            if favorites == nil { message = "Connect to your server to see your favorites." }
            return
        }
        do {
            let value = try await api.favorites()
            guard store.api === api, !Task.isCancelled else { return }
            await show(value)
            message = nil
            await ServerCache.shared.save(value, name: "favorites", namespace: namespace)
        } catch {
            guard store.api === api, !Task.isCancelled else { return }
            if favorites == nil { message = friendlyError(error) }
        }
    }
}
