import SwiftUI

extension View {
    /// Keeps a list's rows at a comfortable reading width on wide screens, centred, while the list
    /// itself (and its scrolling and background) still fills the page.
    func readableContentMargins(_ width: CGFloat = 700) -> some View {
        modifier(ReadableContentMargins(width: width))
    }
}

private struct ReadableContentMargins: ViewModifier {
    let width: CGFloat
    @State private var margin: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .contentMargins(.horizontal, margin, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                margin = max(0, ($0 - width) / 2)
            }
    }
}

/// The playing song's cover, title and artist, shown beside the lyrics and the queue when a phone is
/// held sideways and there's no room for them above.
struct NowPlayingSummary: View {
    @Environment(PlaybackInterfaceState.self) private var interface

    var body: some View {
        VStack(spacing: 12) {
            if let song = interface.current {
                ArtworkView(id: song.coverArt, size: 600, cornerRadius: Theme.playerArtworkCornerRadius)
                    .frame(maxWidth: 200)
                    .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                VStack(spacing: 3) {
                    Text(song.title).font(.headline).foregroundStyle(.white).lineLimit(2)
                    Text(song.artistName).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
                .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(interface.current.map { "Now playing: \($0.title) by \($0.artistName)" } ?? "")
    }
}
