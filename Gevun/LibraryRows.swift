import SwiftUI
import GevunCore

/// Marks the song that's playing with the Dynamic Island's visualizer: five thin bars, bass on the
/// left and treble on the right, that move with the music. They're tinted with the cover's colour
/// and fade to white at the top. Paused, they shrink into five dimmed dots, so the song is still
/// marked; with Reduce Motion they stay as dots.
struct PlayingIndicator: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PlaybackInterfaceState.self) private var interface
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 17
    @State private var motion = BarMotion()
    /// True briefly after pausing, while the bars shrink into dots.
    @State private var settling = false

    var body: some View {
        let moving = interface.isPlaying && !reduceMotion
        let barWidth = max(1.5, height * 0.13)
        // Every display frame, so the bars glide between the meter's readings and into dots.
        TimelineView(.animation(paused: !moving && !settling)) { context in
            let heights = motion.step(
                toward: moving ? interface.levels.levels : [], at: context.date)
            HStack(spacing: height * 0.15) {
                ForEach(0..<AudioLevelMeter.bands, id: \.self) { band in
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.primary.opacity(0.9), theme.playerPrimary.mix(with: .white, by: 0.15)],
                                startPoint: .top, endPoint: .bottom)
                        )
                        // At rest a bar is as tall as it is wide: a dot.
                        .frame(width: barWidth, height: barWidth + (height - barWidth) * heights[band])
                }
            }
            .frame(height: height)
        }
        .opacity(interface.isPlaying ? 1 : 0.5)
        .animation(.easeOut(duration: 0.25), value: interface.isPlaying)
        .task(id: moving) {
            // Keep drawing for a moment after a pause, so the bars shrink into dots.
            guard !moving else { return }
            settling = true
            try? await Task.sleep(for: .milliseconds(600))
            settling = false
        }
        .accessibilityElement()
        .accessibilityLabel(interface.isPlaying ? "Now playing" : "Paused")
    }
}

/// The bars' shown heights, eased toward the meter's levels each frame: quick to rise with a beat,
/// slower to fall. Not observed, since the timeline redraws every frame anyway.
private final class BarMotion {
    private var heights = [CGFloat](repeating: 0, count: AudioLevelMeter.bands)
    private var last: Date?

    func step(toward targets: [Float], at date: Date) -> [CGFloat] {
        let elapsed = min(0.1, max(0, date.timeIntervalSince(last ?? date)))
        last = date
        for band in heights.indices {
            let target = band < targets.count ? CGFloat(targets[band]) : 0
            let rate: Double = target > heights[band] ? 28 : 8
            heights[band] += (target - heights[band]) * CGFloat(1 - exp(-rate * elapsed))
        }
        return heights
    }
}

struct SongRow: View {
    /// Lines dividers up with the title, past the cover.
    static let dividerInset: CGFloat = 66
    @Environment(\.appTheme) private var theme
    @Environment(PlaybackInterfaceState.self) private var interface
    let song: Song
    /// Adds a destructive item to the row's menu, such as "Remove from Queue".
    var remove: (title: String, action: () -> Void)? = nil
    var action: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Button(action: action) {
                HStack(spacing: 10) {
                    ArtworkView(id: song.coverArt, size: 192).frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(song.title).font(.subheadline.weight(.medium)).foregroundStyle(
                            interface.currentID == song.id ? theme.accent : .primary
                        ).lineLimit(2)
                        Text(song.artistName).font(.caption).foregroundStyle(theme.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if interface.currentID == song.id {
                        // The accent is white like every title, so mark the playing song with a symbol.
                        PlayingIndicator()
                    }
                    DownloadedMark(songID: song.id)
                }.frame(minHeight: 44).contentShape(Rectangle()).padding(.vertical, 4)
            }.buttonStyle(.plain)
            Menu {
                if let remove {
                    SongActions(song: song, remove: remove.action, removeTitle: remove.title)
                } else {
                    SongActions(song: song)
                }
            } label: {
                Image(systemName: "ellipsis").font(.body).foregroundStyle(theme.secondary).frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }.accessibilityLabel("Actions for \(song.title)")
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
            ArtworkView(id: artist.coverArt, size: 192, cornerRadius: 32)
                .frame(width: 64, height: 64).clipShape(Circle())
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
                            ArtworkView(id: artist.coverArt, size: 600, cornerRadius: 0, bordered: false)
                                .clipShape(Circle())
                            Text(artist.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                .lineLimit(2).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).hoverEffect(.lift).accessibilityIdentifier("artist-item")
                }
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(artists) { artist in
                    VStack(spacing: 0) {
                        NavigationLink(value: LibraryPage.artist(artist)) { ArtistRow(artist: artist) }
                            .buttonStyle(.plain).accessibilityIdentifier("artist-item")
                        if divided { RowDivider(inset: ArtistRow.dividerInset) }
                    }
                }
            }
        }
    }
}
