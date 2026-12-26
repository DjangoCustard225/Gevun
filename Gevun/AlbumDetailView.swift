import SwiftUI
import GevunCore

struct AlbumDetailView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    private var player: PlayerStore { store.player }
    let album: Album
    var downloadedOnly = false
    @State private var detail: Album?
    @State private var songs: [Song] = []
    @State private var loading = true
    @State private var message: String?
    @State private var revision = UUID()
    /// The last load that finished, so returning from a page pushed on top doesn't load again.
    @State private var loadedKey: String?
    private var loadKey: String { "\(store.sessionID):\(album.id)" }
    /// True while the page shows only this device's songs because the server couldn't be reached.
    @State private var showingSaved = false
    @Environment(\.roomyLayout) private var roomy
    @State private var motion: MotionArtworkStore.Clip?

    /// Starts with the album as it was `known` on an earlier visit.
    init(album: Album, downloadedOnly: Bool = false, known: Album? = nil) {
        self.album = album
        self.downloadedOnly = downloadedOnly
        guard !downloadedOnly, let known else { return }
        _detail = State(initialValue: known)
        _songs = State(initialValue: known.songs)
        _loading = State(initialValue: false)
    }

    private var displayedAlbum: Album { detail ?? album }
    private var metadata: String {
        [
            (displayedAlbum.genre ?? album.genre)?.trimmingCharacters(in: .whitespacesAndNewlines),
            (displayedAlbum.year ?? album.year).map(String.init),
        ]
        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private var artist: Artist? {
        let credits = displayedAlbum.artists ?? album.artists ?? []
        let ids = [displayedAlbum.artistId, album.artistId] + credits.map(\.id)
        guard
            let id = ids.compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) })
                .first(where: { !$0.isEmpty })
        else { return nil }
        return store.artists.first { $0.id == id }
            ?? Artist(id: id, name: credits.first { $0.id == id }?.name ?? displayedAlbum.artistName)
    }
    private var hasMultipleDiscs: Bool { songs.contains { ($0.discNumber ?? 1) > 1 } }

    var body: some View {
        ArtworkPage(cover: .cover(displayedAlbum.coverArt ?? album.coverArt)) { alignment in
            heading(alignment)
            PlaybackButtons(kind: "album", songs: songs, alignment: alignment) {
                FavoriteCircle(id: album.id, starred: displayedAlbum.starred, kind: .album)
            }
        } content: {
            if let message { ErrorState(message: message) { Task { await load() } } }
            if loading {
                ProgressView().accessibilityLabel("Loading album")
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
            } else if detail != nil && songs.isEmpty {
                ContentUnavailableView("No tracks available", systemImage: "music.note")
            }
            if !songs.isEmpty { trackList }
        }
        .task(id: songs.first?.id) {
            let found = await store.motionArtwork.expect(songs.first)
            // Apple Music shows the square clip here on iPad.
            if roomy, !Task.isCancelled { motion = found?.square }
        }
        .environment(\.coverMotion, motion)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                // Grouped like the playlist page's menu: playback, collections, then sharing and saving.
                Menu("Album actions", systemImage: "ellipsis") {
                    Section {
                        PlayActions(songs: songs)
                        QueueActions(songs: songs)
                    }
                    Section {
                        AddToPlaylistMenu(songs: songs)
                    }
                    Section {
                        ServerShareButton(ids: [album.id])
                        Button("Download", systemImage: "arrow.down.circle") {
                            if let instance = store.api?.instance {
                                store.downloadSelection = DownloadSelection(
                                    songs: songs, album: displayedAlbum, instance: instance)
                            }
                        }
                    }
                }
                .disabled(songs.isEmpty)
            }
        }
        .task(id: loadKey) { if loadedKey != loadKey { await load() } }
        .onChange(of: store.downloads.connected) { _, connected in
            if connected && showingSaved && !downloadedOnly { Task { await load() } }
        }
        .onChange(of: store.downloads.savedKeys) { _, _ in
            if downloadedOnly, let namespace = store.downloadNamespace {
                songs = store.downloads.savedSongs(albumID: album.id, namespace: namespace)
            }
        }
        .sharePresentation()
    }

    private func heading(_ alignment: HorizontalAlignment) -> some View {
        // Spaced and sized like Apple Music's album header.
        VStack(alignment: alignment, spacing: 0) {
            Text(displayedAlbum.name).collectionTitle()
            if let artist {
                NavigationLink(value: LibraryPage.artist(artist)) {
                    Text(displayedAlbum.artistName).font(.title3).foregroundStyle(.primary.opacity(0.9))
                }.buttonStyle(.plain).padding(.top, 4).accessibilityHint("Open artist page")
            } else {
                Text(displayedAlbum.artistName).font(.title3).foregroundStyle(.primary.opacity(0.9)).padding(.top, 4)
            }
            if !metadata.isEmpty {
                Text(metadata).font(.footnote.weight(.semibold)).foregroundStyle(.primary.opacity(0.6))
                    .padding(.top, 10)
            }
        }.collectionHeading(alignment)
    }

    private var trackList: some View {
        let multipleDiscs = hasMultipleDiscs
        let albumArtist = displayedAlbum.artistName
        return LazyVStack(alignment: .leading, spacing: 0) {
            RowDivider()
            ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                VStack(alignment: .leading, spacing: 0) {
                    if multipleDiscs, index == 0 || songs[index - 1].discNumber != song.discNumber {
                        Text("DISC \(song.discNumber ?? 1)").font(.caption.weight(.semibold)).tracking(1.5)
                            .foregroundStyle(theme.secondary).padding(.top, 18).padding(.bottom, 8)
                    }
                    AlbumTrackRow(
                        song: song, number: song.track ?? index + 1,
                        showArtist: song.artistName != albumArtist
                    ) {
                        player.play(songs, at: index)
                    }
                    RowDivider(inset: AlbumTrackRow.dividerInset)
                }
            }
            Text(songs.summary).font(.caption).foregroundStyle(theme.secondary).padding(.top, 20)
        }
    }

    private func load() async {
        guard let api = store.api else { return }
        let token = UUID()
        revision = token
        loading = songs.isEmpty
        message = nil
        let key = loadKey
        defer {
            if revision == token {
                loading = false
                // Coming back to the page doesn't load it again, unless this load failed or was interrupted.
                if !Task.isCancelled, message == nil { loadedKey = key }
            }
        }
        let namespace = DownloadKey.namespace(for: api.instance)
        let saved = store.downloads.savedSongs(albumID: album.id, namespace: namespace)
        if downloadedOnly || !store.downloads.connected {
            detail = store.downloads.savedAlbum(album.id, namespace: namespace) ?? album
            songs = saved
            showingSaved = !downloadedOnly
            if saved.isEmpty {
                message = "No songs from this album are downloaded. Connect to your server to load them."
            }
            return
        }
        do {
            let value = try await api.album(album.id)
            guard !Task.isCancelled, revision == token, store.api === api else { return }
            if detail != value { detail = value }
            let latest = value.songs
            if songs != latest { songs = latest }
            store.pages[album: album.id] = value
            showingSaved = false
        } catch {
            if !Task.isCancelled, revision == token, store.api === api {
                if !saved.isEmpty {
                    detail = store.downloads.savedAlbum(album.id, namespace: namespace) ?? album
                    songs = saved
                    showingSaved = true
                } else if songs.isEmpty {
                    message = friendlyError(error)
                }
            }
        }
    }
}

