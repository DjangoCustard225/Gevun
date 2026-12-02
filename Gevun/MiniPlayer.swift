import SwiftUI
import GevunCore

/// The playing song above the tab bar. On a wide screen it carries the full set of controls, as
/// Apple Music does on iPad: shuffle, previous, play, next and repeat, the song, then lyrics and
/// the queue.
struct MiniPlayer: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    private var player: PlayerStore { store.player }
    private var wide: Bool { horizontalSizeClass == .regular && placement != .inline }

    var body: some View {
        if let song = interface.current {
            Group {
                if wide { wideBar(song) } else { compactBar(song) }
            }
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    private func compactBar(_ song: Song) -> some View {
        HStack(spacing: 4) {
            songButton(song)
            playButton
            control("forward.fill", label: "Next track") { player.next() }
        }.padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 4)
    }

    private func wideBar(_ song: Song) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                toggle(
                    "shuffle", label: "Shuffle", on: interface.queue.shuffled,
                    value: interface.queue.shuffled ? "On" : "Off"
                ) { player.toggleShuffle() }
                control("backward.fill", label: "Previous track") { player.previous() }
                playButton
                control("forward.fill", label: "Next track") { player.next() }
                toggle(
                    interface.queue.repeatMode == .one ? "repeat.1" : "repeat", label: "Repeat",
                    on: interface.queue.repeatMode != .off, value: interface.queue.repeatMode.rawValue
                ) { player.cycleRepeat() }
            }
            songButton(song)
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity)
            HStack(spacing: 2) {
                control("quote.bubble", label: "Lyrics") { open(.lyrics) }
                control("list.bullet", label: "Queue") { open(.queue) }
            }
        }.padding(.horizontal, 10).padding(.vertical, 4)
    }

    private func songButton(_ song: Song) -> some View {
        Button {
            player.expanded = true
        } label: {
            HStack(spacing: 10) {
                ArtworkView(id: song.coverArt, size: 128, cornerRadius: Theme.playerArtworkCornerRadius)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    Text(interface.error == nil ? song.artistName : "Playback needs attention")
                        .font(.caption2).foregroundStyle(theme.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(
            "Now playing: \(song.title) by \(song.artistName). Open player"
        ).accessibilityIdentifier("mini-player")
    }

    private var playButton: some View {
        Button {
            player.toggle()
        } label: {
            Group {
                if interface.buffering {
                    ProgressView().tint(theme.accent)
                } else {
                    Image(systemName: interface.isPlaying ? "pause.fill" : "play.fill").font(.title3)
                }
            }.frame(width: 44, height: 44)
        }.buttonStyle(.plain).foregroundStyle(.white).accessibilityLabel(
            interface.isPlaying || interface.buffering ? "Pause" : "Play")
    }

    private func control(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title3).frame(width: 44, height: 44)
        }
        .buttonStyle(.plain).foregroundStyle(.white).accessibilityLabel(label)
    }

    /// A control for a setting that's on or off, tinted while it's on.
    private func toggle(
        _ symbol: String, label: String, on: Bool, value: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 40, height: 44)
        }
        .buttonStyle(.plain).foregroundStyle(on ? theme.accent : .white.opacity(0.7))
        .accessibilityLabel(label).accessibilityValue(value)
    }

    /// Opens the player with lyrics or the queue showing.
    private func open(_ panel: PlayerPanel) {
        store.playerPanelRequest = panel
        player.expanded = true
    }
}
