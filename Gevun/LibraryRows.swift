import SwiftUI
import GevunCore

/// Marks the song that's playing with the Dynamic Island's visualizer: five thin bars, bass on the
/// left and treble on the right, that move with the music. They're tinted with the cover's colour
/// and fade to white at the top. Paused, they shrink into five dimmed dots, so the song is still
/// marked; with Reduce Motion they stay as dots.
struct PlayingIndicator: View {
    @Environment(ArtworkAppearance.self) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PlaybackInterfaceState.self) private var interface
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 17

    var body: some View {
        let width = max(1.5, height * 0.13), gap = height * 0.15, bands = CGFloat(AudioLevelMeter.bands)
        LevelBars(
            meter: interface.levels, moving: interface.isPlaying && !reduceMotion,
            // Behind the player the bars stand still, which leaves the time to the player.
            covered: interface.expanded, barWidth: width, gap: gap,
            tint: UIColor(appearance.theme.playerPrimary.mix(with: .white, by: 0.15))
        )
        .frame(width: width * bands + gap * (bands - 1), height: height)
        .opacity(interface.isPlaying ? 1 : 0.5)
        .animation(.easeOut(duration: 0.25), value: interface.isPlaying)
        .accessibilityElement()
        .accessibilityLabel(interface.isPlaying ? "Now playing" : "Paused")
    }
}

/// Plain layers, since the bars change with every frame and SwiftUI would work them all out anew each time.
private struct LevelBars: UIViewRepresentable {
    let meter: AudioLevelMeter
    let moving: Bool
    let covered: Bool
    let barWidth: CGFloat
    let gap: CGFloat
    let tint: UIColor

    func makeUIView(context: Context) -> BarsView { BarsView(meter: meter) }

    func updateUIView(_ view: BarsView, context: Context) {
        view.barWidth = barWidth
        view.gap = gap
        view.tint = tint
        view.moving = moving
        view.covered = covered
    }

    final class BarsView: UIView {
        private let meter: AudioLevelMeter
        private let bars = (0..<AudioLevelMeter.bands).map { _ in CAGradientLayer() }
        private var motion = BarMotion()
        private var clock: CADisplayLink?
        var barWidth: CGFloat = 2 { didSet { if barWidth != oldValue { setNeedsLayout() } } }
        var gap: CGFloat = 2 { didSet { if gap != oldValue { setNeedsLayout() } } }
        var tint = UIColor.white { didSet { if tint != oldValue { color() } } }
        var moving = false { didSet { if moving != oldValue { run() } } }
        var covered = false { didSet { if covered != oldValue { run() } } }

        init(meter: AudioLevelMeter) {
            self.meter = meter
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            for bar in bars { layer.addSublayer(bar) }
            color()
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _: UITraitCollection) in
                view.color()
            }
        }
        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        private func color() {
            let top = UIColor.label.withAlphaComponent(0.9).resolvedColor(with: traitCollection)
            for bar in bars { bar.colors = [top.cgColor, tint.cgColor] }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // The clock holds on to the view, so it ends as the view leaves the screen.
            clock?.invalidate()
            clock = nil
            run()
        }

        private func run() {
            guard window != nil else { return }
            if clock == nil {
                let clock = CADisplayLink(target: self, selector: #selector(step))
                clock.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
                clock.add(to: .main, forMode: .common)
                self.clock = clock
            }
            clock?.isPaused = covered || !moving && motion.isResting
        }

        /// The bars glide between the meter's readings, and into dots once the music stops.
        @objc private func step(_ clock: CADisplayLink) {
            motion.step(toward: moving ? meter.levels : [], at: clock.targetTimestamp)
            place()
            if !moving, motion.isResting { clock.isPaused = true }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            place()
        }

        private func place() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (index, bar) in bars.enumerated() {
                // At rest a bar is as tall as it is wide: a dot.
                let height = barWidth + (bounds.height - barWidth) * motion.heights[index]
                bar.frame = CGRect(
                    x: CGFloat(index) * (barWidth + gap), y: (bounds.height - height) / 2, width: barWidth,
                    height: height)
                bar.cornerRadius = barWidth / 2
            }
            CATransaction.commit()
        }
    }
}

/// The bars' shown heights, eased toward the meter's levels each frame: quick to rise with a beat,
/// slower to fall.
private struct BarMotion {
    private(set) var heights = [CGFloat](repeating: 0, count: AudioLevelMeter.bands)
    private var last: Double?
    var isResting: Bool { heights.allSatisfy { $0 < 0.005 } }

