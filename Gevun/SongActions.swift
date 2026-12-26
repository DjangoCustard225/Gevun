import SwiftUI
import GevunCore

/// "Play" and "Shuffle" for a list of songs, such as favourites or downloads.
struct PlayActions: View {
    @Environment(AppStore.self) private var store
    let songs: [Song]
    var body: some View {
        Button("Play", systemImage: "play.fill") { store.player.start(songs) }
        Button("Shuffle", systemImage: "shuffle") { store.player.start(songs, shuffle: true) }
    }
}

/// "Play next" and "Add to queue" for one song or a whole album or playlist.
struct QueueActions: View {
    @Environment(AppStore.self) private var store
    let songs: [Song]
    var body: some View {
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") {
            store.player.add(songs, next: true)
        }
        Button("Add to queue", systemImage: "text.badge.plus") { store.player.add(songs, next: false) }
    }
}

/// The menu shared by every song row. `remove` adds a destructive "Remove from Playlist" (or `removeTitle`).
struct SongActions: View {
    let song: Song
    var remove: (() -> Void)? = nil
    var removeTitle = "Remove from Playlist"
    var body: some View {
        QueueActions(songs: [song])
        AddToPlaylistMenu(songs: [song])
        FavoriteButton(id: song.id, starred: song.starred, kind: .song)
        if let remove {
            Button(removeTitle, systemImage: "minus.circle", role: .destructive, action: remove)
        }
        SongDownloadActions(song: song)
    }
}

/// The "…" button beside a song, opening a menu with `actions`.
struct SongMenu<Actions: View>: View {
    @Environment(\.appTheme) private var theme
    let song: Song
    @ViewBuilder var actions: Actions
    var body: some View {
        Menu {
            actions
        } label: {
            Image(systemName: "ellipsis").font(.body).foregroundStyle(theme.secondary)
                .frame(width: 36, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("Actions for \(song.title)")
    }
}

/// "Go to Album" and "Go to Artist" for the playing song.
struct SongPageActions: View {
    @Environment(AppStore.self) private var store
    let song: Song
    let open: (LibraryPage) -> Void
    var body: some View {
        Section {
            if let album = store.albumPage(for: song) {
                Button("Go to Album", systemImage: "square.stack") { open(.album(album)) }
            }
            Button("Go to Artist", systemImage: "music.microphone") {
                Task {
                    do { open(.artist(try await store.artistPage(for: song))) } catch {
                        store.notice = friendlyError(error)
                    }
                }
            }
        }
    }
}

/// Adds or removes a song, album or artist from the server's favourites.
struct FavoriteButton: View {
    @Environment(AppStore.self) private var store
    let id: String
    let starred: String?
    let kind: FavoriteKind
    var body: some View {
        let favorite = store.isFavorite(id, starred: starred)
        Button(
            favorite ? "Remove from Favorites" : "Add to Favorites", systemImage: favorite ? "star.slash" : "star"
        ) {
            Task { await store.setFavorite(!favorite, id: id, kind: kind) }
        }
    }
}

/// The round favourite button beside an album's Play button.
struct FavoriteCircle: View {
    let id: String
    let starred: String?
    let kind: FavoriteKind
    var body: some View {
        FavoriteToggle(id: id, starred: starred, kind: kind) { GlassCircle(symbol: $0) }
    }
}

/// A star that's filled while something is a favourite. `label` draws the symbol it's given.
struct FavoriteToggle<Label: View>: View {
    @Environment(AppStore.self) private var store
    let id: String
    let starred: String?
    let kind: FavoriteKind
    @ViewBuilder let label: (String) -> Label
    var body: some View {
        let favorite = store.isFavorite(id, starred: starred)
        Button {
            Task { await store.setFavorite(!favorite, id: id, kind: kind) }
        } label: {
            label(favorite ? "star.fill" : "star")
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: favorite)
        .accessibilityLabel(favorite ? "Remove from Favorites" : "Add to Favorites")
    }
}

/// "Add to Playlist" submenu: the user's own playlists, most recently changed first, plus a new one.
///
/// A page's toolbar builds its whole menu as the page opens, so the list waits for the songs and its
/// rows share one symbol: looking the symbol up for every playlist held up the page.
struct AddToPlaylistMenu: View {
    private static let symbol = UIImage(systemName: "music.note.list") ?? UIImage()
    @Environment(AppStore.self) private var store
    let songs: [Song]
    var body: some View {
        Menu {
            Button("New Playlist…", systemImage: "plus") { store.newPlaylistRequest = songs }
            let playlists = store.editablePlaylists
            if !playlists.isEmpty, !songs.isEmpty {
                Section {
                    ForEach(playlists) { playlist in
                        Button {
                            Task { await store.addToPlaylist(songs, playlist) }
                        } label: {
                            Label {
                                Text(playlist.name)
                            } icon: {
                                Image(uiImage: Self.symbol)
                            }
                        }
                    }
                }
            }
        } label: {
            Label("Add to Playlist", systemImage: "music.note.list")
        }
        .disabled(songs.isEmpty)
    }
}
