import SwiftUI
import GevunCore

enum PlayerPanel: Equatable, Identifiable {
    case lyrics, queue
    var id: Self { self }
}

/// The lyrics or queue open inside the player, as in Apple Music: the artwork shrinks into a corner, the
/// title moves beside it and the panel rises into the space below, while the controls stay still.
///
/// Every piece is laid out once, where it ends up. Opening a panel only moves, scales and fades them, so
/// no frame has to build or measure anything.
struct NowPlayingView: View {
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    private var player: PlayerStore { store.player }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let safeAreaInsets: EdgeInsets
    let motion: PlayerDismissalMotion
    let onClose: (CGFloat) -> Void
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var metadataHeight: CGFloat = 94
    @ScaledMetric(relativeTo: .caption) private var playbackErrorHeight: CGFloat = 76
    @State private var panel: PlayerPanel?
    /// The panel that's open, or the last one, which stays in place while it fades out.
    @State private var shownPanel = PlayerPanel.lyrics
    /// Whether the last change went straight from one panel to the other.
    @State private var switching = false
    /// Whether the panels exist. They're made once the player has slid in, ready to open.
    @State private var panelsReady = false
    /// Whether the panels are drawn, if too faintly to see. Drawing them for the first time takes longer than
    /// a frame, so it happens as a finger lands on a button and not while the panel is moving.
    @State private var panelsPrimed = false
    @State private var lyrics = LyricsModel()
    @State private var openingArtist = false
    @State private var artistTask: Task<Void, Never>?
    @State private var artistError: String?

    private var isOpen: Bool { panel != nil }

