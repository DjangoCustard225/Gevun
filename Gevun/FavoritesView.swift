import SwiftUI
import GevunCore

/// Songs, albums and artists the user has favourited on the server, one kind at a time.
struct FavoritesView: View {
    private enum Kind: String, CaseIterable, Identifiable {
        case songs = "Songs", albums = "Albums", artists = "Artists"
        var id: Self { self }
    }

    @Environment(AppStore.self) private var store
    @State private var favorites: Favorites?
    @State private var message: String?
    @State private var loading = true
    @State private var kind = Kind.songs

    // Items unfavourited from this page disappear straight away.
    private var songs: [Song] { (favorites?.song ?? []).filter { store.isFavorite($0.id, starred: $0.starred) } }
    private var albums: [Album] { (favorites?.album ?? []).filter { store.isFavorite($0.id, starred: $0.starred) } }
    private var artists: [Artist] {
        (favorites?.artist ?? []).filter { store.isFavorite($0.id, starred: $0.starred) }
    }
    private var isEmpty: Bool {
        switch kind {
        case .songs: songs.isEmpty
        case .albums: albums.isEmpty
        case .artists: artists.isEmpty
        }
    }

    var body: some View {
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
            if kind == .songs && !songs.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        PlayActions(songs: songs)
                    } label: {
                        Image(systemName: "ellipsis")
                    }.accessibilityLabel("Favorite songs actions")
                }
            }
        }
        .pageBackground()
        .task(id: store.sessionID) { await load() }
        .listeningLinkPresentation()
    }

    private func load() async {
        guard let api = store.api else { return }
        loading = true
        defer { loading = false }
        do {
            let value = try await api.favorites()
            guard store.api === api, !Task.isCancelled else { return }
            favorites = value
            message = nil
        } catch {
            guard store.api === api, !Task.isCancelled else { return }
            if favorites == nil { message = friendlyError(error) }
        }
    }
}
