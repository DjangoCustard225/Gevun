import AVKit
import MediaPlayer
import SwiftUI
import GevunCore

/// Lyrics or the queue, shown beside the player when there's room and as a sheet when there isn't.
enum PlayerPanel: Equatable {
    case lyrics, queue
}

private enum PlayerSheet: Equatable, Identifiable {
    case lyrics, queue
    case album(Album)
    case artist(Artist)
    var id: String {
        switch self {
        case .lyrics: "lyrics"
        case .queue: "queue"
        case .album(let album): "album:\(album.id)"
        case .artist(let artist): "artist:\(artist.id)"
        }
    }
}

struct NowPlayingView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    private var player: PlayerStore { store.player }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let safeAreaInsets: EdgeInsets
    let motion: PlayerDismissalMotion
    let onClose: (CGFloat) -> Void
    @ScaledMetric(relativeTo: .body) private var metadataHeight: CGFloat = 94
    @ScaledMetric(relativeTo: .caption) private var playbackErrorHeight: CGFloat = 76
    @State private var presentedSheet: PlayerSheet?
    @State private var openingArtist = false
    @State private var artistTask: Task<Void, Never>?
    @State private var artistError: String?
    /// The panel open beside the player, on screens wide enough to show one.
    @State private var panel: PlayerPanel?
    @State private var panelsFit = false

    var body: some View {
        GeometryReader { geometry in
            let landscape = geometry.size.width > geometry.size.height
            ZStack(alignment: .bottom) {
                PlayerBackdrop()
                if landscape {
                    if let song = interface.current { landscapeLayout(song, in: geometry.size) }
                } else {
                    if let song = interface.current { portraitLayout(song, in: geometry.size) }
                    bottomControls
                        .padding(.horizontal, 20).frame(maxWidth: 664)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, safeAreaInsets.bottom + 12)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .modifier(PlayerSurfaceMotion(motion: motion, reduceMotion: reduceMotion))
            .onAppear { motion.resize(height: geometry.size.height) }
            .onChange(of: geometry.size.height) { _, height in motion.resize(height: height) }
            .onChange(of: geometry.size, initial: true) { _, size in
                panelsFit = size.width > size.height && size.width >= 900
                if !panelsFit { panel = nil }
            }
        }
        .contentShape(Rectangle())
        .onChange(of: reduceMotion) { _, _ in motion.interrupt() }
        .onChange(of: presentedSheet) { _, sheet in
            if sheet != nil {
                artistTask?.cancel()
                motion.interrupt()
            }
        }
        .onChange(of: interface.currentID) { _, _ in artistTask?.cancel() }
        .onChange(of: panel) { _, panel in
            if panel == nil { motion.scrollingRegion = nil }
        }
        // Lyrics or the queue asked for from the mini player, once the layout knows if a panel fits.
        .task(id: store.playerPanelRequest) {
            guard let request = store.playerPanelRequest else { return }
            await Task.yield()
            store.playerPanelRequest = nil
            show(request, toggles: false)
        }
        .onChange(of: store.sessionID) { _, _ in
            artistTask?.cancel()
            presentedSheet = nil
            artistError = nil
        }
        .onDisappear {
            artistTask?.cancel()
            motion.stop()
        }
        .accessibilityAction(.escape) { close() }
        .accessibilityAction(named: Text("Close player")) { close() }
        .accessibilityAction(named: Text("Show lyrics")) { show(.lyrics, toggles: false) }
        .accessibilityAction(named: Text("Show queue")) { show(.queue, toggles: false) }
        .sheet(item: $presentedSheet) { sheet in
            Group {
                switch sheet {
                case .lyrics: LyricsView()
                case .queue: PlayerQueueSheet()
                case .album(let album): PlayerDetailSheet { AlbumDetailView(album: album) }
                case .artist(let artist): PlayerDetailSheet { ArtistDetailView(artist: artist) }
                }
            }.environment(store).environmentObject(player).presentationDragIndicator(.visible)
        }
        .alert(
            "Artist unavailable",
            isPresented: $artistError.isPresent()
        ) {
            Button("OK", role: .cancel) { artistError = nil }
        } message: {
            Text(artistError ?? "")
        }
    }

    /// Cover on top, then the song and controls, with Lyrics, Repeat and Queue pinned to the bottom.
    private func portraitLayout(_ song: Song, in size: CGSize) -> some View {
        let bodyHeight = max(0, size.height - safeAreaInsets.top - safeAreaInsets.bottom - 80)
        let controlsHeight = metadataHeight + 44 + 72 + 36 + (interface.error == nil ? 0 : playbackErrorHeight + 12)
        let width = max(0, min(640, size.width - 24, bodyHeight - controlsHeight))
        return VStack(spacing: 12) {
            artwork(song, side: width)
            PlayerSeekView()
            metadata(song).frame(height: metadataHeight)
            transportControls()
            playbackError
        }.frame(minHeight: bodyHeight, alignment: .top)
            .padding(.horizontal, 12).padding(.top, safeAreaInsets.top + 4)
            .padding(.bottom, safeAreaInsets.bottom + 76)
            .frame(maxWidth: 664).frame(maxWidth: .infinity)
    }

    /// The cover fills the height on the left; the song and every control share the right side. With
    /// lyrics or the queue open, the cover and controls move into a column on the left and the panel
    /// takes the rest, like Apple Music on iPad.
    private func landscapeLayout(_ song: Song, in size: CGSize) -> some View {
        let large = size.width >= 1000
        let margin: CGFloat = large ? 56 : 24
        let leading = max(safeAreaInsets.leading + 8, margin)
        let trailing = max(safeAreaInsets.trailing + 8, margin)
        let top = safeAreaInsets.top + (large ? 32 : 16)
        let bottom = max(safeAreaInsets.bottom, 12) + (large ? 16 : 4)
        let spacing: CGFloat = large ? 56 : 32
        let height = size.height - top - bottom
        let width = size.width - leading - trailing - spacing
        let column = min(440, width * 0.38)
        let controlsHeight: CGFloat = large ? 430 : 330
        let side =
            panel == nil
            ? max(0, min(height, width * 0.55, 760))
            : max(0, min(column, height - controlsHeight))
        return HStack(spacing: spacing) {
            VStack(spacing: large ? 16 : 12) {
                if panel != nil { Spacer(minLength: 0) }
                artwork(song, side: side)
                if panel != nil {
                    controlStack(song, large: large)
                    Spacer(minLength: 0)
                    iconBar(large: large)
                }
            }
            .frame(width: panel == nil ? side : column)
            if let panel {
                panelView(panel)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .onGeometryChange(for: CGRect.self) {
                        $0.frame(in: .global)
                    } action: {
                        motion.scrollingRegion = $0
                    }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                VStack(spacing: large ? 16 : 10) {
                    Spacer(minLength: 0)
                    controlStack(song, large: large)
                    Spacer(minLength: 0)
                    iconBar(large: large)
                }
                .frame(maxWidth: large ? 560 : 520, maxHeight: side)
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            }
        }
        .padding(.leading, leading).padding(.trailing, trailing)
        .padding(.top, top).padding(.bottom, bottom)
        .frame(width: size.width, height: size.height)
    }

    /// The song, seek bar and playback controls, plus the system volume on large screens.
    @ViewBuilder private func controlStack(_ song: Song, large: Bool) -> some View {
        // The song details give up space first when an error needs room.
        metadata(song, large: large).frame(maxHeight: metadataHeight * (large ? 1.3 : 1)).layoutPriority(-1)
        PlayerSeekView()
        transportControls(large: large)
        if large { VolumeSlider().frame(height: 34).padding(.horizontal, 4) }
        playbackError
    }

    @ViewBuilder private func panelView(_ panel: PlayerPanel) -> some View {
        switch panel {
        case .lyrics: LyricsView(embedded: true) { closePanel() }
        case .queue: PlayerQueueSheet(embedded: true) { closePanel() }
        }
    }

    /// Opens lyrics or the queue beside the player when it fits, or as a sheet when it doesn't.
    /// Choosing the open one again closes it.
    private func show(_ requested: PlayerPanel, toggles: Bool = true) {
        guard panelsFit else {
            presentedSheet = requested == .lyrics ? .lyrics : .queue
            return
        }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) {
            panel = toggles && panel == requested ? nil : requested
        }
    }

    private func closePanel() {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) { panel = nil }
    }

    /// AirPlay, Lyrics, Repeat and Queue as icons, as in Apple Music. Lyrics and Queue light up while
    /// their panel is open.
    private func iconBar(large: Bool) -> some View {
        HStack(spacing: large ? 40 : 28) {
            RoutePicker().frame(width: 44, height: 44).accessibilityLabel("AirPlay")
            panelButton(.lyrics, symbol: "quote.bubble", title: "Lyrics")
            Button {
                player.cycleRepeat()
            } label: {
                Image(systemName: interface.queue.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(interface.queue.repeatMode == .off ? .white.opacity(0.75) : theme.accent)
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("Repeat").accessibilityValue(interface.queue.repeatMode.rawValue)
            panelButton(.queue, symbol: "list.bullet", title: "Queue")
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }

    private func panelButton(_ target: PlayerPanel, symbol: String, title: String) -> some View {
        let open = panel == target
        return Button {
            show(target)
        } label: {
            Image(systemName: symbol).font(.title3.weight(.semibold))
                .foregroundStyle(.white.opacity(open ? 1 : 0.75))
                .frame(width: 44, height: 44)
                .background(Circle().fill(.white.opacity(open ? 0.2 : 0)))
        }
        .accessibilityLabel(title)
        .accessibilityHint(open ? "Close \(title.lowercased())" : "Open \(title.lowercased())")
        .accessibilityAddTraits(open ? .isSelected : [])
    }

    private func artwork(_ song: Song, side: CGFloat) -> some View {
        ArtworkView(id: song.coverArt, size: 1200, cornerRadius: Theme.playerArtworkCornerRadius)
            .frame(width: side, height: side)
            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
    }

    private func metadata(_ song: Song, large: Bool = false) -> some View {
        VStack(spacing: large ? 6 : 4) {
            Button {
                artistTask = Task { await openArtist(song) }
            } label: {
                Text(song.artistName).font(large ? .title3 : .body).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
            }.buttonStyle(.plain).disabled(openingArtist).accessibilityHint("Open artist page")
            Text(song.title).font(large ? .title2.weight(.bold) : .headline.weight(.bold)).lineLimit(2)
            if let albumName = song.album, !albumName.isEmpty {
                Button {
                    artistTask?.cancel()
                    if let destination = album(for: song) {
                        presentedSheet = .album(destination)
                    }
                } label: {
                    Text(albumName).font(large ? .title3 : .body).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }.buttonStyle(.plain).disabled(song.albumId == nil)
                    .accessibilityHint("Open album page")
            }
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    @ViewBuilder private var playbackError: some View {
        if let error = interface.error {
            VStack(spacing: 6) {
                Text(error).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
                Button("Retry playback", systemImage: "arrow.clockwise") { player.retry() }
                    .buttonStyle(.bordered)
            }
        }
    }

    /// Previous, play or pause, and next. Large screens get bigger targets.
    private func transportControls(large: Bool = false) -> some View {
        let scale: CGFloat = large ? 1.3 : 1
        return HStack(spacing: 32 * scale) {
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill").font(.system(size: 24 * scale))
                    .frame(width: 56 * scale, height: 56 * scale)
            }.accessibilityLabel("Previous track")
            Button {
                player.toggle()
            } label: {
                ZStack {
                    Circle().fill(.black.opacity(0.32)).frame(width: 64 * scale, height: 64 * scale)
                    if interface.buffering {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: interface.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 25 * scale, weight: .semibold))
                            .offset(x: interface.isPlaying ? 0 : 2)
                    }
                }.frame(width: 72 * scale, height: 72 * scale)
            }.accessibilityLabel(interface.isPlaying || interface.buffering ? "Pause" : "Play")
            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill").font(.system(size: 24 * scale))
                    .frame(width: 56 * scale, height: 56 * scale)
            }.accessibilityLabel("Next track")
        }.buttonStyle(.plain).foregroundStyle(.white).frame(maxWidth: .infinity)
    }

    private var bottomControls: some View {
        HStack(spacing: 24) {
            Button {
                show(.lyrics)
            } label: {
                Text("LYRICS")
                    .font(.caption.weight(.semibold)).tracking(2.4)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.white.opacity(0.8))
            .accessibilityLabel("Lyrics").accessibilityHint("Open lyrics")
            Button {
                player.cycleRepeat()
            } label: {
                Image(systemName: interface.queue.repeatMode == .one ? "repeat.1" : "repeat").font(.title3)
                    .foregroundStyle(interface.queue.repeatMode == .off ? .white.opacity(0.7) : theme.accent)
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("Repeat").accessibilityValue(interface.queue.repeatMode.rawValue)
            Button {
                show(.queue)
            } label: {
                Text("QUEUE")
                    .font(.caption.weight(.semibold)).tracking(2.4)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.white.opacity(0.8))
            .accessibilityLabel("Queue").accessibilityHint("Open play queue")
        }.buttonStyle(.plain).frame(maxWidth: 300)
    }

    private func close() {
        artistTask?.cancel()
        onClose(0)
    }

    private func album(for song: Song) -> Album? {
        if let album = store.albums.first(where: { $0.id == song.albumId }) { return album }
        if let id = song.albumId, let namespace = store.downloadNamespace,
            let album = store.downloads.savedAlbum(id, namespace: namespace)
        {
            return album
        }
        return Album(song: song)
    }

    private func openArtist(_ song: Song) async {
        guard !openingArtist else { return }
        openingArtist = true
        defer { openingArtist = false }
        let session = store.sessionID
        let album = album(for: song)
        let known = store.artists.first { $0.name.localizedCaseInsensitiveCompare(song.artistName) == .orderedSame }
        var id = song.albumArtists?.compactMap(\.id).first ?? album?.artistId ?? known?.id
        var lookupError: String?
        if id == nil, let albumID = song.albumId, let api = store.api {
            do { id = try await api.album(albumID).artistId } catch { lookupError = friendlyError(error) }
        }
        if id == nil, song.artistName == song.artist { id = song.artistId }
        guard !Task.isCancelled, store.sessionID == session, interface.current?.id == song.id,
            interface.expanded, !motion.isDismissing, presentedSheet == nil
        else { return }
        guard let id, !id.isEmpty else {
            artistError = lookupError ?? "This song has no linked artist on your server."
            return
        }
        let artist = store.artists.first { $0.id == id } ?? Artist(id: id, name: song.artistName)
        presentedSheet = .artist(artist)
    }
}

/// The system's AirPlay and audio output picker.
private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = UIColor.white.withAlphaComponent(0.75)
        picker.activeTintColor = .white
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {}
}

/// The system volume slider, which also follows the hardware buttons.
private struct VolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.tintColor = .white
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {}
}
