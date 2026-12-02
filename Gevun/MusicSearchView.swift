import SwiftUI
import GevunCore

struct MusicSearchView: View {
    @Environment(AppStore.self) private var store
    @Binding var query: String
    @State private var results = SearchResults()
    @State private var filter = SearchFilter.all
    @State private var loading = false
    @State private var message: String?
    @State private var revision = UUID()
    @State private var offsets = (albums: 0, artists: 0, songs: 0)
    @State private var hasMore = false
    /// Offline, results come from downloaded music instead of the server.
    @State private var searchedDownloads = false
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private enum SearchFilter: String, CaseIterable {
        case all = "All", albums = "Albums", artists = "Artists", songs = "Tracks"
    }

    var body: some View {
        Group {
            if term.isEmpty {
                // Centered on the page rather than pinned to the top of a scroll view.
                ContentUnavailableView(
                    "Search your library", systemImage: "magnifyingglass",
                    description: Text("Find albums, artists, and tracks."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("Search filter", selection: $filter) {
                            ForEach(SearchFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented)
                        if searchedDownloads {
                            Label("Offline · showing downloaded music", systemImage: "arrow.down.circle")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if let message { ErrorState(message: message) { Task { await search(more: false) } } }
                        if !results.isEmpty { resultContent }
                        if loading {
                            ProgressView().accessibilityLabel("Searching").frame(maxWidth: .infinity).padding(
                                .vertical, 20)
                        } else if message == nil && visibleResultsEmpty {
                            ContentUnavailableView.search(text: term)
                        }
                        if hasMore && message == nil {
                            ScrollPaginationTrigger(enabled: !loading) { await search(more: true) }
                                .id(
                                    "\(term):\(filter.rawValue):\(results.albums.count):\(results.artists.count):\(results.songs.count)"
                                )
                        }
                    }.scrollPageContent(vertical: 16)
                }
            }
        }
        .navigationTitle("Search").pageBackground()
        .task(id: "\(term):\(store.downloads.connected)") {
            revision = UUID()
            results = SearchResults()
            message = nil
            offsets = (0, 0, 0)
            hasMore = false
            guard !term.isEmpty else {
                loading = false
                return
            }
            loading = true
            do {
                try await Task.sleep(for: .milliseconds(350))
                try Task.checkCancellation()
                await search(more: false)
            } catch { /* Superseded keystrokes are intentionally cancelled. */  }
        }
        .sharePresentation()
    }

    private var visibleResultsEmpty: Bool {
        switch filter {
        case .all: results.isEmpty
        case .albums: results.albums.isEmpty
        case .artists: results.artists.isEmpty
        case .songs: results.songs.isEmpty
        }
    }
    @ViewBuilder private var resultContent: some View {
        if (filter == .all || filter == .albums) && !results.albums.isEmpty {
            if filter == .all { SectionTitle(title: "Albums") }
            AlbumGrid(albums: results.albums, downloadedOnly: searchedDownloads)
        }
        if (filter == .all || filter == .artists) && !results.artists.isEmpty {
            if filter == .all { SectionTitle(title: "Artists") }
            ArtistList(artists: results.artists, divided: false)
        }
        if (filter == .all || filter == .songs) && !results.songs.isEmpty {
            if filter == .all { SectionTitle(title: "Tracks") }
            SongList(songs: results.songs, dividerInset: 0)
        }
    }

    private func search(more: Bool) async {
        guard let api = store.api, !term.isEmpty else { return }
        if more && loading { return }
        searchedDownloads = !store.downloads.connected
        if searchedDownloads {
            results = searchDownloads(term, namespace: DownloadKey.namespace(for: api.instance))
            hasMore = false
            loading = false
            message = nil
            return
        }
        let term = term
        let token = UUID()
        revision = token
        loading = true
        message = nil
        defer { if revision == token { loading = false } }
        let old = more ? results : SearchResults()
        let offset = more ? offsets : (0, 0, 0)
        do {
            let page = try await api.search(term, albumOffset: offset.0, artistOffset: offset.1, songOffset: offset.2)
            guard !Task.isCancelled, revision == token, self.term == term, store.api === api else { return }
            let albums = (old.albums + page.albums).uniqued()
            let artists = (old.artists + page.artists).uniqued()
            let songs = (old.songs + page.songs).uniqued()
            results = SearchResults(album: albums, artist: artists, song: songs)
            offsets = (offset.0 + page.albums.count, offset.1 + page.artists.count, offset.2 + page.songs.count)
            hasMore =
                [page.albums.count, page.artists.count, page.songs.count].contains(NavidromeAPI.searchPageSize)
                && (albums.count + artists.count + songs.count > old.albums.count + old.artists.count + old.songs.count)
        } catch { if !Task.isCancelled, revision == token { message = friendlyError(error) } }
    }

    /// Downloaded songs and albums whose title, artist or album match every word typed.
    private func searchDownloads(_ term: String, namespace: String) -> SearchResults {
        let words = term.split(separator: " ").map(String.init)
        func matches(_ fields: [String?]) -> Bool {
            let text = fields.compactMap { $0 }.joined(separator: " ")
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
        let songs = store.downloads.copies(namespace: namespace).map(\.song)
            .filter { matches([$0.title, $0.artistName, $0.album]) }
        let albums = store.downloads.downloadedAlbums(namespace: namespace)
            .filter { matches([$0.name, $0.artistName]) }
        return SearchResults(album: albums, song: songs)
    }
}
