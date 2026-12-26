import SwiftUI
import GevunCore

/// The playing song above the tab bar, with play/pause and next.
struct MiniPlayer: View {
    static let artworkPixels = 128
    static let artworkSide: CGFloat = 40
    static let artworkRadius: CGFloat = 8
    /// Where the title starts and how much room the buttons take at the other end.
    static let titleInset: CGFloat = 64
    static let buttonsWidth: CGFloat = 100
    static let spacing: CGFloat = 4
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    private var player: PlayerStore { store.player }

    var body: some View {
        if let song = interface.current {
            HStack(spacing: Self.spacing) {
                Button {
                    player.expanded = true
                } label: {
                    HStack(spacing: 10) {
                        ArtworkView(
                            id: song.coverArt, size: Self.artworkPixels, cornerRadius: Self.artworkRadius,
                            keepsLast: true
                        )
                        .frame(width: Self.artworkSide, height: Self.artworkSide)
                        .background { MiniPlayerProbe(anchor: store.miniPlayer) }
                        MiniPlayerTitle(song: song)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(MiniPlayerButtonStyle(anchor: store.miniPlayer)).accessibilityLabel(
                    "Now playing: \(song.title) by \(song.artistName). Open player"
                ).accessibilityIdentifier("mini-player")
                Button {
                    player.toggle()
                } label: {
                    MiniPlayerSymbol.playPause
                }.buttonStyle(.plain).foregroundStyle(.primary).accessibilityLabel(
                    interface.isPlaying || interface.buffering ? "Pause" : "Play")
                Button {
                    player.next()
                } label: {
                    MiniPlayerSymbol.next
                }
                .buttonStyle(.plain).foregroundStyle(.primary).accessibilityLabel("Next track")
            }.padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 4)
                .transaction { transaction in
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
                // The accessory lives in the tab bar, outside the hidden main content, so it's hidden
                // here too while the full-screen player covers it.
                .accessibilityHidden(interface.expanded)
        }
    }
}

/// Gets the player ready as the finger lands. The glass lights up there, so the title itself doesn't change.
private struct MiniPlayerButtonStyle: ButtonStyle {
    let anchor: MiniPlayerAnchor
    /// What the button opens inside the player. Its symbol fades while it's pressed.
    var panel: PlayerPanel?
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .opacity(panel != nil && pressed ? 0.5 : 1)
            .animation(pressed ? nil : .easeOut(duration: 0.25), value: pressed)
            .onChange(of: pressed) { _, pressed in anchor.onPress?(pressed, panel) }
    }
}

struct MiniPlayerTitle: View {
    @Environment(\.appTheme) private var theme
    @Environment(PlaybackInterfaceState.self) private var interface
    let song: Song

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(song.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
            Text(interface.error == nil ? song.artistName : "Playback needs attention")
                .font(.caption2).foregroundStyle(theme.secondary).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum MiniPlayerSymbol: View {
    case playPause, next

    var body: some View {
        switch self {
        case .playPause: PlayPause()
        case .next: Image(systemName: "forward.fill").font(.title3).frame(width: 44, height: 44)
        }
    }

    private struct PlayPause: View {
        @Environment(\.appTheme) private var theme
        @Environment(PlaybackInterfaceState.self) private var interface
        var body: some View {
            Group {
                if interface.buffering {
                    ProgressView().tint(theme.accent)
                } else {
                    Image(systemName: interface.isPlaying ? "pause.fill" : "play.fill").font(.title3)
                }
            }.frame(width: 44, height: 44)
        }
    }
}

/// The mini player on iPad: a floating bar with every control, sized like Apple Music's.
struct FloatingPlayer: View {
    static let height: CGFloat = 63
    static let artworkSide: CGFloat = 46
    /// How much room the buttons before the cover take.
    static let controlsWidth: CGFloat = 238
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface

    var body: some View {
        if let song = interface.current {
            HStack(spacing: 0) {
                FloatingPlayerTitle(song: song, anchor: store.miniPlayer)
                FloatingPlayerButtons(song: song)
            }
            .frame(height: Self.height)
            .background { MiniPlayerProbe(anchor: store.miniPlayer, isBar: true) }
            .glassEffect(.regular.interactive(), in: .capsule)
            .frame(maxWidth: 690).padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .sharePresentation()
        }
    }
}

/// The bar's playback buttons, cover and title. The player draws them without an `anchor` while it opens, and
/// brings a cover of its own.
struct FloatingPlayerTitle: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    let song: Song
    var anchor: MiniPlayerAnchor?
    private var player: PlayerStore { store.player }

    var body: some View {
        let playing = interface.isPlaying || interface.buffering
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                mode("shuffle", label: "Shuffle", on: interface.queue.shuffled) { player.toggleShuffle() }
                button("backward.fill", label: "Previous track", size: 21) { player.previous() }
                button(playing ? "pause.fill" : "play.fill", label: playing ? "Pause" : "Play", size: 28) {
                    player.toggle()
                }
                button("forward.fill", label: "Next track", size: 21) { player.next() }
                mode(
                    interface.queue.repeatMode == .one ? "repeat.1" : "repeat", label: "Repeat",
                    on: interface.queue.repeatMode != .off
                ) { player.cycleRepeat() }
            }
            .padding(.leading, 12).padding(.trailing, 8).frame(width: FloatingPlayer.controlsWidth)
            .buttonStyle(.plain)
            Button {
                player.expanded = true
            } label: {
                HStack(spacing: 10) {
                    Group {
                        if let anchor {
                            ArtworkView(
                                id: song.coverArt, size: MiniPlayer.artworkPixels,
                                cornerRadius: MiniPlayer.artworkRadius, keepsLast: true
                            ).background { MiniPlayerProbe(anchor: anchor) }
                        } else {
                            Color.clear
                        }
                    }.frame(width: FloatingPlayer.artworkSide, height: FloatingPlayer.artworkSide)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(song.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        Text(interface.error == nil ? song.artistName : "Playback needs attention")
                            .font(.footnote).foregroundStyle(theme.secondary)
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
                // Another song's title is there at once. The glass around it needs its animations.
                .transaction { $0.animation = nil }
            }
            .buttonStyle(MiniPlayerButtonStyle(anchor: store.miniPlayer))
            .accessibilityLabel("Now playing: \(song.title) by \(song.artistName). Open player")
            .accessibilityIdentifier("mini-player")
        }.frame(maxHeight: .infinity)
    }

    private func mode(_ symbol: String, label: String, on: Bool, action: @escaping () -> Void) -> some View {
        button(symbol, label: label, size: 15, weight: .medium, action: action)
            .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(theme.secondary))
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func button(
        _ symbol: String, label: String, size: CGFloat, weight: Font.Weight = .regular, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: weight))
                .contentTransition(.symbolEffect(.replace)).animation(.default, value: symbol)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel(label).hoverEffect()
    }
}