    mutating func step(toward targets: [Float], at time: Double) {
        let elapsed = min(0.1, max(0, time - (last ?? time)))
        last = time
        for band in heights.indices {
            let target = band < targets.count ? CGFloat(targets[band]) : 0
            let rate: Double = target > heights[band] ? 28 : 8
            heights[band] += (target - heights[band]) * CGFloat(1 - exp(-rate * elapsed))
        }
    }
}

/// Marks a song while it's the one playing, and shows `other` the rest of the time. Apart from its row, so
/// the other rows stay as they are when the song changes.
struct PlayingMark<Other: View>: View {
    @Environment(PlaybackInterfaceState.self) private var interface
    let songID: String
    @ViewBuilder let other: Other
    var body: some View { if interface.currentID == songID { PlayingIndicator() } else { other } }
}

/// What a row shows after its title: whether the song is playing, and whether it's downloaded. One view
/// rather than two, since every row in a long list has it.
struct SongMarks: View {
    @Environment(PlaybackInterfaceState.self) private var interface
    @Environment(AppStore.self) private var store
    let songID: String
    var body: some View {
        if interface.currentID == songID { PlayingIndicator() }
        if store.isDownloaded(songID) { DownloadedMark.symbol }
    }
}

struct SongRow: View {
    /// Lines dividers up with the title, past the cover.
    static let dividerInset: CGFloat = 66
    @Environment(\.appTheme) private var theme
    let song: Song
    let action: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Button(action: action) {
                HStack(spacing: 10) {
                    ArtworkView(id: song.coverArt, size: 192).frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(song.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                        Text(song.artistName).font(.caption).foregroundStyle(theme.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    SongMarks(songID: song.id)
                }.frame(minHeight: 44).contentShape(Rectangle()).padding(.vertical, 4)
            }.buttonStyle(.card)
            SongMenu(song: song) { SongActions(song: song) }
        }
    }
}

/// Small cover with a one-line title and artist, for lists that pick or reorder songs.
struct CompactSongLabel: View {
    @Environment(\.appTheme) private var theme
    let song: Song
    var artwork: CGFloat = 44
    var body: some View {
        HStack(spacing: 10) {
            ArtworkView(id: song.coverArt, size: 192).frame(width: artwork, height: artwork)
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                Text(song.artistName).font(.caption).foregroundStyle(theme.secondary).lineLimit(1)
            }
        }
    }
}

struct ArtistRow: View {
    /// Lines dividers up with the name, past the round picture.
    static let dividerInset: CGFloat = 74
    let artist: Artist
    var body: some View {
        HStack(spacing: 10) {
            ArtistPortraitView(artist: artist, size: 192).frame(width: 64, height: 64).clipShape(Circle())
            Text(artist.name).font(.headline).foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 4).contentShape(Rectangle())
    }
}

/// Songs in a list; tapping one plays the whole list from there.
struct SongList: View {
    @Environment(AppStore.self) private var store
    let songs: [Song]
    var dividerInset = SongRow.dividerInset
    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                VStack(spacing: 0) {
                    SongRow(song: song) { store.player.play(songs, at: index) }
                    RowDivider(inset: dividerInset)
                }
            }
        }
    }
}

/// Songs saved on this device; tapping one plays them all from there.
struct DownloadedSongList: View {
    @Environment(AppStore.self) private var store
    let copies: [OfflineSong]
    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(copies.enumerated()), id: \.element.key) { index, copy in
                VStack(spacing: 0) {
                    DownloadedSongRow(copy: copy) { store.player.play(copies.map(\.song), at: index) }
                    RowDivider(inset: DownloadedSongRow.dividerInset)
                }
            }
        }
    }
}

/// Artists as rows, or as a grid of portraits where there's room, each opening its page.
struct ArtistList: View {
    @Environment(\.wideLayout) private var wide
    let artists: [Artist]
    var divided = true
    var body: some View {
        if wide {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 140, maximum: 200), spacing: 20, alignment: .top)], spacing: 24
            ) {
                ForEach(artists) { artist in
                    NavigationLink(value: LibraryPage.artist(artist)) {
                        VStack(spacing: 10) {
                            ArtistPortraitView(artist: artist, size: 600).clipShape(Circle())
                            Text(artist.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                .lineLimit(2).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.card).hoverEffect(.lift).accessibilityIdentifier("artist-item")
                }
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(artists) { artist in
                    VStack(spacing: 0) {
                        NavigationLink(value: LibraryPage.artist(artist)) { ArtistRow(artist: artist) }
                            .buttonStyle(.card).accessibilityIdentifier("artist-item")
                        if divided { RowDivider(inset: ArtistRow.dividerInset) }
                    }
                }
            }
        }
    }
}
