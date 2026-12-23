import SwiftUI
import GevunCore

struct ScrollPaginationTrigger: View {
    let enabled: Bool
    let load: () async -> Void
    @State private var visible = false
    @State private var request: Task<Void, Never>?
    @State private var revision = UUID()

    var body: some View {
        Color.clear.frame(height: 1)
            .accessibilityHidden(true)
            .onScrollVisibilityChange(threshold: 0.1) { visible = $0 }
            .onChange(of: enabled && visible, initial: true) { _, ready in
                guard ready, request == nil else { return }
                let token = UUID()
                revision = token
                request = Task {
                    await load()
                    if revision == token { request = nil }
                }
            }
            .onDisappear {
                revision = UUID()
                request?.cancel()
                request = nil
                visible = false
            }
    }
}

/// The controls under an album or playlist heading: a round shuffle button, a wide white Play button and a
/// round `trailing` button, all Liquid Glass.
struct PlaybackButtons<Trailing: View>: View {
    /// "album" or "playlist", for VoiceOver.
    let kind: String
    let songs: [Song]
    var alignment = HorizontalAlignment.center
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    /// The round button on the right, such as a `FavoriteCircle`.
    @ViewBuilder var trailing: Trailing

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 14) {
                Group {
                    Button {
                        store.player.start(songs, shuffle: true)
                    } label: {
                        GlassCircle(symbol: "shuffle")
                    }
                    .accessibilityLabel("Shuffle \(kind)")
                    Button {
                        store.player.start(songs)
                    } label: {
                        // White on dark pages, black on light ones.
                        let light = colorScheme == .light
                        Label("Play", systemImage: "play.fill")
                            .font(.headline).foregroundStyle(light ? .white : .black)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(width: 160, height: GlassCircle.side)
                            .contentShape(.capsule)
                            .glassEffect(.regular.tint(light ? .black : .white).interactive(), in: .capsule)
                    }
                    .accessibilityLabel("Play \(kind)").accessibilityHint("Play songs in \(kind) order")
                    .accessibilityIdentifier("play-all")
                }
                // Nothing to play yet; the trailing button stays available.
                .disabled(songs.isEmpty).opacity(songs.isEmpty ? 0.5 : 1)
                trailing
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }
}

/// A round Liquid Glass button face with a symbol, used beside the Play button.
struct GlassCircle: View {
    static let side: CGFloat = 52
    let symbol: String
    var body: some View {
        Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(.primary)
            .frame(width: Self.side, height: Self.side)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
    }
}

/// A tick for rows that can be selected, such as tabs and songs to add.
struct SelectionMark: View {
    @Environment(\.appTheme) private var theme
    let isSelected: Bool
    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title3).foregroundStyle(isSelected ? theme.accent : theme.secondary)
    }
}

struct SectionTitle: View {
    let title: String
    var body: some View {
        Text(title).font(.title3.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A load failure in the same centred style as the empty states, with a way to retry.
struct ErrorState: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label("Couldn’t load your music", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Try again", action: retry).buttonStyle(.glass)
        }
    }
}
