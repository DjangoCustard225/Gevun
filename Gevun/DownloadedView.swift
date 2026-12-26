import SwiftUI
import GevunCore

/// Music saved on this device for the current server, songs or albums at a time.
struct DownloadedView: View {
    private enum Kind: String, CaseIterable, Identifiable {
        case songs = "Songs", albums = "Albums"
        var id: Self { self }
    }

    @Environment(AppStore.self) private var store
    @State private var kind = Kind.songs
    private var namespace: String { store.downloadNamespace ?? "" }

    var body: some View {
        let copies = store.downloads.copies(namespace: namespace)
        let albums = store.downloads.downloadedAlbums(namespace: namespace)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if kind == .songs ? copies.isEmpty : albums.isEmpty {
                    ContentUnavailableView(
                        "No downloaded \(kind.rawValue.lowercased())", systemImage: "arrow.down.circle",
                        description: Text("Download songs or albums from their menus to listen offline."))
                } else if kind == .songs {
                    DownloadedSongList(copies: copies)
                } else {
                    AlbumGrid(albums: albums, downloadedOnly: true)
                }
            }
            .scrollPageContent()
        }
        .steadyBottom()
        .safeAreaBar(edge: .top) {
            GlassPicker(title: "Downloaded", options: Kind.allCases, selection: $kind, label: \.rawValue)
                .padding(.horizontal, 16).padding(.vertical, 6)
        }
        .navigationTitle("Downloaded")
        .toolbar {
            if kind == .songs && !copies.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Section { PlayActions(songs: copies.map(\.song)) }
                        DownloadExportButton(copies: copies, title: "Export All")
                    } label: {
                        Image(systemName: "ellipsis")
                    }.accessibilityLabel("Downloaded songs actions")
                }
            }
        }
        .pageBackground()
        .sharePresentation()
    }
}