/// A numbered track row, shared by album and playlist pages.
struct AlbumTrackRow: View {
    /// Lines dividers up with the title, past the track number.
    static let dividerInset: CGFloat = 38
    @Environment(\.appTheme) private var theme
    @Environment(\.roomyLayout) private var roomy
    let song: Song
    let number: Int
    let showArtist: Bool
    /// Adds "Remove from Playlist" to the row's menu.
    var remove: (() -> Void)? = nil
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: action) {
                HStack(spacing: 10) {
                    PlayingMark(songID: song.id) {
                        Text(String(number)).foregroundStyle(theme.secondary).monospacedDigit()
                    }.font(.body).frame(width: 28)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(song.title).font(.body).foregroundStyle(.primary).lineLimit(2)
                        if showArtist {
                            Text(song.artistName).font(.caption).foregroundStyle(theme.secondary).lineLimit(1)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    DownloadedMark(songID: song.id)
                    Text(TimeLabel.clock(Double(song.duration ?? 0))).font(roomy ? .subheadline : .caption)
                        .monospacedDigit()
                        .foregroundStyle(theme.secondary)
                    // 54-point rows, as in Apple Music.
                }.frame(minHeight: 46).contentShape(Rectangle()).padding(.vertical, 4)
            }.buttonStyle(.card)
            SongMenu(song: song) { SongActions(song: song, remove: remove) }
        }
    }
}
