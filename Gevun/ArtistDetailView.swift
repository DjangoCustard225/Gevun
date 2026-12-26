import SwiftUI
import GevunCore

struct ArtistDetailView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.roomyLayout) private var roomy
    let artist: Artist
    /// The height of a name on one line.
    @ScaledMetric(relativeTo: .largeTitle) private var nameHeight: CGFloat = 41
    /// Whether the lettering has to be downloaded, so the name shows until it's there.
    @State private var logoIsLate = false
    @State private var detail: Artist?
    @State private var info: ArtistInfo?
    @State private var biography: String?
    @State private var showsAbout = false
    @State private var loading = true
    @State private var infoLoading = true
    @State private var message: String?
    @State private var infoFailed = false
    @State private var revision = UUID()
    /// The last load that finished, so returning from a page pushed on top doesn't load again.
    @State private var loadedKey: String?
    private var loadKey: String { "\(store.sessionID):\(artist.id)" }
    @State private var topSongs: [Song] = []
    @State private var topSongsLoading = true
    /// True while the page shows only downloaded albums because the server couldn't be reached.
    @State private var showingSaved = false

    @State private var shelves = Discography([], artistID: "", artistName: "")
    @State private var starting = false

    /// Starts with what was `known` about the artist on an earlier visit.
    init(artist: Artist, known: PageCache.ArtistPage? = nil) {
        self.artist = artist
        guard let known else { return }
        if let detail = known.detail {
            _detail = State(initialValue: detail)
            _shelves = State(initialValue: Self.shelves(of: detail, artist: artist))
            _loading = State(initialValue: false)
        }
        if let songs = known.topSongs {
            _topSongs = State(initialValue: songs)
            _topSongsLoading = State(initialValue: false)
        }
        if let info = known.info {
            _info = State(initialValue: info)
            _biography = State(initialValue: known.biography)
            _infoLoading = State(initialValue: false)
        }
    }

    private var name: String { detail?.name ?? artist.name }
    private var related: [Artist] { info?.relatedArtists(excluding: artist.id) ?? [] }
    private var hasAlbums: Bool { !shelves.own.isEmpty || !shelves.appearsOn.isEmpty }

    /// The artist with the picture the server has, which a link from a song doesn't know.
    private var pictured: Artist {
        guard artist.coverArt == nil, let id = detail?.coverArt else { return artist }
        return Artist(id: artist.id, name: artist.name, coverArt: id)
    }

    /// Colours taken from the photo, as Apple Music does.
    private var look: AppTheme? { store.artistPictures.look(artist) }

    var body: some View {
        ArtworkPage(cover: .artist(pictured)) { alignment in
            header(alignment)
        } content: {
            VStack(alignment: .leading, spacing: 34) {
                let latest = shelves.own.count > 1 ? shelves.latest : nil
                let ranks = topSongsLoading || !topSongs.isEmpty
                if roomy, let latest, ranks {
                    HStack(alignment: .top, spacing: 20) {
                        LatestReleaseFeature(album: latest).frame(maxWidth: .infinity, alignment: .leading)
                        TopSongs(songs: topSongs, loading: topSongsLoading, columns: 1).frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 24) {
                        if let latest {
                            LatestRelease(album: latest)
                        } else if loading {
                            RoundedRectangle(cornerRadius: LatestRelease.radius, style: .continuous)
                                .fill((look ?? theme).surface)
                                .frame(height: LatestRelease.height).accessibilityHidden(true)
                        }
                        if ranks { TopSongs(songs: topSongs, loading: topSongsLoading) }
                    }
                }
                if let message { ErrorState(message: message) { Task { await load() } } }
                if loading { ProgressView().accessibilityLabel("Loading albums").frame(maxWidth: .infinity) }
                if !loading && !hasAlbums && message == nil {
                    ContentUnavailableView("No albums available", systemImage: "square.stack")
                }
                AlbumShelf(title: "Albums", albums: shelves.albums)
                AlbumShelf(title: "Singles & EPs", albums: shelves.singles)
                AlbumShelf(title: "Compilations", albums: shelves.compilations)
                AlbumShelf(title: "Appears On", albums: shelves.appearsOn, showsArtist: true)
                if !related.isEmpty { SimilarArtists(artists: related) }
            }
        }
        .environment(\.appTheme, look ?? theme)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Artist actions", systemImage: "ellipsis") {
                    Button("Shuffle All Songs", systemImage: "shuffle") { play(shuffle: true) }
                        .disabled(shelves.own.isEmpty)
                    FavoriteButton(id: artist.id, starred: detail?.starred ?? artist.starred, kind: .artist)
                }
            }
        }
        .sheet(isPresented: $showsAbout) {
            aboutSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .task(id: loadKey) { if loadedKey != loadKey { await load() } }
        .onChange(of: store.downloads.connected) { _, connected in
            if connected && showingSaved { Task { await load() } }
        }
        .sharePresentation()
    }

    // MARK: Heading

    private func header(_ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 13) {
            title.shadow(color: (look ?? theme).background.opacity(0.5), radius: 10).collectionHeading(alignment)
                // Taller ones reach further up the photo, so the buttons are always in the same place.
                .frame(height: alignment == .center ? nameHeight : nil, alignment: .bottom)
            GlassEffectContainer {
                HStack(spacing: 24) {
                    Button {
                        showsAbout = true
                    } label: {
                        GlassCircle(symbol: "info", side: 48)
                    }
                    .accessibilityLabel("About \(name)")
                    playButton
                    FavoriteToggle(id: artist.id, starred: detail?.starred ?? artist.starred, kind: .artist) {
                        // Fainter until it's a favorite.
                        GlassCircle(symbol: $0, side: 48, faint: $0 == "star")
                    }
                }.buttonStyle(.plain).foregroundStyle(look?.accent ?? .primary)
            }
        }
    }

    /// The artist's own lettering, as in Apple Music, or else the name.
    @ViewBuilder private var title: some View {
        let pictures = store.artistPictures, logo = pictures.logo(artist)
        ZStack(alignment: .bottom) {
            if let logo {
                let scale = min(294 / max(1, logo.size.width), 98 / max(1, logo.size.height))
                Image(uiImage: logo).resizable()
                    .frame(width: logo.size.width * scale, height: logo.size.height * scale)
                    .accessibilityLabel(name).transition(.opacity)
            } else {
                Text(name).font(.largeTitle.weight(.bold)).lineLimit(3).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                    // Lettering that's on this device takes a moment, too short to show the name first.
                    .opacity(!logoIsLate && pictures.awaitsLogo(artist) ? 0 : 1)
                    .transition(.opacity)
            }
        }
        .accessibilityAddTraits(.isHeader)
        .animation(.easeOut(duration: 0.2), value: logo)
        .task(id: pictures.logoURL(artist)) { await pictures.loadLogo(artist) }
        .task {
            guard (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
            withAnimation(.easeOut(duration: 0.2)) { logoIsLate = true }
        }
    }

    /// White or the lettering's colour on the photo's page, or else white on dark pages and black on light ones.
    private var playButton: some View {
        let light = colorScheme == .light && !store.artistPictures.hasPhoto(artist)
        let fill = look?.accent ?? (light ? .black : .white), symbol = look?.background ?? (light ? .white : .black)
        let empty = topSongsLoading || topSongs.isEmpty && shelves.own.isEmpty
        return Button {
            play(shuffle: false)
        } label: {
            Image(systemName: "play.fill").font(.system(size: 35)).foregroundStyle(symbol.opacity(empty ? 0.6 : 1))
                .opacity(starting ? 0 : 1)
                .overlay { if starting { ProgressView().tint(symbol) } }
                // A triangle looks centred slightly to the right.
                .offset(x: 2)
                .frame(width: 72, height: 72).contentShape(.circle)
                .glassEffect(.regular.tint(fill.opacity(empty ? 0.35 : 1)).interactive(!empty), in: .circle)
        }
        .disabled(empty || starting)
        .accessibilityLabel("Play \(name)")
        .accessibilityHint(topSongs.isEmpty ? "Plays all albums, the newest first" : "Plays the top songs")
        .accessibilityIdentifier("play-artist")
    }

    /// The top songs, or everything by the artist when the server can't rank them or to shuffle.
    private func play(shuffle: Bool) {
        if !shuffle, !topSongs.isEmpty {
            store.player.start(topSongs)
            return
        }
        guard !starting else { return }
        starting = true
        Task {
            await store.playAlbums(shelves.own, shuffle: shuffle)
            starting = false
        }
    }

    // MARK: About

    private var aboutSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(name).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                aboutText
                if info?.lastFMURL != nil || info?.musicBrainzURL != nil {
                    HStack(spacing: 24) { profileLinks }
                        .font(.subheadline.weight(.medium)).foregroundStyle(theme.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 24)
            .frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .scrollEdgeEffectStyle(.soft, for: .all)
    }

    @ViewBuilder private var aboutText: some View {
        if let biography {
            Text(verbatim: biography).font(.body).lineSpacing(5).textSelection(.enabled)
        } else if infoLoading {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading artist details…").foregroundStyle(theme.secondary)
            }
        } else if infoFailed {
            HStack {
                Text("Artist details couldn’t load.").foregroundStyle(theme.secondary)
                Spacer()
                Button("Retry") { Task { await retryInfo() } }.fontWeight(.semibold)
            }
        } else {
            Text(
                showingSaved
                    ? "Connect to your server for artist details."
                    : "No artist description available from your server."
            ).foregroundStyle(theme.secondary)
        }
    }

    @ViewBuilder private var profileLinks: some View {
        if let url = info?.lastFMURL {
            Link(destination: url) { Label("Last.fm", systemImage: "arrow.up.right").frame(minHeight: 36) }
                .accessibilityHint("Open the artist’s Last.fm profile")
        }
        if let url = info?.musicBrainzURL {
            Link(destination: url) { Label("MusicBrainz", systemImage: "arrow.up.right").frame(minHeight: 36) }
                .accessibilityHint("Open the artist’s MusicBrainz profile")
        }
    }

    // MARK: Loading

    private func load() async {
        guard let api = store.api else { return }
        let token = UUID()
        revision = token
        let key = loadKey
        defer {
            // Coming back to the page doesn't load it again, unless this load failed or was interrupted.
            if revision == token, !Task.isCancelled, message == nil, !infoFailed { loadedKey = key }
        }
        // What's there already stays until it's known to have changed.
        loading = detail == nil
        infoLoading = info == nil
        message = nil
        infoFailed = false
        // An artist known to have none doesn't get the placeholder again.
        topSongsLoading = topSongs.isEmpty && store.pages[artist: artist.id]?.topSongs == nil
        showingSaved = !store.downloads.connected
        guard !showingSaved else {
            // Offline: this artist's downloaded albums, and nothing that needs the server.
            let namespace = DownloadKey.namespace(for: api.instance)
            let saved = store.downloads.downloadedAlbums(namespace: namespace).filter { album in
                album.artistId == artist.id || album.artists?.contains { $0.id == artist.id } == true
                    || album.artistName == artist.name
            }
            show(Artist(id: artist.id, name: artist.name, coverArt: artist.coverArt, album: saved))
            if saved.isEmpty { message = "Nothing by this artist is downloaded. Connect to your server to see more." }
            topSongs = []
            loading = false
            infoLoading = false
            topSongsLoading = false
            return
        }
        async let library: Void = loadAlbums(api, token: token)
        async let metadata: Void = loadInfo(api, token: token)
        async let popular: Void = loadTopSongs(api, token: token)
        _ = await (library, metadata, popular)
    }

    private func show(_ value: Artist) {
        guard detail != value else { return }
        detail = value
        shelves = Self.shelves(of: value, artist: artist)
    }

    private static func shelves(of value: Artist, artist: Artist) -> Discography {
        Discography(value.albums, artistID: artist.id, artistName: value.name)
    }

    /// Keeps what arrived for the next visit.
    private func keep(_ change: (inout PageCache.ArtistPage) -> Void) {
        var page = store.pages[artist: artist.id] ?? PageCache.ArtistPage()
        change(&page)
        store.pages[artist: artist.id] = page
    }

    private func retryInfo() async {
        guard let api = store.api else { return }
        infoFailed = false
        infoLoading = true
        await loadInfo(api, token: revision)
    }

    private func loadTopSongs(_ api: NavidromeAPI, token: UUID) async {
        // Optional extra: a failure just leaves the section out.
        let value = try? await api.topSongs(artist: artist.name, count: 50)
        guard isCurrent(api, token) else { return }
        if let value {
            if topSongs != value { topSongs = value }
            keep { $0.topSongs = value }
        }
        topSongsLoading = false
    }

    private func isCurrent(_ api: NavidromeAPI, _ token: UUID) -> Bool {
        !Task.isCancelled && store.api === api && revision == token
    }

    private func loadAlbums(_ api: NavidromeAPI, token: UUID) async {
        defer { if revision == token { loading = false } }
        do {
            let value = try await api.artist(artist.id)
            guard isCurrent(api, token) else { return }
            show(value)
            keep { $0.detail = value }
        } catch {
            guard isCurrent(api, token) else { return }
            if detail == nil { message = friendlyError(error) }
        }
    }

    /// Turning a long text with links into plain text takes a moment, so it's done off the main thread.
    @concurrent private static func biography(in info: ArtistInfo) async -> String? { info.description }

    private func loadInfo(_ api: NavidromeAPI, token: UUID) async {
        defer { if revision == token { infoLoading = false } }
        do {
            let value = try await api.artistInfo(artist.id)
            let text = await Self.biography(in: value)
            guard isCurrent(api, token) else { return }
            info = value
            biography = text
            keep {
                $0.info = value
                $0.biography = text
            }
        } catch {
            guard isCurrent(api, token) else { return }
            infoFailed = info == nil
        }
    }
}