/// The song's menu, the lyrics and the queue at the end of the floating bar.
struct FloatingPlayerButtons: View {
    static let width: CGFloat = 160
    @Environment(AppStore.self) private var store
    let song: Song

    var body: some View {
        HStack(spacing: 0) {
            Menu {
                SongPageActions(song: song) { store.pageRequest = $0 }
                SongActions(song: song)
            } label: {
                icon("ellipsis")
            }.accessibilityLabel("Actions for \(song.title)")
            Button {
                open(.lyrics)
            } label: {
                icon("quote.bubble")
            }.buttonStyle(style(.lyrics)).accessibilityLabel("Lyrics")
            Button {
                open(.queue)
            } label: {
                icon("list.bullet")
            }.buttonStyle(style(.queue)).accessibilityLabel("Queue")
        }
        .hoverEffect().buttonStyle(.plain).foregroundStyle(.primary)
        .padding(.trailing, 16).frame(width: Self.width).frame(maxHeight: .infinity)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 19, weight: .medium)).frame(width: 48, height: 44)
            .contentShape(Rectangle())
    }

    private func style(_ panel: PlayerPanel) -> MiniPlayerButtonStyle {
        MiniPlayerButtonStyle(anchor: store.miniPlayer, panel: panel)
    }

    private func open(_ panel: PlayerPanel) {
        store.playerPanelRequest = panel
        store.player.expanded = true
    }
}

extension View {
    /// Floats the player over a tab's pages beside the sidebar, where iOS would stretch its own bar across.
    func floatingPlayer() -> some View { modifier(FloatingPlayerInset()) }
}

private struct FloatingPlayerInset: ViewModifier {
    @Environment(AppNavigation.self) private var navigation
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if navigation.hasSidebar { FloatingPlayer() }
        }
        // Only searching types into a page. Elsewhere a keyboard, such as the sign-in page's, would
        // leave the player floating mid-screen.
        .ignoresSafeArea(navigation.hasSidebar && navigation.tab != .search ? .keyboard : [], edges: .bottom)
    }
}
