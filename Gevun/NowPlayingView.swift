import SwiftUI
import GevunCore

enum PlayerPanel {
    case lyrics, queue
    var identifier: String { self == .lyrics ? "player.lyrics" : "player.queue" }
}

/// The lyrics or queue open inside the player, as in Apple Music: the artwork shrinks into a corner, the
/// title moves beside it and the panel rises into the space below, while the controls stay still.
///
/// Every piece is laid out once, where it ends up. Opening a panel only moves, scales and fades them, so
/// no frame has to build or measure anything.
struct NowPlayingView: View {
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    @Environment(ArtworkAppearance.self) private var appearance
    private var player: PlayerStore { store.player }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let safeAreaInsets: EdgeInsets
    let onClose: (CGFloat) -> Void
    @ScaledMetric(relativeTo: .title3) private var scaledHeadingHeight: CGFloat = 56
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 18.25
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
    /// Draws both panels for a moment while nothing moves, so new lyrics and songs are ready to be shown.
    @State private var panelsRehearse = false
    @State private var lyrics = LyricsModel()
    /// The cover on screen, kept here so it's still there when turning an iPad changes the layout.
    @State private var cover: UIImage?
    @State private var openingArtist = false
    @State private var artistTask: Task<Void, Never>?
    @State private var artistError: String?
    private var isOpen: Bool { panel != nil }

    /// Starts with a `panel` open if it was asked for along with the player.
    init(safeAreaInsets: EdgeInsets, panel: PlayerPanel?, onClose: @escaping (CGFloat) -> Void) {
        self.safeAreaInsets = safeAreaInsets
        self.onClose = onClose
        _panel = State(initialValue: panel)
        _shownPanel = State(initialValue: panel ?? .lyrics)
        _panelsReady = State(initialValue: panel != nil)
    }
    /// The album's moving cover, unless something speaks against motion.
    private var motion: MotionArtworkStore.Cover? {
        reduceMotion || savesPower ? nil : store.motionArtwork.cover
    }
    @State private var savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var tint: Color { Color(appearance.playerTint) }
    private var lowerTint: Color { Color(appearance.playerLowerTint) }
    /// The title and artist on iPhone, whose text stops growing at the largest standard size.
    private var headingHeight: CGFloat { min(72, scaledHeadingHeight) }

