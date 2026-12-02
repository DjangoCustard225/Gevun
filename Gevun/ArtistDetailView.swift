import SwiftUI
import GevunCore

struct ArtistDetailView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    let artist: Artist
    @State private var detail: Artist?
    @State private var info: ArtistInfo?
    @State private var biography: String?
    @State private var showsAbout = false
    @State private var loading = true
    @State private var infoLoading = true
    @State private var message: String?
    @State private var infoFailed = false
    @State private var revision = UUID()
    @State private var topSongs: [Song] = []
    @State private var topSongsLoading = true
    /// True while the page shows only downloaded albums because the server couldn't be reached.
    @State private var showingSaved = false

    private var albums: [Album] { detail?.albums ?? [] }
    private var related: [Artist] { info?.relatedArtists(excluding: artist.id) ?? [] }

    var body: some View {
        ArtworkPage(coverArt: detail?.coverArt ?? artist.coverArt, landscapeLayout: .banner) {
            VStack(spacing: 12) {
                Text(detail?.name ?? artist.name).font(.title2.weight(.bold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
                about
            }
        } content: {
            VStack(alignment: .leading, spacing: 24) {
                if topSongsLoading || !topSongs.isEmpty { topSongsSection }
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(title: "Albums")
                    if let message { ErrorState(message: message) { Task { await load() } } }
                    if loading { ProgressView().frame(maxWidth: .infinity).padding(16) }
                    if !loading && albums.isEmpty && message == nil {
                        ContentUnavailableView("No albums available", systemImage: "square.stack")
                    }
                    AlbumGrid(albums: albums)
                }
                if !related.isEmpty { relatedSection }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    FavoriteButton(id: artist.id, starred: detail?.starred ?? artist.starred, kind: .artist)
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(.white)
                }.accessibilityLabel("Artist actions")
            }
        }
        .sheet(isPresented: $showsAbout) {
            aboutSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .task(id: "\(store.sessionID):\(artist.id)") { await load() }
        .onChange(of: store.downloads.connected) { _, connected in
            if connected && showingSaved { Task { await load() } }
        }
        .sharePresentation()
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 8) {
            if biography != nil {
                Button {
                    showsAbout = true
                } label: {
                    aboutPreview
                }
                .buttonStyle(.plain)
                .accessibilityLabel("About \(detail?.name ?? artist.name)")
                .accessibilityHint("Open the full artist description")
            } else {
                aboutPreview
            }
            if info?.lastFMURL != nil || info?.musicBrainzURL != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 24) { profileLinks }
                    VStack(alignment: .leading, spacing: 8) { profileLinks }
                }.font(.caption.weight(.medium)).foregroundStyle(theme.secondary)
            }
        }
    }

    private var aboutPreview: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let biography {
                Text(verbatim: biography).font(.callout).foregroundStyle(theme.secondary)
                    .lineSpacing(3).lineLimit(4).multilineTextAlignment(.leading)
            } else if infoLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading artist details…").font(.subheadline).foregroundStyle(theme.secondary)
                }
            } else if showingSaved {
                Text("Connect to your server for artist details.")
                    .font(.subheadline).foregroundStyle(theme.secondary)
            } else if infoFailed {
                HStack {
                    Text("Artist details couldn’t load.").font(.subheadline).foregroundStyle(theme.secondary)
                    Spacer()
                    Button("Retry") { Task { await load() } }.font(.subheadline.weight(.semibold))
                }
            } else {
                Text("No artist description available from your server.")
                    .font(.subheadline).foregroundStyle(theme.secondary)
            }
        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
    }

    private var aboutSheet: some View {
        ScrollView {
            if let biography {
                Text(verbatim: biography).font(.body).lineSpacing(5).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 24)
                    .frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
        }
        .scrollEdgeEffectStyle(.soft, for: .all)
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

    /// The server's most played songs for this artist, five to a page, swiping sideways for the next five.
    /// Hidden when the server can't rank them.
    /// Sideways on a phone, each page shows two columns of five songs side by side.
    private var topSongColumns: Int { verticalSizeClass == .compact ? 2 : 1 }

    private var topSongsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(title: "Top Songs")
            if topSongsLoading {
                // Hold the section's space while the server ranks songs, so the albums below don't jump.
                HStack(alignment: .top, spacing: 24) {
                    ForEach(0..<topSongColumns, id: \.self) { _ in
                        VStack(spacing: 0) { ForEach(0..<5, id: \.self) { _ in placeholderRow } }
                    }
                }
                .accessibilityHidden(true)
            } else {
                topSongPages
            }
        }
    }

    private var topSongPages: some View {
        let size = 5 * topSongColumns
        let pages = stride(from: 0, to: topSongs.count, by: size).map { $0..<min($0 + size, topSongs.count) }
        return ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 40) {
                ForEach(pages, id: \.self) { page in
                    HStack(alignment: .top, spacing: 24) {
                        ForEach(0..<topSongColumns, id: \.self) { column in
                            let start = page.lowerBound + column * 5
                            VStack(spacing: 0) {
                                ForEach(start..<max(start, min(start + 5, page.upperBound)), id: \.self) { index in
                                    SongRow(song: topSongs[index]) { store.player.play(topSongs, at: index) }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .top)
                        }
                    }
                    // The container width already excludes the 20-point margins, so each page fills the
                    // content width exactly and the next page starts off screen.
                    .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .padding(.horizontal, -20)
    }

    /// Same footprint as a `SongRow`: 56-point cover, two lines, 4 points of padding above and below.
    private var placeholderRow: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: Theme.artworkCornerRadius).fill(theme.surface).frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(theme.surface).frame(width: 150, height: 12)
                Capsule().fill(theme.surface).frame(width: 90, height: 10)
            }
            Spacer()
        }
        .frame(minHeight: 44).padding(.vertical, 4)
    }

    private var relatedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Similar artists")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(related) { value in
                        NavigationLink {
                            ArtistDetailView(artist: value)
                        } label: {
                            VStack(spacing: 8) {
                                ArtworkView(id: value.coverArt, size: 300, cornerRadius: 56)
                                    .frame(width: 112, height: 112).clipShape(Circle())
                                Text(value.name).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                                    .lineLimit(2).frame(width: 112)
                            }.foregroundStyle(.primary)
                        }.buttonStyle(.plain)
                    }
                }
            }.contentMargins(.horizontal, 20, for: .scrollContent)
                .padding(.horizontal, -20).scrollEdgeEffectStyle(.soft, for: .all)
        }
    }

    private func load() async {
        guard let api = store.api else { return }
        let token = UUID()
        revision = token
        detail = nil
        info = nil
        biography = nil
        loading = true
        infoLoading = true
        message = nil
        infoFailed = false
        topSongs = []
        topSongsLoading = true
        showingSaved = !store.downloads.connected
        guard !showingSaved else {
            // Offline: this artist's downloaded albums, and nothing that needs the server.
            let namespace = DownloadKey.namespace(for: api.instance)
            let saved = store.downloads.downloadedAlbums(namespace: namespace).filter { album in
                album.artistId == artist.id || album.artists?.contains { $0.id == artist.id } == true
                    || album.artistName == artist.name
            }
            detail = Artist(id: artist.id, name: artist.name, coverArt: artist.coverArt, album: saved)
            if saved.isEmpty { message = "Nothing by this artist is downloaded. Connect to your server to see more." }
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

    private func loadTopSongs(_ api: NavidromeAPI, token: UUID) async {
        // Optional extra: a failure just leaves the section out.
        let value = try? await api.topSongs(artist: artist.name)
        guard isCurrent(api, token) else { return }
        topSongs = value ?? []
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
            detail = value
        } catch {
            guard isCurrent(api, token) else { return }
            message = friendlyError(error)
        }
    }

    private func loadInfo(_ api: NavidromeAPI, token: UUID) async {
        defer { if revision == token { infoLoading = false } }
        do {
            let value = try await api.artistInfo(artist.id)
            guard isCurrent(api, token) else { return }
            info = value
            biography = value.description
        } catch {
            guard isCurrent(api, token) else { return }
            infoFailed = true
        }
    }
}
