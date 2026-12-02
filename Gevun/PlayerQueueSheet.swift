import SwiftUI
import GevunCore

/// The queue, as a sheet, or as a panel inside the iPad player (`embedded`), where the playing song
/// is already shown beside it.
struct PlayerQueueSheet: View {
    var embedded = false
    /// Closes the panel. Without it, the close button dismisses the sheet.
    var onClose: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    var body: some View {
        NavigationStack {
            PlayerQueueView(embedded: embedded, onSelect: { if !embedded { dismiss() } })
                .background { if !embedded { AppBackground() } }
                .scrollContentBackground(.hidden)
                .toolbarBackground(.hidden, for: .navigationBar)
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    Color.clear.frame(height: 20).accessibilityHidden(true)
                }
                .scrollEdgeEffectStyle(.soft, for: .vertical)
                .navigationTitle("Queue").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if interface.queue.index + 1 < interface.queue.songs.count {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Clear") { store.player.clearUpcoming() }
                                .accessibilityLabel("Clear up next")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .close) {
                            if let onClose { onClose() } else { dismiss() }
                        }
                    }
                }
        }
        .newPlaylistPrompt()
        .sharePresentation()
        .downloadPresentation(fromPlayer: true)
    }
}

private struct PlayerQueueView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    private var player: PlayerStore { store.player }
    let embedded: Bool
    let onSelect: () -> Void
    private var upNext: Int { max(0, interface.queue.songs.count - interface.queue.index - 1) }
    var body: some View {
        // When the sheet is wider than tall, the playing song sits beside the list instead of at its
        // top. In the player's panel the player already shows it.
        GeometryReader { proxy in
            let sideways = !embedded && proxy.size.width > proxy.size.height
            HStack(spacing: 0) {
                if sideways { NowPlayingSummary().frame(width: 260) }
                list(sideways: sideways)
            }
        }
    }

    private func list(sideways: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if upNext > 0 {
                    Text("\(upNext.counted("track")) up next")
                        .font(.caption).foregroundStyle(theme.secondary).padding(.bottom, 4)
                }
                if !sideways, !embedded, let song = interface.current {
                    HStack(spacing: 10) {
                        ArtworkView(id: song.coverArt, size: 192).frame(width: 60, height: 60)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(song.title).font(.headline).foregroundStyle(theme.accent).lineLimit(2)
                            Text(song.artistName).font(.caption).foregroundStyle(theme.secondary).lineLimit(1)
                        }
                        Spacer()
                        PlayingIndicator()
                    }.padding(.vertical, 4)
                    RowDivider().padding(.vertical, 8)
                }
                if interface.queue.index + 1 < interface.queue.songs.count {
                    ForEach(
                        Array(interface.queue.songs.enumerated()).filter { $0.offset > interface.queue.index },
                        id: \.offset
                    ) { index, song in
                        VStack(spacing: 0) {
                            SongRow(song: song, remove: ("Remove from Queue", { player.removeFromQueue(at: index) })) {
                                player.select(index)
                                onSelect()
                            }
                            RowDivider()
                        }
                    }
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "music.note.list").font(.title2)
                            .foregroundStyle(theme.secondary).padding(.bottom, 4)
                        Text("Nothing up next").font(.headline)
                        Text("Choose Play next or Add to queue from any song’s menu.")
                            .font(.subheadline).foregroundStyle(theme.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 32).accessibilityElement(children: .combine)
                }
            }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 12)
                .frame(maxWidth: 720).frame(maxWidth: .infinity)
        }.scrollEdgeEffectStyle(.soft, for: .all)
    }
}
