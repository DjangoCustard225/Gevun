import SwiftUI
import GevunCore

struct AlbumCard: View {
    @Environment(\.appTheme) private var theme
    let album: Album
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ArtworkView(id: album.coverArt)
            Text(album.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
            Text(album.artistName).font(.caption).foregroundStyle(theme.secondary).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .combine)
    }
}

struct AlbumGrid: View {
    @Environment(AppStore.self) private var store
    @Environment(\.appTheme) private var theme
    @Environment(\.openAlbum) private var openAlbum
    let albums: [Album]
    var downloadedOnly = false
    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 160, maximum: 280), spacing: 12, alignment: .top)],
            alignment: .leading, spacing: 16
        ) {
            ForEach(albums) { album in
                NavigationLink {
                    AlbumDetailView(album: album, downloadedOnly: downloadedOnly)
                } label: {
                    AlbumCard(album: album)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("album-card")
                .contextMenu {
                    // Tapping a custom preview only closes the menu, so this opens the album instead.
                    if let openAlbum {
                        Button("Go to Album", systemImage: "info.circle") {
                            openAlbum(AlbumRoute(album: album, downloadedOnly: downloadedOnly))
                        }
                    }
                    AlbumActions(album: album, downloadedOnly: downloadedOnly)
                } preview: {
                    // Previews are drawn outside this view, so hand them what the artwork needs.
                    AlbumPreview(album: album).environment(store).environment(\.appTheme, theme)
                }
            }
        }
    }
}

struct AlbumActions: View {
    @Environment(AppStore.self) private var store
    let album: Album
    var downloadedOnly = false
    var body: some View {
        Button("Play", systemImage: "play.fill") { play(shuffle: false) }
        Button("Shuffle", systemImage: "shuffle") { play(shuffle: true) }
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") { queue(next: true) }
        Button("Add to queue", systemImage: "text.badge.plus") { queue(next: false) }
        Button("Download", systemImage: "arrow.down.circle") { Task { await store.downloadAlbum(album) } }
        FavoriteButton(id: album.id, starred: album.starred, kind: .album)
        ServerShareButton(ids: [album.id])
    }

    private func play(shuffle: Bool) {
        Task { await store.playAlbum(album, shuffle: shuffle, downloadedOnly: downloadedOnly) }
    }

    private func queue(next: Bool) {
        Task { await store.queueAlbum(album, next: next, downloadedOnly: downloadedOnly) }
    }
}