    var body: some View {
        GeometryReader { geometry in
            let fold = fold(in: geometry), panes = panes(in: geometry.size, fold: fold)
            let spacious = fold == nil && geometry.size.width >= 600 && geometry.size.height >= 600
            ZStack {
                if spacious { QuietPlayerBackdrop() } else { PlayerBackdrop() }
                if let song = interface.current {
                    if spacious, panes != nil {
                        beside(song, size: geometry.size)
                    } else if let panes {
                        wide(song, panes)
                    } else {
                        if spacious { centered(song, size: geometry.size) } else { column(song, size: geometry.size) }
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .modifier(PlayerSurfaceMotion(motion: motion, reduceMotion: reduceMotion))
            .onAppear { motion.resize(height: geometry.size.height) }
            .onChange(of: geometry.size.height) { _, height in motion.resize(height: height) }
        }
        .contentShape(Rectangle())
        .onChange(of: reduceMotion) { _, _ in motion.interrupt() }
        .onChange(of: interface.currentID) { _, _ in artistTask?.cancel() }
        .onChange(of: store.sessionID) { _, _ in
            artistTask?.cancel()
            panel = nil
            artistError = nil
        }
        .onDisappear {
            artistTask?.cancel()
            motion.stop()
        }
        .onAppear {
            guard let request = store.playerPanelRequest else { return }
            store.playerPanelRequest = nil
            shownPanel = request
            panel = request
        }
        .task {
            // After the player has slid in, so building the panels can't hold that up.
            try? await Task.sleep(for: .milliseconds(600))
            panelsReady = true
        }
        .task(id: isOpen) {
            // Nothing invisible is left to draw once a panel has closed.
            guard !isOpen, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            panelsPrimed = false
        }
        .task(id: "\(store.sessionID):\(interface.currentID ?? "")") { await lyrics.load(from: store) }
        .newPlaylistPrompt()
        .sharePresentation()
        .downloadPresentation(fromPlayer: true)
        .accessibilityAction(.escape) { close() }
        .accessibilityAction(named: Text("Close player")) { close() }
        .accessibilityAction(named: Text("Show lyrics")) { if panel != .lyrics { toggle(.lyrics) } }
        .accessibilityAction(named: Text("Show queue")) { if panel != .queue { toggle(.queue) } }
        .alert(
            "Artist unavailable",
            isPresented: $artistError.isPresent()
        ) {
            Button("OK", role: .cancel) { artistError = nil }
        } message: {
            Text(artistError ?? "")
        }
    }

    /// Where the screen folds, reported only while an iPhone Duo is partly folded.
    private func fold(in geometry: GeometryProxy) -> CGRect? {
        guard #available(iOS 27.1, *) else { return nil }
        return geometry.reservedRegions(kind: .division).first?.frame
    }

    private func panes(in size: CGSize, fold: CGRect?) -> PlayerLayout.Panes? {
        let insets = safeAreaInsets
        return PlayerLayout(
            safeArea: CGRect(
                x: insets.leading, y: insets.top + 4, width: max(0, size.width - insets.leading - insets.trailing),
                height: max(0, size.height - insets.top - insets.bottom - 16)), fold: fold
        ).panes
    }

    // MARK: Layouts

    /// iPhone held upright: the artwork above the controls. The queue opens above the playback buttons, and
    /// the seek bar moves down to make room. Lyrics take the whole screen, and the controls return once they close.
    private func column(_ song: Song, size: CGSize) -> some View {
        let insets = safeAreaInsets, top = insets.top + 4
        let width = min(640, size.width - 24 - insets.leading - insets.trailing)
        let left = insets.leading + (size.width - insets.leading - insets.trailing - width) / 2
        let error = interface.error == nil ? 0 : playbackErrorHeight + 12
        let body = max(0, size.height - insets.top - insets.bottom - 80)
        let side = max(0, min(width, body - metadataHeight - 44 - 72 - 36 - error))
        let seekTop = top + side + 12, namesTop = seekTop + 44 + 12, transportTop = namesTop + metadataHeight + 12
        let openTop = top + 12, thumbnail: CGFloat = 72, panelLeft = left + 12, panelWidth = width - 24
        let openSeekTop = transportTop - 44 - 4, panelTop = openTop + thumbnail + 14
        let lyricsHeight = max(0, size.height - panelTop + Self.panelFade)
        let queueHeight = max(0, openSeekTop - panelTop + Self.panelFade), showsLyrics = panel == .lyrics
        return ZStack(alignment: .topLeading) {
            Color.clear
            panels(showsModes: true, queueHeight: queueHeight)
                .modifier(
                    PanelMotion(isOpen: isOpen, primed: panelsPrimed, travel: side * 0.8, reduceMotion: reduceMotion)
                )
                .frame(width: panelWidth + 2 * Self.panelMargin, height: lyricsHeight)
                .mask(alignment: .top) {
                    PanelFade().frame(height: shownPanel == .queue ? queueHeight : lyricsHeight)
                        .animation(switching ? move : nil, value: shownPanel)
                }
                .offset(x: panelLeft - Self.panelMargin, y: panelTop - Self.panelFade)
            artwork(song, side: isOpen ? thumbnail : side)
                .onTapGesture { if let panel { toggle(panel) } }
                // The lyrics cover the button that opened them, so the artwork is the way back.
                .accessibilityElement().accessibilityHidden(!isOpen).accessibilityAddTraits(.isButton)
                .accessibilityLabel(shownPanel == .lyrics ? "Close lyrics" : "Close play queue")
                .offset(x: isOpen ? panelLeft : left + (width - side) / 2, y: isOpen ? openTop : top)
                .animation(move, value: isOpen)
            heading(song, compact: true, roomy: false).frame(width: max(0, panelWidth - thumbnail - 13), height: 56)
                .opacity(isOpen ? 1 : 0).animation(fade(in: isOpen, delay: 0.2), value: isOpen)
                .allowsHitTesting(isOpen).accessibilityHidden(!isOpen)
                // Moves the names as one, or they would travel with the delay meant only for their fade.
                .geometryGroup()
                .offset(x: panelLeft + thumbnail + 13, y: isOpen ? openTop + (thumbnail - 56) / 2 : top + side - 28)
                .animation(move, value: isOpen)
            ZStack(alignment: .top) {
                Color.clear.allowsHitTesting(false)
                PlayerSeekView()
                    .offset(y: panel == .queue ? openSeekTop : seekTop).animation(move, value: panel)
                names(song, large: false)
                    .opacity(isOpen ? 0 : 1)
                    // Gone before the seek bar slides over them.
                    .animation(isOpen ? .easeOut(duration: 0.07) : fade(in: true, delay: 0.15), value: isOpen)
                    .allowsHitTesting(!isOpen).accessibilityHidden(isOpen)
                    .offset(y: namesTop)
                VStack(spacing: 12) {
                    transportControls
                    playbackError
                }.offset(y: transportTop)
                bottomControls.offset(y: size.height - insets.bottom - 12 - 44)
            }
            .frame(width: width)
            .opacity(showsLyrics ? 0 : 1).animation(fade(in: !showsLyrics, delay: 0.13), value: showsLyrics)
            .allowsHitTesting(!showsLyrics).accessibilityHidden(showsLyrics)
            .geometryGroup()
            .offset(x: left, y: showsLyrics && !reduceMotion ? 40 : 0)
            .animation(move, value: showsLyrics)
        }
        // The controls explain what went wrong and offer another try.
        .onChange(of: interface.error) { _, error in if error != nil, panel == .lyrics { toggle(.lyrics) } }
    }

    /// iPad and iPhone Duo's inner screen held upright: the artwork above the controls, which stay still.
    private func centered(_ song: Song, size: CGSize) -> some View {
        let insets = safeAreaInsets
        let height = size.height - insets.top - insets.bottom, width = size.width - insets.leading - insets.trailing
        let side = max(0, min(640, width * 0.78, height - 440)), content = max(side, min(width - 48, 420))
        let headingHeight: CGFloat = 76, thumbnail = min(96, side)
        let controls: CGFloat = 224 + (interface.error == nil ? 0 : playbackErrorHeight + 12)
        let top = insets.top + max(40, (height - side - 32 - headingHeight - 24 - controls) / 2)
        let headingTop = top + side + 32, controlsTop = headingTop + headingHeight + 24
        let panelTop = top + thumbnail + 16, left = insets.leading + (width - content) / 2
        return ZStack(alignment: .topLeading) {
            Color.clear
            panels(showsModes: false)
                .modifier(
                    PanelMotion(
                        isOpen: isOpen, primed: panelsPrimed, travel: headingTop - top + 36, reduceMotion: reduceMotion)
                )
                .frame(width: content + 2 * Self.panelMargin, height: max(0, controlsTop - panelTop + Self.panelFade))
                .mask { PanelFade() }
                .offset(x: left - Self.panelMargin, y: panelTop - Self.panelFade)
            artwork(song, side: isOpen ? thumbnail : side)
                .onTapGesture { if let panel { toggle(panel) } }
                .offset(x: isOpen ? left : insets.leading + (width - side) / 2, y: top)
                .animation(move, value: isOpen)
            headings(
                song, width: content, inset: thumbnail + 16, height: headingHeight, closedAt: headingTop,
                openAt: top + (thumbnail - headingHeight) / 2
            ).offset(x: left)
            largeControls.frame(width: content, height: controls, alignment: .top).offset(x: left, y: controlsTop)
            closeHandle.frame(maxWidth: .infinity).offset(y: insets.top)
        }
    }

    /// iPad and iPhone Duo's inner screen on their side: the artwork, with the song and its controls
    /// beside it. The panel opens between the two.
    private func beside(_ song: Song, size: CGSize) -> some View {
        let insets = safeAreaInsets, margin: CGFloat = 40, gap: CGFloat = 56
        let height = size.height - insets.top - insets.bottom, width = size.width - insets.leading - insets.trailing
        let side = max(0, min((width - 2 * margin - gap) / 2, height - 2 * margin))
        let column = height - 2 * margin
        let controls: CGFloat = 224 + (interface.error == nil ? 0 : playbackErrorHeight + 12)
        let heading: CGFloat = 76, closed = max(0, (column - heading - 28 - controls) / 2)
        let left = insets.leading + (width - 2 * side - gap) / 2, top = insets.top + margin
        return ZStack(alignment: .topLeading) {
            Color.clear
            artwork(song, side: side).offset(x: left, y: insets.top + (height - side) / 2)
            ZStack(alignment: .topLeading) {
                Color.clear
                panels(showsModes: false)
                    .modifier(PanelMotion(isOpen: isOpen, primed: panelsPrimed, travel: 40, reduceMotion: reduceMotion))
                    .frame(width: side + 2 * Self.panelMargin, height: max(0, column - controls - heading - 4))
                    .mask { PanelFade() }
                    .offset(x: -Self.panelMargin, y: heading)
                headings(
                    song, width: side, inset: 0, height: heading, closedAt: closed, openAt: 0)
                largeControls.frame(width: side, height: controls, alignment: .top)
                    .offset(y: isOpen ? column - controls : closed + heading + 28)
                    .animation(move, value: isOpen)
            }
            .frame(width: side, height: column).offset(x: left + side + gap, y: top)
            closeHandle.frame(maxWidth: .infinity).offset(y: insets.top)
        }
    }

    /// iPhone on its side, or an iPhone Duo partly folded: the artwork or a panel in one pane and the
    /// controls in the other.
    private func wide(_ song: Song, _ panes: PlayerLayout.Panes) -> some View {
        let side = max(0, min(640, panes.content.width - 24, panes.content.height - 24))
        let width = min(520, panes.controls.width)
        return ZStack(alignment: .topLeading) {
            Color.clear
            ZStack {
                artwork(song, side: side)
                    .opacity(isOpen ? 0 : 1).animation(fade(in: !isOpen, delay: 0.1), value: isOpen)
                panels(showsModes: true)
                    .modifier(PanelMotion(isOpen: isOpen, primed: panelsPrimed, travel: 24, reduceMotion: reduceMotion))
                    .mask { PanelFade() }
            }
            .frame(width: panes.content.width, height: panes.content.height)
            .offset(x: panes.content.minX, y: panes.content.minY)
            VStack(spacing: 12) {
                PlayerSeekView()
                names(song, large: true)
                transportControls
                playbackError
                bottomControls
            }
            .frame(width: width)
            .frame(width: panes.controls.width, height: panes.controls.height)
            .offset(x: panes.controls.minX, y: panes.controls.minY)
        }
    }

    // MARK: Motion

    /// Panels reach past their content on both sides, so nothing in them is cut off.
    static let panelMargin: CGFloat = 16
    /// The height of the fade at the top of a panel, where its content starts.
    static let panelFade: CGFloat = 12

    /// Apple Music's own timing: a spring that settles in about a third of a second without bouncing.
    static let spring = Animation.spring(response: 0.286, dampingFraction: 1)

    private var move: Animation? { reduceMotion ? nil : Self.spring }

    /// What's leaving fades right away; what's arriving waits until it has gone.
    private func fade(in arriving: Bool, delay: Double) -> Animation {
        if reduceMotion { return .easeInOut(duration: 0.2) }
        return arriving ? .easeOut(duration: 0.15).delay(delay) : .easeOut(duration: 0.12).delay(0.03)
    }

    private func prepare() {
        panelsReady = true
        panelsPrimed = true
    }

    private func toggle(_ value: PlayerPanel) {
        motion.interrupt()
        switching = panel != nil && panel != value
        panelsReady = true
        if panel == value {
            panel = nil
        } else {
            shownPanel = value
            panel = value
        }
    }

    // MARK: Pieces

    private func panels(showsModes: Bool, queueHeight: CGFloat? = nil) -> some View {
        ZStack(alignment: .top) {
            if panelsReady || isOpen {
                LyricsView(model: lyrics, isVisible: panel == .lyrics).modifier(shows(.lyrics))
                PlayerQueueView(showsModes: showsModes).frame(height: queueHeight).modifier(shows(.queue))
            }
        }.foregroundStyle(.white)
    }

    private func shows(_ value: PlayerPanel) -> PanelVisibility {
        PanelVisibility(shown: shownPanel == value, active: panel == value, animates: switching)
    }

    private func artwork(_ song: Song, side: CGFloat) -> some View {
        ArtworkView(id: song.coverArt, size: 1200, cornerRadius: Theme.playerArtworkCornerRadius)
            .frame(width: max(0, side), height: max(0, side))
            .background {
                RoundedRectangle(cornerRadius: Theme.playerArtworkCornerRadius, style: .continuous)
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            }
    }

    /// The title below the artwork and the smaller one beside it. They travel together, one fading into
    /// the other on the way.
    private func headings(
        _ song: Song, width: CGFloat, inset: CGFloat, height: CGFloat, closedAt: CGFloat, openAt: CGFloat
    ) -> some View {
        ZStack(alignment: .topTrailing) {
            heading(song, compact: false, roomy: true).frame(width: width, height: height)
                .opacity(isOpen ? 0 : 1).animation(fade(in: !isOpen, delay: 0.15), value: isOpen)
                .allowsHitTesting(!isOpen).accessibilityHidden(isOpen)
            heading(song, compact: true, roomy: true).frame(width: max(0, width - inset), height: height)
                .opacity(isOpen ? 1 : 0).animation(fade(in: isOpen, delay: 0.2), value: isOpen)
                .allowsHitTesting(isOpen).accessibilityHidden(!isOpen)
        }
        // Moves both as one, or the text would travel with the delay meant only for its fade.
        .geometryGroup()
        .offset(y: isOpen ? openAt : closedAt)
        .animation(move, value: isOpen)
    }

    private func heading(_ song: Song, compact: Bool, roomy: Bool) -> some View {
        let title: Font = compact ? (roomy ? .title2.weight(.bold) : .headline) : .largeTitle.weight(.bold)
        let artist: Font = compact ? (roomy ? .body : .subheadline) : .title2
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(title).minimumScaleFactor(0.85)
                Button {
                    artistTask = Task { await openArtist(song) }
                } label: {
                    Text(song.artistName).font(artist).foregroundStyle(.white.opacity(0.65))
                }.disabled(openingArtist).accessibilityHint("Open artist page")
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            menu(for: song).background(.white.opacity(roomy ? 0.12 : 0), in: .circle)
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// The controls on the larger screens.
    private var largeControls: some View {
        VStack(spacing: 24) {
            playback
            panelButtons(open: panel)
        }.buttonStyle(.plain).foregroundStyle(.white)
    }

    /// The artist, title and album on iPhone.
    private func names(_ song: Song, large: Bool) -> some View {
        VStack(spacing: 4) {
            Button {
                artistTask = Task { await openArtist(song) }
            } label: {
                Text(song.artistName).font(large ? .title3 : .body).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
            }.buttonStyle(.plain).disabled(openingArtist).accessibilityHint("Open artist page")
            Text(song.title).font(large ? .title2.weight(.bold) : .headline.weight(.bold)).lineLimit(2)
            if let albumName = song.album, !albumName.isEmpty {
                Button {
                    if let destination = store.albumPage(for: song) {
                        open(.album(destination))
                    }
                } label: {
                    Text(albumName).font(large ? .title3 : .body).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }.buttonStyle(.plain).disabled(song.albumId == nil)
                    .accessibilityHint("Open album page")
            }
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
            .frame(height: large ? metadataHeight * 1.3 : metadataHeight)
    }

    private var transportControls: some View {
        HStack(spacing: 32) {
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill").font(.system(size: 24)).frame(width: 56, height: 56)
            }.accessibilityLabel("Previous track")
            Button {
                player.toggle()
            } label: {
                ZStack {
                    Circle().fill(.black.opacity(0.32)).frame(width: 64, height: 64)
                    if interface.buffering {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: interface.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 25, weight: .semibold)).offset(x: interface.isPlaying ? 0 : 2)
                    }
                }.frame(width: 72, height: 72)
            }.accessibilityLabel(interface.isPlaying || interface.buffering ? "Pause" : "Play")
            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill").font(.system(size: 24)).frame(width: 56, height: 56)
            }.accessibilityLabel("Next track")
        }.buttonStyle(.plain).foregroundStyle(.white).frame(maxWidth: .infinity)
    }

    /// Marks the panel that's open.
    private func openMark(_ value: PlayerPanel) -> some View {
        Capsule().fill(.white.opacity(panel == value ? 0.16 : 0)).padding(.vertical, 5)
            .animation(.easeOut(duration: 0.15), value: panel)
    }

    private var bottomControls: some View {
        HStack(spacing: 24) {
            Button {
                toggle(.lyrics)
            } label: {
                Text("LYRICS")
                    .font(.caption.weight(.semibold)).tracking(2.4)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.white.opacity(panel == .lyrics ? 1 : 0.8))
            .background { openMark(.lyrics) }
            .buttonStyle(PlayerButtonStyle(ring: false, onPress: prepare))
            .accessibilityLabel("Lyrics").accessibilityHint(panel == .lyrics ? "Close lyrics" : "Open lyrics")
            .accessibilityIdentifier("player.lyrics")
            .accessibilityAddTraits(panel == .lyrics ? .isSelected : [])
            Button {
                player.cycleRepeat()
            } label: {
                Image(systemName: interface.queue.repeatMode == .one ? "repeat.1" : "repeat").font(.title3)
                    .foregroundStyle(interface.queue.repeatMode == .off ? .white.opacity(0.7) : theme.accent)
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("Repeat").accessibilityValue(interface.queue.repeatMode.rawValue)
            Button {
                toggle(.queue)
            } label: {
                Text("QUEUE")
                    .font(.caption.weight(.semibold)).tracking(2.4)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.white.opacity(panel == .queue ? 1 : 0.8))
            .background { openMark(.queue) }
            .buttonStyle(PlayerButtonStyle(ring: false, onPress: prepare))
            .accessibilityLabel("Queue").accessibilityHint(panel == .queue ? "Close play queue" : "Open play queue")
            .accessibilityIdentifier("player.queue")
            .accessibilityAddTraits(panel == .queue ? .isSelected : [])
        }.buttonStyle(.plain).frame(maxWidth: 300)
    }

    /// The seek bar and playback buttons on the larger screens.
    private var playback: some View {
        VStack(spacing: 20) {
            PlayerSeekView(timesBelow: true)
            HStack(spacing: 0) {
                sideButton("shuffle", label: "Shuffle", on: interface.queue.shuffled) { player.toggleShuffle() }
                Spacer(minLength: 0)
                skipButton("backward.fill", label: "Previous track") { player.previous() }
                Spacer(minLength: 0)
                Button {
                    player.toggle()
                } label: {
                    ZStack {
                        Circle().fill(.white)
                        if interface.buffering {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: interface.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 30)).foregroundStyle(.black)
                                .offset(x: interface.isPlaying ? 0 : 2)
                        }
                    }.frame(width: 76, height: 76).contentShape(.circle)
                }
                .accessibilityLabel(interface.isPlaying || interface.buffering ? "Pause" : "Play").hoverEffect(.lift)
                Spacer(minLength: 0)
                skipButton("forward.fill", label: "Next track") { player.next() }
                Spacer(minLength: 0)
                sideButton(
                    interface.queue.repeatMode == .one ? "repeat.1" : "repeat", label: "Repeat",
                    on: interface.queue.repeatMode != .off
                ) { player.cycleRepeat() }
                .accessibilityValue(interface.queue.repeatMode.rawValue)
            }
            playbackError
        }
    }

