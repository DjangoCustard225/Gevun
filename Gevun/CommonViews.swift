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

/// The round glass Play and Shuffle buttons under an album or playlist heading.
struct PlayButton: View {
    /// "album" or "playlist", for VoiceOver.
    let kind: String
    let songs: [Song]
    @Environment(AppStore.self) private var store
    @Environment(\.artworkPageSplit) private var split
    var body: some View {
        HStack(spacing: split ? 12 : 20) {
            Button {
                store.player.start(songs)
            } label: {
                Image(systemName: "play.fill").font(.system(size: 24, weight: .semibold))
                    .offset(x: 2).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Play \(kind)").accessibilityHint("Play songs in \(kind) order")
            .accessibilityIdentifier("play-all")
            Button {
                store.player.start(songs, shuffle: true)
            } label: {
                Image(systemName: "shuffle").font(.system(size: 20, weight: .semibold)).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Shuffle \(kind)")
        }
        .buttonStyle(.glass).controlSize(.large).buttonBorderShape(.circle)
        .foregroundStyle(.white).disabled(songs.isEmpty)
        // Beside the cover, the buttons sit at the end of the heading's row.
        .frame(maxWidth: split ? nil : .infinity)
        .fixedSize(horizontal: split, vertical: false)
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
