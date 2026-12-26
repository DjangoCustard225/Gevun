import SwiftUI
import GevunCore

/// Every genre on the server, with how many albums each has.
struct GenresView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    @State private var genres: [Genre] = []
    @State private var message: String?
    @State private var loading = true

    init(known: [Genre]? = nil) {
        _genres = State(initialValue: known ?? [])
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let message {
                    ErrorState(message: message) { Task { await load() } }
                } else if loading && genres.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(16)
                } else if genres.isEmpty {
                    ContentUnavailableView("No genres", systemImage: "guitars")
                }
                ForEach(genres) { genre in
                    NavigationLink(value: LibraryPage.genre(genre.value)) {
                        HStack {
                            Text(genre.value).font(.body).foregroundStyle(.primary).lineLimit(1)
                            Spacer()
                            if let count = genre.albumCount {
                                Text(count.counted("album")).font(.subheadline).foregroundStyle(theme.secondary)
                            }
                        }
                        .padding(.vertical, 14).contentShape(Rectangle())
                    }.buttonStyle(.card)
                    RowDivider()
                }
            }
            .scrollPageContent()
        }
        .steadyBottom()
        .navigationTitle("Genres")
        .pageBackground()
        .task(id: "\(store.sessionID):\(store.downloads.connected)") { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let api = store.api else { return }
        loading = true
        defer { loading = false }
        do {
            let value = try await api.genres()
            guard store.api === api, !Task.isCancelled else { return }
            let sorted = await value.sortedByName { $0.value }
            guard store.api === api, !Task.isCancelled else { return }
            if genres != sorted { genres = sorted }
            store.pages.genres = sorted
            message = nil
        } catch {
            guard store.api === api, !Task.isCancelled else { return }
            if genres.isEmpty { message = friendlyError(error) }
        }
    }
}

/// Albums in one genre, loaded a page at a time.
struct GenreAlbumsView: View {
    @Environment(AppStore.self) private var store
    let genre: String
    @State private var albums: [Album] = []
    /// How far into the server's list the loaded pages reach. Duplicates removed from `albums` still count.
    @State private var offset = 0
    @State private var more = true
    @State private var loading = false
    @State private var message: String?
    /// Whether albums kept from an earlier visit have been compared with the server's.
    @State private var checked = false

    /// Starts with the albums that were loaded on an earlier visit.
    init(genre: String, known: PageCache.GenrePage? = nil) {
        self.genre = genre
        guard let known else { return }
        _albums = State(initialValue: known.albums)
        _offset = State(initialValue: known.offset)
        _more = State(initialValue: known.more)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let message { ErrorState(message: message) { Task { await load(more: false) } } }
                AlbumGrid(albums: albums)
                if more && message == nil {
                    ScrollPaginationTrigger(enabled: !loading) { await load(more: !albums.isEmpty) }
                        .id("\(store.sessionID):\(albums.count)")
                }
                if loading { ProgressView().frame(maxWidth: .infinity).padding(16) }
                if !loading && !more && albums.isEmpty && message == nil {
                    ContentUnavailableView("No albums in \(genre)", systemImage: "square.stack")
                }
            }
            .scrollPageContent()
        }
        .steadyBottom()
        .navigationTitle(genre)
        .pageBackground()
        .task {
            guard !checked, !albums.isEmpty else { return }
            await check()
        }
        .refreshable { await load(more: false) }
        .sharePresentation()
    }

    /// Starts over if the genre's first albums aren't the ones kept from an earlier visit.
    private func check() async {
        guard let api = store.api, store.downloads.connected,
            let page = try? await api.albums(
                type: "byGenre", genre: genre, offset: 0, size: NavidromeAPI.albumPageSize),
            store.api === api, !Task.isCancelled, !loading
        else { return }
        checked = true
        let latest = page.uniqued()
        guard latest.map(\.id) != albums.prefix(latest.count).map(\.id) else { return }
        albums = latest
        offset = page.count
        more = page.count == NavidromeAPI.albumPageSize
        store.pages[genre: genre] = .init(albums: latest, offset: offset, more: more)
    }

    private func load(more next: Bool) async {
        guard let api = store.api, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let start = next ? offset : 0
            let page = try await api.albums(
                type: "byGenre", genre: genre, offset: start, size: NavidromeAPI.albumPageSize)
            guard store.api === api, !Task.isCancelled else { return }
            let merged = ((next ? albums : []) + page).uniqued()
            more = page.count == NavidromeAPI.albumPageSize && merged.count > (next ? albums.count : 0)
            albums = merged
            offset = start + page.count
            store.pages[genre: genre] = .init(albums: merged, offset: offset, more: more)
            message = nil
        } catch {
            guard store.api === api, !Task.isCancelled else { return }
            message = friendlyError(error)
        }
    }
}
