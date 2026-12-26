import SwiftUI
import GevunCore

struct MusicSearchView: View {
    @Environment(AppStore.self) private var store
    @Environment(AppNavigation.self) private var navigation
    @FocusState private var focused: Bool
    @State private var browser = GenreBrowser()
    @Binding var query: String
    @State private var results = SearchResults()
    @State private var filter = SearchFilter.all
    @State private var loading = false
    @State private var message: String?
    @State private var revision = UUID()
    @State private var offsets = (albums: 0, artists: 0, songs: 0)
    @State private var hasMore = false
    /// What `results` are for, so coming back from a page doesn't search again.
    @State private var searched: String?
    /// Offline, results come from downloaded music instead of the server.
    @State private var searchedDownloads = false
    private var searchKey: String { "\(store.sessionID):\(store.downloads.connected):\(term)" }
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private enum SearchFilter: String, CaseIterable {
        case all = "All", albums = "Albums", artists = "Artists", songs = "Tracks"
    }

    var body: some View {
        @Bindable var navigation = navigation
        Group {
            if term.isEmpty, !browser.genres.isEmpty {
                ScrollView { GenreTiles(browser: browser).scrollPageContent() }.steadyBottom()
                    .refreshable { await browser.load(from: store) }
            } else if term.isEmpty, let message = browser.message {
                ScrollView {
                    ErrorState(message: message) { Task { await browser.load(from: store) } }.scrollPageContent()
                }.steadyBottom()
            } else if term.isEmpty, browser.loading {
                ProgressView().accessibilityLabel("Loading genres").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if term.isEmpty {
                // Centered on the page rather than pinned to the top of a scroll view.
                ContentUnavailableView(
                    "Search your library", systemImage: "magnifyingglass",
                    description: Text("Find albums, artists, and tracks."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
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
                            ContentUnavailableView.search(text: term).padding(.top, 24)
                        }
                        if hasMore && message == nil {
                            ScrollPaginationTrigger(enabled: !loading) { await search(more: true) }
                                .id(
                                    "\(term):\(filter.rawValue):\(results.albums.count):\(results.artists.count):\(results.songs.count)"
                                )
                        }
                    }.scrollPageContent(vertical: 16)
                }.steadyBottom()
            }
        }
        .navigationTitle("Search").navigationBarTitleDisplayMode(.large).pageBackground()
        .searchable(
            text: $query, isPresented: $navigation.searching, placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Artists, Albums, Songs"
        )
        .searchScopes($filter, activation: .onTextEntry) {
            ForEach(SearchFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .searchFocused($focused)
        .task(id: navigation.searchRequested) {
            guard navigation.searchRequested else { return }
            // The field can only take the cursor once its tab is on screen.
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
            navigation.searching = true
            focused = true
            navigation.searchRequested = false
        }
        .task(id: "\(store.sessionID):\(store.downloads.connected)") { await browser.load(from: store) }
        // Another server's results can't be opened.
        .onChange(of: store.sessionID) { results = SearchResults() }
        .task(id: searchKey) {
            guard searched != searchKey else { return }
            searched = nil
            revision = UUID()
            message = nil
            offsets = (0, 0, 0)
            hasMore = false
            guard !term.isEmpty else {
                results = SearchResults()
                loading = false
                return
            }
            // The last results stay until the new ones are there, so the page doesn't go blank at every letter.
            loading = true
            do {
                try await Task.sleep(for: .milliseconds(200))
                try Task.checkCancellation()
                await search(more: false)
                if !Task.isCancelled, message == nil { searched = searchKey }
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
        } catch {
            guard !Task.isCancelled, revision == token else { return }
            results = old
            message = friendlyError(error)
        }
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