    private var closeHandle: some View {
        Button {
            close()
        } label: {
            Capsule().fill(.white.opacity(0.4)).frame(width: 44, height: 5)
                .frame(width: 88, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Close player").hoverEffect()
    }

    private func skipButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 28)).frame(width: 60, height: 60)
                .contentShape(Rectangle())
        }.accessibilityLabel(label).hoverEffect()
    }

    /// Shuffle or repeat, on a pale circle while it's on.
    private func sideButton(_ symbol: String, label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(.white.opacity(on ? 1 : 0.6))
                .frame(width: 44, height: 44).background(.white.opacity(on ? 0.2 : 0), in: .circle)
                .contentShape(.circle)
        }.accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : []).hoverEffect()
    }

    private func panelButtons(open: PlayerPanel?) -> some View {
        HStack(spacing: 12) {
            panelButton("Lyrics", symbol: "quote.bubble", value: .lyrics, open: open)
            panelButton("Queue", symbol: "list.bullet", value: .queue, open: open)
        }
    }

    private func panelButton(_ title: String, symbol: String, value: PlayerPanel, open: PlayerPanel?) -> some View {
        let selected = open == value
        return Button {
            toggle(value)
        } label: {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? .black : .white)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(.white.opacity(selected ? 1 : 0.12), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(PlayerButtonStyle(ring: false, onPress: prepare))
        .accessibilityAddTraits(selected ? .isSelected : []).hoverEffect()
        .accessibilityIdentifier(value == .lyrics ? "player.lyrics" : "player.queue")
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

    private func menu(for song: Song) -> some View {
        Menu {
            SongPageActions(song: song) { page in if interface.expanded { open(page) } }
            SongActions(song: song)
        } label: {
            Image(systemName: "ellipsis").font(.body).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Actions for \(song.title)")
    }

    private func close() {
        artistTask?.cancel()
        onClose(0)
    }

    /// Closes the player and slides the page in on the tab underneath, as Apple Music does.
    private func open(_ page: LibraryPage) {
        store.pageRequest = page
        close()
    }

    private func openArtist(_ song: Song) async {
        guard !openingArtist else { return }
        openingArtist = true
        defer { openingArtist = false }
        let session = store.sessionID
        let result: Result<Artist, any Error>
        do { result = .success(try await store.artistPage(for: song)) } catch { result = .failure(error) }
        guard !Task.isCancelled, store.sessionID == session, interface.currentID == song.id,
            interface.expanded, !motion.isDismissing
        else { return }
        switch result {
        case .success(let artist): open(.artist(artist))
        case .failure(let error): artistError = friendlyError(error)
        }
    }
}

/// Lifts a panel into place as it opens and lets it drop away as it closes.
private struct PanelMotion: ViewModifier {
    let isOpen: Bool
    let primed: Bool
    let travel: CGFloat
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(isOpen || reduceMotion ? 1 : 0.91, anchor: .top)
            .offset(y: isOpen || reduceMotion ? 0 : travel)
            .animation(reduceMotion ? nil : NowPlayingView.spring, value: isOpen)
            .opacity(isOpen ? 1 : primed ? 0.005 : 0)
            .animation(
                reduceMotion
                    ? .easeInOut(duration: 0.2)
                    : isOpen ? .easeOut(duration: 0.18).delay(0.13) : .easeOut(duration: 0.13).delay(0.03),
                value: isOpen)
    }
}

/// Shows one of the two panels, crossfading only when one replaces the other.
private struct PanelVisibility: ViewModifier {
    let shown: Bool
    let active: Bool
    let animates: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0).animation(animates ? .easeInOut(duration: 0.2) : nil, value: shown)
            .allowsHitTesting(active).accessibilityHidden(!active)
    }
}

/// Fades a panel out just above the controls.
private struct PanelFade: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                .frame(height: NowPlayingView.panelFade)
            Color.black
            LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 72)
        }
    }
}
