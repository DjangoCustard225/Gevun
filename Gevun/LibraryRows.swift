import SwiftUI
import GevunCore

/// Marks the song that's playing. The bars animate while audio plays and rest while paused.
struct PlayingIndicator: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PlaybackInterfaceState.self) private var interface
    var body: some View {
        Image(systemName: "waveform")
            .symbolEffect(
                .variableColor.iterative.dimInactiveLayers.nonReversing,
                isActive: interface.isPlaying && !reduceMotion
            )
            .foregroundStyle(theme.accent)
            .accessibilityLabel(interface.isPlaying ? "Now playing" : "Paused")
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
                            interface.currentID == song.id ? theme.accent : .white
                        ).lineLimit(2)
                        Text(song.artistName).font(.caption).foregroundStyle(theme.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if interface.currentID == song.id {
                        // The accent is white like every title, so mark the playing song with a symbol.
                        PlayingIndicator().font(.caption)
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
            Text(artist.name).font(.headline).foregroundStyle(.white)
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

/// Artists in a column, each opening its page.
struct ArtistList: View {
    let artists: [Artist]
    var divided = true
    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(artists) { artist in
                VStack(spacing: 0) {
                    NavigationLink {
                        ArtistDetailView(artist: artist)
                    } label: {
                        ArtistRow(artist: artist)
                    }.buttonStyle(.plain).accessibilityIdentifier("artist-item")
                    if divided { RowDivider(inset: ArtistRow.dividerInset) }
                }
            }
        }
    }
}