    var body: some View {
        GeometryReader { geometry in
            let fold = geometry.fold, panes = panes(in: geometry.size, fold: fold)
            let spacious = geometry.isSpaciousForPlayer
            ZStack {
                if let song = interface.current {
                    Group {
                        if spacious, panes != nil, geometry.size.height >= 700 {
                            sideways(song, size: geometry.size)
                        } else if let panes {
                            wide(song, panes)
                        } else {
                            column(song, size: geometry.size, spacious: spacious)
                        }
                    }
                    // Turning an iPad swaps the layouts at once, or both would fade while the screen turns.
                    .transition(.identity)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .contentShape(Rectangle())
        .onReceive(
            NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)
        ) { _ in savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        .onChange(of: interface.currentID) { _, _ in artistTask?.cancel() }
        .onChange(of: store.sessionID) { _, _ in
            artistTask?.cancel()
            panel = nil
            artistError = nil
        }
        .onDisappear { artistTask?.cancel() }
        .onChange(of: store.playerPanelRequest, initial: true) { _, request in
            guard let request else { return }
            store.playerPanelRequest = nil
            shownPanel = request
            panel = request
        }
        .task {
            // After the player has slid in, so building the panels can't hold that up.
            try? await Task.sleep(for: .milliseconds(600))
            panelsReady = true
        }
        .task(id: "\(isOpen):\(panelsReady):\(lyrics.edition)") {
            panelsRehearse = false
            guard !isOpen, panelsReady, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            panelsRehearse = true
            guard (try? await Task.sleep(for: .seconds(0.3))) != nil else { return }
            // Nothing invisible is left to draw after that.
            panelsRehearse = false
            panelsPrimed = false
        }
        .task(id: "\(store.sessionID):\(interface.currentID ?? "")") { await lyrics.load(from: store) }
        .task(id: interface.queue.upcoming.first?.coverArt) {
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            await PlayerArtwork.prepare(interface.queue.upcoming.first?.coverArt, in: store)
        }
        // Pages chosen from a song's menu open underneath.
        .onChange(of: store.pageRequest) { _, page in if page != nil { close() } }
        .newPlaylistPrompt()
        .sharePresentation()
        .downloadPresentation(fromPlayer: true)
        .accessibilityAction(.escape) { close() }
        .accessibilityAction(named: Text("Close player")) { close() }
        .accessibilityAction(named: Text("Show lyrics")) { if panel != .lyrics { toggle(.lyrics) } }
        .accessibilityAction(named: Text("Show queue")) { if panel != .queue { toggle(.queue) } }
        .alert("Artist unavailable", isPresented: $artistError.isPresent()) {
            Button("OK", role: .cancel) { artistError = nil }
        } message: {
            Text(artistError ?? "")
        }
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

    /// Held upright, laid out like Apple Music: the controls sit at fixed heights above the bottom edge and
    /// the artwork fills what's left. The queue opens above the progress bar. Lyrics take the whole screen,
    /// and the controls return once they close. A `spacious` screen has artwork as wide as its controls, and
    /// shuffle and repeat among them.
    private func column(_ song: Song, size: CGSize, spacious: Bool) -> some View {
        let insets = safeAreaInsets, available = size.width - insets.leading - insets.trailing
        let margin: CGFloat = 32, thumbnail: CGFloat = 72
        // Each row by its middle, counted up from the bottom one.
        let bottomRow = size.height - max(insets.bottom, 20) - 32, volume = bottomRow - 52
        let transport = bottomRow - 137 - (interface.error == nil ? 0 : playbackErrorHeight + 12)
        let seek = transport - 84.5, title = seek - 60
        let top = insets.top + 33, room = max(0, title - headingHeight / 2 - top)
        let width = min(available, spacious ? max(420, min(available * 0.8, room - 16)) + 2 * margin : 480)
        let left = insets.leading + (available - width) / 2, content = width - 2 * margin
        let full = max(0, min(spacious ? content : width - 48, room - 16))
        let extra = max(0, room - full - 40) * (spacious ? 0.75 : 0.5)
        let corner = PlayerArtwork.Corner(
            side: thumbnail,
            offset: CGSize(width: margin + (thumbnail - width) / 2, height: (thumbnail - full) / 2 - extra))
        let panelTop = top + thumbnail + 15
        let lyricsHeight = max(0, size.height - panelTop + Self.panelFade)
        let queueHeight = max(0, seek - 22 - panelTop + Self.panelFade), showsLyrics = panel == .lyrics
        // Phones have room for a tall moving cover. It's as high as the clip, unless the controls start before that.
        let tall = spacious ? nil : motion?.tall
        let artworkLeft = left + (width - full) / 2, artworkTop = top + extra
        // A little past the edges, which it then reaches before its spring has quite settled.
        let overlap: CGFloat = 6
        let stage = CGRect(
            x: -artworkLeft - overlap, y: -artworkTop - overlap, width: size.width + 2 * overlap,
            height: min(size.width * 4 / 3, title + headingHeight / 2) + overlap)
        return ZStack(alignment: .topLeading) {
            Color.clear
            panels(showsModes: !spacious, queueHeight: queueHeight)
                .modifier(
                    PanelMotion(
                        isOpen: isOpen, primed: panelsPrimed || panelsRehearse, travel: full * 0.8,
                        reduceMotion: reduceMotion)
                )
                .frame(width: content + 2 * Self.panelMargin, height: lyricsHeight)
                .mask(alignment: .top) {
                    PanelFade().frame(height: shownPanel == .queue ? queueHeight : lyricsHeight)
                        .animation(switching ? move : nil, value: shownPanel)
                }
                .offset(x: left + margin - Self.panelMargin, y: panelTop - Self.panelFade)
            PlayerArtwork(
                id: song.coverArt, image: $cover, raised: interface.isPlaying || interface.buffering,
                motion: tall ?? motion?.square, stage: tall == nil ? nil : stage,
                plays: interface.isPlaying && !(isOpen && tall != nil), corner: corner, isOpen: isOpen
            )
            .frame(width: full, height: full).offset(x: artworkLeft, y: artworkTop)
            // The panel opens over a tall cover on its way to the corner.
            .zIndex(tall == nil ? 0 : -1)
            closeButton(side: thumbnail).offset(x: left + margin, y: top)
            headings(
                song, width: content, inset: thumbnail + 12, height: headingHeight,
                closedAt: title - headingHeight / 2, openAt: top + (thumbnail - headingHeight) / 2
            ).offset(x: left + margin)
            ZStack(alignment: .top) {
                Color.clear.allowsHitTesting(false)
                PlayerSeekView().offset(y: seek - 22)
                VStack(spacing: 12) {
                    transportControls(showsModes: spacious)
                    playbackError
                }.offset(y: transport - 36)
                PlayerVolumeView().offset(y: volume - 22)
                Group {
                    if spacious {
                        // The icons line up with the ends of the bars, not the edges of their buttons.
                        cornerControls.padding(.horizontal, -11)
                    } else {
                        bottomControls
                    }
                }.offset(y: bottomRow - 22)
            }
            .frame(width: content)
            // One layer to fade and move. Otherwise every symbol is drawn again at each step of the way.
            .compositingGroup()
            .opacity(showsLyrics ? 0 : 1).animation(fade(in: !showsLyrics, delay: 0.13), value: showsLyrics)
            .allowsHitTesting(!showsLyrics).accessibilityHidden(showsLyrics)
            .geometryGroup()
            .offset(x: left + margin, y: showsLyrics && !reduceMotion ? 40 : 0)
            .animation(move, value: showsLyrics)
            closeHandle.frame(maxWidth: .infinity).offset(y: insets.top - 7)
        }
        // The controls explain what went wrong and offer another try.
        .onChange(of: interface.error) { _, error in if error != nil, panel == .lyrics { toggle(.lyrics) } }
    }

    /// iPad on its side, laid out like Apple Music: one column of artwork and controls in the middle, which moves
    /// over to make room for the panel. The buttons in the corners stay where they are.
    private func sideways(_ song: Song, size: CGSize) -> some View {
        let insets = safeAreaInsets, margin: CGFloat = 54
        let width = size.width - insets.leading - insets.trailing
        // Each row by its middle, counted up from the bottom one.
        let bottomRow = size.height - max(insets.bottom, 20) - 38
        let error = interface.error == nil ? 0 : playbackErrorHeight + 12
        let top = insets.top + 40, room = max(0, bottomRow - 252 - error - top)
        let side = min(room, (width - 3 * margin) / 2), content = max(side, 340)
        // What a large screen leaves over goes above and below the column.
        let lift = (room - side) / 2, transport = bottomRow - 106 - error - lift
        let open = insets.leading + margin, closed = insets.leading + (width - content) / 2
        let panelLeft = open + content + margin, panelTop = insets.top + 40
        return ZStack(alignment: .topLeading) {
            Color.clear
            panels(showsModes: false)
                .modifier(
                    PanelMotion(
                        isOpen: isOpen, primed: panelsPrimed || panelsRehearse, travel: 40, reduceMotion: reduceMotion)
                )
                .frame(
                    width: max(0, size.width - insets.trailing - margin - panelLeft) + 2 * Self.panelMargin,
                    height: max(0, bottomRow - 28 - panelTop + Self.panelFade)
                )
                .mask { PanelFade() }
                .offset(x: panelLeft - Self.panelMargin, y: panelTop - Self.panelFade)
            ZStack(alignment: .top) {
                Color.clear.allowsHitTesting(false)
                PlayerArtwork(
                    id: song.coverArt, image: $cover, raised: interface.isPlaying || interface.buffering,
                    motion: motion?.square, plays: interface.isPlaying
                )
                .frame(width: side, height: side).offset(y: top + lift)
                heading(song, compact: false).frame(height: headingHeight)
                    .offset(y: transport - 99 - headingHeight / 2)
                PlayerSeekView().offset(y: transport - 57 - 22)
                VStack(spacing: 12) {
                    transportControls(showsModes: true)
                    playbackError
                }.offset(y: transport - 36)
                PlayerVolumeView().offset(y: bottomRow - 48 - lift - 22)
            }
            .frame(width: content)
            .geometryGroup()
            .offset(x: isOpen ? open : closed)
            .animation(move, value: isOpen)
            cornerControls.padding(.leading, insets.leading + 44).padding(.trailing, insets.trailing + 44)
                .offset(y: bottomRow - 22)
            closeHandle.frame(maxWidth: .infinity).offset(y: insets.top)
        }
    }

    /// iPhone on its side, or an iPhone Duo partly folded: the artwork or a panel in one pane and the
    /// controls in the other. Also for iPad windows too short to stack the two.
    private func wide(_ song: Song, _ panes: PlayerLayout.Panes) -> some View {
        let side = max(0, min(640, panes.content.width - 24, panes.content.height - 24))
        let width = min(520, panes.controls.width)
        return ZStack(alignment: .topLeading) {
            Color.clear
            ZStack {
                PlayerArtwork(
                    id: song.coverArt, image: $cover, motion: motion?.square, plays: interface.isPlaying && !isOpen
                )
                .frame(width: side, height: side)
                .opacity(isOpen ? 0 : 1).animation(fade(in: !isOpen, delay: 0.1), value: isOpen)
                panels(showsModes: true)
                    .modifier(
                        PanelMotion(
                            isOpen: isOpen, primed: panelsPrimed || panelsRehearse, travel: 24,
                            reduceMotion: reduceMotion)
                    )
                    .mask { PanelFade() }
            }
            .frame(width: panes.content.width, height: panes.content.height)
            .offset(x: panes.content.minX, y: panes.content.minY)
            VStack(spacing: 12) {
                heading(song, compact: false).frame(height: headingHeight).padding(.horizontal, 12)
                PlayerSeekView().padding(.horizontal, 12)
                transportControls(showsModes: false)
                playbackError
                if panes.controls.height >= 350 { PlayerVolumeView().padding(.horizontal, 12) }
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
                PlayerQueueView(showsModes: showsModes, isVisible: panel == .queue).frame(height: queueHeight).modifier(
                    shows(.queue))
            }
        }.foregroundStyle(.white)
    }

    private func shows(_ value: PlayerPanel) -> PanelVisibility {
        PanelVisibility(
            shown: shownPanel == value, active: panel == value, rehearses: panelsRehearse && !isOpen,
            animates: switching)
    }

    /// The title below the artwork and the smaller one beside it. They travel together, one fading into
    /// the other on the way.
    private func headings(
        _ song: Song, width: CGFloat, inset: CGFloat, height: CGFloat, closedAt: CGFloat,
        openAt: CGFloat
    ) -> some View {
        ZStack(alignment: .topTrailing) {
            heading(song, compact: false).frame(width: width, height: height)
                .opacity(isOpen ? 0 : 1).animation(fade(in: !isOpen, delay: 0.15), value: isOpen)
                .allowsHitTesting(!isOpen).accessibilityHidden(isOpen)
            heading(song, compact: true).frame(width: max(0, width - inset), height: height)
                .opacity(isOpen ? 1 : 0).animation(fade(in: isOpen, delay: 0.2), value: isOpen)
                .allowsHitTesting(isOpen).accessibilityHidden(!isOpen)
        }
        // Moves both as one, or the text would travel with the delay meant only for its fade.
        .geometryGroup()
        .offset(y: isOpen ? openAt : closedAt)
        .animation(move, value: isOpen)
    }

    /// The title and artist with the song's buttons beside them, as in Apple Music. It's `compact` beside the
    /// small artwork.
    private func heading(_ song: Song, compact: Bool) -> some View {
        let size = min(titleSize, 24)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                // Each a layer of its own, which can move without the text being drawn again.
                Text(song.title).font(compact ? .headline : .system(size: size, weight: .semibold)).compositingGroup()
                    // Added to the colours behind it as in Apple Music, which makes it a touch heavier.
                    .blendMode(.plusLighter)
                Button {
                    artistTask = Task { await openArtist(song) }
                } label: {
                    Text(song.artistName).font(compact ? .subheadline : .system(size: size))
                        .foregroundStyle(tint.opacity(0.64)).compositingGroup()
                }.disabled(openingArtist).accessibilityHint("Open artist page")
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                FavoriteToggle(id: song.id, starred: song.starred, kind: .song) { symbol in
                    Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                // Otherwise a song change would look and feel like a tap on the star.
                .id(song.id)
                menu(for: song)
            }
            .font(.system(size: 21.5, weight: .semibold))
            // The dots line up with the end of the progress bar, not the edge of their button.
            .padding(.trailing, -6)
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// The playback buttons, between shuffle and repeat where the queue doesn't have those.
    private func transportControls(showsModes: Bool) -> some View {
        let queue = interface.queue
        return HStack(spacing: 0) {
            if showsModes { modeButton("shuffle", label: "Shuffle", on: queue.shuffled) { player.toggleShuffle() } }
            transportButton("Previous track", action: { player.previous() }) {
                Image(systemName: "backward.fill").font(.system(size: 29.5))
            }
            transportButton(
                interface.isPlaying || interface.buffering ? "Pause" : "Play", bounces: false,
                action: { player.toggle() }
            ) {
                PlayPauseSymbol(isPlaying: interface.isPlaying || interface.buffering, loading: interface.buffering)
            }
            transportButton("Next track", action: { player.next() }) {
                Image(systemName: "forward.fill").font(.system(size: 29.5))
            }
            if showsModes {
                modeButton(
                    queue.repeatMode == .one ? "repeat.1" : "repeat", label: "Repeat", on: queue.repeatMode != .off
                ) { player.cycleRepeat() }
                .accessibilityValue(queue.repeatMode.rawValue)
            }
        }.foregroundStyle(.white).frame(maxWidth: .infinity)
    }

    private func transportButton(
        _ label: String, bounces: Bool = true, action: @escaping () -> Void, @ViewBuilder icon: () -> some View
    ) -> some View {
        Button(action: action) { icon().frame(maxWidth: 105.5).frame(height: 72).contentShape(Rectangle()) }
            .buttonStyle(TransportButtonStyle(bounces: bounces)).accessibilityLabel(label).hoverEffect()
    }

    /// Shuffle or repeat, cut out of a pale circle while it's on.
    private func modeButton(_ symbol: String, label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            cutOutIcon(symbol, font: .system(size: 16, weight: .semibold), on: on)
        }
        .foregroundStyle(tint.opacity(0.64)).buttonStyle(PlayerButtonStyle())
        .accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : []).hoverEffect()
    }

    /// Lyrics, AirPlay and the queue, as in Apple Music on iPhone.
    private var bottomControls: some View {
        HStack(spacing: 70) {
            lyricsButton
            AirPlayButton { player.claimNowPlaying() }
            queueButton
                .overlay { if panel != .queue { modeBadge.offset(x: 20, y: -18).allowsHitTesting(false) } }
        }.buttonStyle(.plain)
    }

    /// The same buttons as Apple Music arranges them on iPad.
    private var cornerControls: some View {
        HStack(spacing: 10) {
            AirPlayButton { player.claimNowPlaying() }
            Spacer(minLength: 0)
            lyricsButton
            queueButton
        }
    }

    private var lyricsButton: some View {
        panelButton("Lyrics", hint: "lyrics", value: .lyrics, symbol: "quote.bubble", size: 20)
    }

    private var queueButton: some View {
        panelButton("Queue", hint: "play queue", value: .queue, symbol: "list.bullet", size: 20.5)
    }

    /// Shows on the queue button that songs repeat or play in a random order.
    @ViewBuilder private var modeBadge: some View {
        let queue = interface.queue
        let symbol: String? =
            switch queue.repeatMode {
            case .one: "repeat.1"
            case .all: "repeat"
            case .off: queue.shuffled ? "shuffle" : nil
            }
        if let symbol {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                .frame(width: 20, height: 20).background(lowerTint.opacity(0.13), in: .circle)
                .accessibilityHidden(true)
        }
    }

    /// Opens or closes a panel.
    private func panelButton(_ title: String, hint: String, value: PlayerPanel, symbol: String, size: CGFloat)
        -> some View
    {
        let selected = panel == value
        return Button {
            toggle(value)
        } label: {
            cutOutIcon(symbol, font: .system(size: size, weight: .medium), on: selected)
        }
        .foregroundStyle(lowerTint.opacity(0.64))
        .buttonStyle(PlayerButtonStyle(onPress: prepare))
        .accessibilityLabel(title).accessibilityHint(selected ? "Close \(hint)" : "Open \(hint)")
        .accessibilityIdentifier(value.identifier)
        .accessibilityAddTraits(selected ? .isSelected : []).hoverEffect()
    }

    /// While it's on, the icon is cut out of a filled circle, solid if it can be.
    private func cutOutIcon(_ symbol: String, font: Font, on: Bool) -> some View {
        ZStack {
            Image(systemName: symbol).font(font).opacity(on ? 0 : 1)
            Circle().overlay {
                Image(systemName: symbol).symbolVariant(.fill).font(font).foregroundStyle(.black)
                    .blendMode(.destinationOut)
            }
            .compositingGroup().frame(width: 38, height: 38).opacity(on ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.15), value: on)
        .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    /// The small artwork, which closes the panel. The lyrics cover the button that opened them.
    private func closeButton(side: CGFloat) -> some View {
        Color.clear.frame(width: side, height: side).contentShape(Rectangle())
            .onTapGesture { if let panel { toggle(panel) } }
            .allowsHitTesting(isOpen)
            .accessibilityElement().accessibilityHidden(!isOpen).accessibilityAddTraits(.isButton)
            .accessibilityLabel(shownPanel == .lyrics ? "Close lyrics" : "Close play queue")
    }

    private var closeHandle: some View {
        Button {
            close()
        } label: {
            PlayerHandle(color: tint.opacity(0.4)).frame(width: 60, height: 4)
                .frame(width: 88, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Close player").hoverEffect()
    }

    @ViewBuilder private var playbackError: some View {
        if let error = interface.error {
            VStack(spacing: 6) {
                Text(error).font(.footnote).foregroundStyle(.white).multilineTextAlignment(.center)
                Button("Retry playback", systemImage: "arrow.clockwise") { player.retry() }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func menu(for song: Song) -> some View {
        Menu {
            SongPageActions(song: song) { page in if interface.expanded { store.pageRequest = page } }
            SongActions(song: song)
        } label: {
            Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Actions for \(song.title)")
    }

    private func close() {
        artistTask?.cancel()
        onClose(0)
    }

    private func openArtist(_ song: Song) async {
        guard !openingArtist else { return }
        openingArtist = true
        defer { openingArtist = false }
        let session = store.sessionID
        let result: Result<Artist, any Error>
        do { result = .success(try await store.artistPage(for: song)) } catch { result = .failure(error) }
        guard !Task.isCancelled, store.sessionID == session, interface.currentID == song.id,
            interface.expanded
        else { return }
        switch result {
        case .success(let artist): store.pageRequest = .artist(artist)
        case .failure(let error): artistError = friendlyError(error)
        }
    }
}

extension GeometryProxy {
    /// Where the screen folds, reported only while an iPhone Duo is partly folded.
    var fold: CGRect? {
        guard #available(iOS 27.1, *) else { return nil }
        return reservedRegions(kind: .division).first?.frame
    }

    /// Whether the player uses its iPad layouts.
    var isSpaciousForPlayer: Bool { fold == nil && size.width >= 600 && size.height >= 600 }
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
    /// Draws the panel ahead of time. Panels are too faint to see while they're closed.
    let rehearses: Bool
    let animates: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : rehearses ? 0.5 : 0).animation(
                animates ? .easeInOut(duration: 0.2) : nil, value: shown
            )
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
