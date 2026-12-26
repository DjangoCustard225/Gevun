import SwiftUI
import Observation
import GevunCore

@MainActor
@Observable
final class AppStore {
    /// Where the mini player is, for the player to grow out of.
    @ObservationIgnored let miniPlayer = MiniPlayerAnchor()
    private(set) var instances: [Instance] = []
    private(set) var activeID: UUID?
    private(set) var downloadNamespace: String?
    private(set) var api: NavidromeAPI?
    private(set) var sessionID = UUID()
    private(set) var albums: [Album] = []
    private(set) var artists: [Artist] = []
    private(set) var songs: [Song] = []
    /// Favourite changes made in this session, by ID, so every row reflects them before a reload.
    private(set) var favoriteOverrides: [String: Bool] = [:]
    /// The newest albums, for the shelf at the top of the library.
    private(set) var recentAlbums: [Album] = []
    private(set) var libraryLoading: Set<LibraryCategory> = []
    private(set) var libraryErrors: [LibraryCategory: String] = [:]
    private(set) var libraryLoaded: Set<LibraryCategory> = []
    private(set) var moreAlbums = true
    private(set) var moreSongs = true
    private(set) var playlists: [Playlist] = []
    private(set) var playlistsLoading = false
    private(set) var playlistsError: String?
    private(set) var playlistsLoaded = false
    /// Changes after any playlist edit so open playlist pages reload their songs.
    private(set) var playlistRevision = UUID()
    /// Songs waiting for the "New Playlist" name prompt.
    var newPlaylistRequest: [Song]?
    var albumOrder: AlbumOrder = .alphabeticalByName
    var notice: String?
    var showConnection = false
    var serverVersion = ""
    var downloadSelection: DownloadSelection?
    /// An album or artist page to slide in on the tab on screen, such as one chosen in the player.
    var pageRequest: LibraryPage?
    /// Lyrics or the queue, to show as the player opens.
    var playerPanelRequest: PlayerPanel?
    let player: PlayerStore
    let artwork: ArtworkCache
    @ObservationIgnored let pages = PageCache()
    let motionArtwork: MotionArtworkStore
    let artistPictures: ArtistPictureStore
    let downloads: DownloadStore
    let appearance = ArtworkAppearance()
    @ObservationIgnored private var libraryRevisions: [LibraryCategory: UUID] = [:]
    @ObservationIgnored private var albumOffset = 0
    @ObservationIgnored private var songOffset = 0
    @ObservationIgnored private var loadedAlbumOrder: AlbumOrder?
    @ObservationIgnored private var playlistsToken = UUID()
    /// The session `recentAlbums` was last loaded in.
    @ObservationIgnored private var recentAlbumsSession: UUID?
    /// False until this session's saved lists have been read, so nothing overwrites them with empty ones.
    @ObservationIgnored private var snapshotReady = false

    init() {
        let downloads = DownloadStore()
        let artwork = ArtworkCache()
        self.downloads = downloads
        artwork.downloads = downloads
        self.artwork = artwork
        let appleMusic = AppleMusicClient()
        let motionArtwork = MotionArtworkStore(client: appleMusic)
        self.motionArtwork = motionArtwork
        artistPictures = ArtistPictureStore(client: appleMusic)
        self.player = PlayerStore(artwork: artwork, motionArtwork: motionArtwork, downloads: downloads)
        PreferenceKey.migrate()
        do {
            instances = try Credentials.read()
            let selected = UserDefaults.standard.string(forKey: PreferenceKey.activeInstance).flatMap(
                UUID.init(uuidString:))
            let instance = instances.first { $0.id == selected } ?? instances.first
            activeID = instance?.id
            if let instance {
                downloadNamespace = DownloadKey.namespace(for: instance)
                api = NavidromeAPI(instance: instance)
                player.configure(api: api)
                restoreSnapshot()
            }
        } catch { notice = error.localizedDescription }
        downloads.configure(instances: instances)
        DownloadAppDelegate.attach(downloads)
        // Copies left by exports from an earlier launch are no longer being shared.
        Task.detached(priority: .background) { DownloadAudioExport.removeSessions(olderThan: 60) }
    }

    func connect(_ instance: Instance) async throws {
        let candidate = NavidromeAPI(instance: instance)
        let version = try await candidate.ping()
        try Task.checkCancellation()
        var saved = instances
        let previous = saved.first { $0.id == instance.id }
        if let index = saved.firstIndex(where: { $0.id == instance.id }) {
            saved[index] = instance
        } else {
            saved.append(instance)
        }
        try Credentials.save(saved)
        instances = saved
        downloads.configure(instances: saved)
        // Editing another server leaves the current one playing, and renaming the current one
        // doesn't restart it. New servers, and new details for the current one, switch over.
        if let previous {
            guard activeID == instance.id else { return }
            if previous.url != instance.url || previous.username != instance.username
                || previous.password != instance.password
            {
                activate(instance.id)
            }
        } else {
            activate(instance.id)
        }
        serverVersion = version
    }

    func activate(_ id: UUID) {
        guard let instance = instances.first(where: { $0.id == id }) else { return }
        player.listening.checkpoint(urgent: true)
        player.stop()
        activeID = id
        downloadNamespace = DownloadKey.namespace(for: instance)
        api = NavidromeAPI(instance: instance)
        UserDefaults.standard.set(id.uuidString, forKey: PreferenceKey.activeInstance)
        player.configure(api: api)
        clearLibrary()
        restoreSnapshot()
    }

    func remove(_ id: UUID) throws {
        let saved = instances.filter { $0.id != id }
        try Credentials.save(saved)
        let removed = instances.first(where: { $0.id == id })
        instances = saved
        downloads.configure(instances: saved)
        if activeID == id {
            if let first = saved.first {
                activate(first.id)
            } else {
                player.stop()
                player.configure(api: nil)
                api = nil
                activeID = nil
                downloadNamespace = nil
                UserDefaults.standard.removeObject(forKey: PreferenceKey.activeInstance)
                clearLibrary()
            }
        }
        if let removed {
            let namespace = DownloadKey.namespace(for: removed)
            Task { await ServerCache.shared.remove(namespace: namespace) }
            UserDefaults.standard.removeObject(forKey: PreferenceKey.offlinePlaylists(namespace))
            player.listening.remove(instance: removed)
            player.scrobbles.remove(namespace: namespace)
        }
    }

    private func clearLibrary() {
        sessionID = UUID()
        libraryRevisions = [:]
        albums = []
        artists = []
        songs = []
        recentAlbums = []
        favoriteOverrides = [:]
        libraryErrors = [:]
        libraryLoading = []
        libraryLoaded = []
        albumOffset = 0
        songOffset = 0
        moreAlbums = true
        moreSongs = true
        loadedAlbumOrder = nil
        playlists = []
        playlistsLoading = false
        playlistsError = nil
        playlistsLoaded = false
        playlistsToken = UUID()
        playlistRevision = UUID()
        snapshotReady = false
        offlinePlaylistIDs = []
        newPlaylistRequest = nil
        serverVersion = ""
        artwork.clear()
        pages.clear()
    }

    /// Shows this server's lists from the last session while fresh copies load. Lists that have
    /// already arrived from the server are left alone.
    private func restoreSnapshot() {
        guard let namespace = downloadNamespace else { return }
        offlinePlaylistIDs = Set(
            UserDefaults.standard.stringArray(forKey: PreferenceKey.offlinePlaylists(namespace)) ?? [])
        let session = sessionID
        Task {
            let snapshot = await ServerCache.shared.load(LibrarySnapshot.self, name: "library", namespace: namespace)
            guard sessionID == session else { return }
            snapshotReady = true
            guard let snapshot else { return }
            if albums.isEmpty, snapshot.albumOrder == albumOrder.rawValue {
                albums = snapshot.albums
                albumOffset = albums.count
            }
            if artists.isEmpty { artists = snapshot.artists }
            if songs.isEmpty {
                songs = snapshot.songs
                songOffset = songs.count
            }
            if recentAlbums.isEmpty { recentAlbums = snapshot.recentAlbums }
            if playlists.isEmpty { playlists = snapshot.playlists }
        }
    }

    /// Saves the lists as they are now, for the next launch.
    private func saveSnapshot() {
        guard snapshotReady, let namespace = downloadNamespace else { return }
        let snapshot = LibrarySnapshot(
            albumOrder: loadedAlbumOrder?.rawValue, albums: Array(albums.prefix(LibrarySnapshot.limit)),
            artists: artists, songs: Array(songs.prefix(LibrarySnapshot.limit)), recentAlbums: recentAlbums,
            playlists: playlists)
        Task { await ServerCache.shared.save(snapshot, name: "library", namespace: namespace) }
    }

    func ensureLibrary(_ category: LibraryCategory) async {
        if libraryLoaded.contains(category), category != .albums || loadedAlbumOrder == albumOrder { return }
        await loadLibrary(category)
    }

    func loadLibrary(_ category: LibraryCategory, more: Bool = false) async {
        guard let api else { return }
        if more && libraryLoading.contains(category) { return }
        if more && category == .albums && loadedAlbumOrder != albumOrder {
            await loadLibrary(.albums)
            return
        }
        let revision = UUID()
        libraryRevisions[category] = revision
        libraryLoading.insert(category)
        libraryErrors[category] = nil
        let order = albumOrder
        defer {
            if libraryRevisions[category] == revision { libraryLoading.remove(category) }
        }
        do {
            switch category {
            case .albums:
                let offset = more ? albumOffset : 0
                let page = try await api.albums(type: order.rawValue, offset: offset)
                guard libraryRevisions[category] == revision, self.api === api, !Task.isCancelled else { return }
                let merged = ((more ? albums : []) + page).uniqued()
                // A full page that adds nothing new means the server has no more to give.
                moreAlbums = page.count == NavidromeAPI.albumPageSize && (!more || merged.count > albums.count)
                albums = merged
                albumOffset = offset + page.count
                loadedAlbumOrder = order
            case .artists:
                let values = try await api.artists()
                guard libraryRevisions[category] == revision, self.api === api, !Task.isCancelled else { return }
                let sorted = await values.sortedByName { $0.name }
                guard libraryRevisions[category] == revision, self.api === api, !Task.isCancelled else { return }
                artists = sorted
            case .songs:
                let offset = more ? songOffset : 0
                let page = try await api.songs(offset: offset)
                guard libraryRevisions[category] == revision, self.api === api, !Task.isCancelled else { return }
                let merged = ((more ? songs : []) + page).uniqued()
                moreSongs = page.count == NavidromeAPI.songPageSize && (!more || merged.count > songs.count)
                songs = merged
                songOffset = offset + page.count
            }
            libraryLoaded.insert(category)
            saveSnapshot()
        } catch {
            if libraryRevisions[category] == revision, self.api === api, !Task.isCancelled {
                libraryErrors[category] = friendlyError(error)
            }
        }
    }

    /// Refreshes the "Recently added" shelf. It stays as it was when the server can't be reached.
    /// Fetches once per server session (and again after reconnecting) unless `force` is set.
    func loadRecentAlbums(force: Bool = false) async {
        guard let api, downloads.connected else { return }
        let session = sessionID
        if !force && recentAlbumsSession == session { return }
        guard let page = try? await api.albums(type: AlbumOrder.newest.rawValue, size: 40),
            self.api === api, !Task.isCancelled
        else { return }
        recentAlbums = page
        recentAlbumsSession = session
        saveSnapshot()
    }

    func playAlbum(_ album: Album, shuffle: Bool = false, downloadedOnly: Bool = false) async {
        if let tracks = await tracks(of: album, downloadedOnly: downloadedOnly) {
            player.start(tracks, shuffle: shuffle)
        }
    }

    /// Plays every song on `albums` in order, or shuffled.
    func playAlbums(_ albums: [Album], shuffle: Bool = false) async {
        guard let api else { return }
        let session = sessionID, namespace = DownloadKey.namespace(for: api.instance)
        var tracks: [String: [Song]] = [:]
        if downloads.connected {
            await withTaskGroup(of: (String, [Song]?).self) { group in
                for album in albums { group.addTask { (album.id, try? await api.album(album.id).songs) } }
                for await (id, songs) in group { tracks[id] = songs }
            }
        }
        guard sessionID == session, !Task.isCancelled else { return }
        let songs = albums.flatMap { tracks[$0.id] ?? downloads.savedSongs(albumID: $0.id, namespace: namespace) }
        if songs.isEmpty {
            notice = "These songs couldn’t load. Check your connection and try again."
        } else {
            player.start(songs, shuffle: shuffle)
        }
    }

    /// Adds an album's songs right after the current song, or at the end of the queue.
    func queueAlbum(_ album: Album, next: Bool, downloadedOnly: Bool = false) async {
        if let tracks = await tracks(of: album, downloadedOnly: downloadedOnly) { player.add(tracks, next: next) }
    }

    /// An album's songs from the server, or its downloaded songs when offline or asked for.
    /// Shows a notice and returns nil when there's nothing to play.
    private func tracks(of album: Album, downloadedOnly: Bool) async -> [Song]? {
        guard let api else { return nil }
        let session = sessionID
        let saved = downloads.savedSongs(albumID: album.id, namespace: DownloadKey.namespace(for: api.instance))
        var tracks = saved
        var failure: String?
        if downloads.connected && !downloadedOnly {
            // Downloaded songs stand in when the server can't be reached.
            do { tracks = try await api.album(album.id).songs } catch { failure = friendlyError(error) }
            guard sessionID == session, !Task.isCancelled else { return nil }
        }
        if failure != nil, saved.isEmpty {
            notice = failure
        } else if tracks.isEmpty {
            notice =
                downloads.connected
                ? "This album has no available tracks." : "None of this album is downloaded. Connect to play it."
        } else {
            return tracks
        }
        return nil
    }

    func downloadAlbum(_ album: Album) async {
        guard let api else { return }
        do {
            let detail = try await api.album(album.id)
            guard self.api === api, !Task.isCancelled else { return }
            downloadSelection = DownloadSelection(songs: detail.songs, album: detail, instance: api.instance)
        } catch { if self.api === api { notice = friendlyError(error) } }
    }

    // MARK: Favourites

    func isFavorite(_ id: String, starred: String?) -> Bool { favoriteOverrides[id] ?? (starred != nil) }

    /// Updates the row straight away, then reverts it if the server refuses.
    func setFavorite(_ favorite: Bool, id: String, kind: FavoriteKind) async {
        guard let api else { return }
        guard downloads.connected else {
            notice = "Connect to your server to change favourites."
            return
        }
        let previous = favoriteOverrides[id]
        favoriteOverrides[id] = favorite
        do {
            try await api.setFavorite(favorite, id: id, kind: kind)
        } catch {
            guard self.api === api else { return }
            favoriteOverrides[id] = previous
            notice = friendlyError(error)
        }
    }

    // MARK: Playlists

    /// Playlists the signed-in user can add songs to, most recently changed first.
    var editablePlaylists: [Playlist] { playlists.filter(canEdit) }

    func canEdit(_ playlist: Playlist) -> Bool {
        api.map { playlist.isEditable(by: $0.instance.username) } ?? false
    }

    func ensurePlaylists() async {
        if !playlistsLoaded { await loadPlaylists() }
    }

    func loadPlaylists() async {
        guard let api else { return }
        let token = UUID()
        playlistsToken = token
        playlistsLoading = true
        playlistsError = nil
        defer { if playlistsToken == token { playlistsLoading = false } }
        do {
            let values = try await api.playlists()
            guard playlistsToken == token, self.api === api, !Task.isCancelled else { return }
            // Reading a date takes longer than comparing two, so each is read once.
            playlists = values.map { ($0, $0.changedDate ?? .distantPast) }.sorted { $0.1 > $1.1 }.map(\.0)
            playlistsLoaded = true
            saveSnapshot()
        } catch {
            guard playlistsToken == token, self.api === api, !Task.isCancelled else { return }
            playlistsError = friendlyError(error)
        }
    }

    func createPlaylist(name: String, songs: [Song]) async {
        await changePlaylists { try await $0.createPlaylist(name: name, songIDs: songs.map(\.id)) }
    }

    func addToPlaylist(_ songs: [Song], _ playlist: Playlist) async {
        guard !songs.isEmpty else { return }
        await changePlaylists { try await $0.updatePlaylist(playlist.id, adding: songs.map(\.id)) }
    }

    func renamePlaylist(_ playlist: Playlist, to name: String) async {
        await changePlaylists { try await $0.updatePlaylist(playlist.id, name: name) }
    }

    /// Removes entries by position, so a song added twice loses only the chosen copy.
    func removeFromPlaylist(_ playlist: Playlist, at positions: [Int]) async {
        guard !positions.isEmpty else { return }
        await changePlaylists { try await $0.updatePlaylist(playlist.id, removingIndexes: positions) }
    }

    /// Saves a reordered or trimmed song list in one request.
    func replacePlaylistSongs(_ playlist: Playlist, songs: [Song]) async {
        await changePlaylists { try await $0.replacePlaylistSongs(playlist.id, songIDs: songs.map(\.id)) }
    }

    @discardableResult
    func deletePlaylist(_ playlist: Playlist) async -> Bool {
        let deleted = await changePlaylists { try await $0.deletePlaylist(playlist.id) }
        if deleted, keepsDownloaded(playlist) { setKeepsDownloaded(false, playlist, songs: []) }
        return deleted
    }

    /// Plays a playlist from the server, or from its saved copy when kept downloaded and offline.
    func playPlaylist(_ playlist: Playlist, shuffle: Bool = false) async {
        guard let api else { return }
        let session = sessionID
        var tracks: [Song]
        if downloads.connected {
            do {
                tracks = try await api.playlist(playlist.id).songs
            } catch {
                guard let saved = await savedPlaylistSongs(playlist.id) else {
                    if sessionID == session, !Task.isCancelled { notice = friendlyError(error) }
                    return
                }
                tracks = saved
            }
        } else if let saved = await savedPlaylistSongs(playlist.id) {
            tracks = saved
        } else {
            notice = "Connect to your server to play this playlist, or keep it downloaded to play it offline."
            return
        }
        guard sessionID == session, !Task.isCancelled else { return }
        guard !tracks.isEmpty else {
            notice = "This playlist has no songs."
            return
        }
        player.start(tracks, shuffle: shuffle)
    }

    // MARK: Playlists kept downloaded

    /// Playlists this account keeps on the device. New songs added to them download automatically.
    private(set) var offlinePlaylistIDs: Set<String> = []

    func keepsDownloaded(_ playlist: Playlist) -> Bool { offlinePlaylistIDs.contains(playlist.id) }

    func setKeepsDownloaded(_ keep: Bool, _ playlist: Playlist, songs: [Song]) {
        guard let namespace = downloadNamespace else { return }
        guard keep else { return forgetOfflinePlaylist(playlist.id, namespace: namespace) }
        offlinePlaylistIDs.insert(playlist.id)
        saveOfflinePlaylistIDs(namespace)
        syncOfflinePlaylist(playlist.id, songs: songs)
    }

    /// Stops keeping a playlist. Downloaded songs stay; only the saved song list goes.
    private func forgetOfflinePlaylist(_ id: String, namespace: String) {
        offlinePlaylistIDs.remove(id)
        saveOfflinePlaylistIDs(namespace)
        Task { await ServerCache.shared.remove(name: "playlist-" + id, namespace: namespace) }
    }

    private func saveOfflinePlaylistIDs(_ namespace: String) {
        UserDefaults.standard.set(Array(offlinePlaylistIDs), forKey: PreferenceKey.offlinePlaylists(namespace))
    }

    /// Saves a kept playlist's song list for offline use and downloads any songs not yet on the device.
    func syncOfflinePlaylist(_ id: String, songs: [Song]) {
        guard offlinePlaylistIDs.contains(id), let api else { return }
        let namespace = DownloadKey.namespace(for: api.instance)
        Task { await ServerCache.shared.save(songs, name: "playlist-" + id, namespace: namespace) }
        let missing = songs.uniqued().filter {
            !downloads.savedKeys.contains(DownloadKey(namespace: namespace, songID: $0.id))
        }
        if !missing.isEmpty {
            downloads.enqueue(missing, instance: api.instance, quality: downloads.quality(namespace: namespace))
        }
    }

    /// Checks every kept playlist for new songs. Runs when the app connects to the server.
    func syncOfflinePlaylists() async {
        // Songs already saved are only known once the downloads index has been read.
        await downloads.ready()
        guard let api, downloads.connected else { return }
        for id in offlinePlaylistIDs {
            do {
                let playlist = try await api.playlist(id)
                guard self.api === api, !Task.isCancelled else { return }
                syncOfflinePlaylist(id, songs: playlist.songs)
            } catch GevunError.notFound {
                // Deleted on another device: stop keeping it.
                guard self.api === api, let namespace = downloadNamespace else { return }
                forgetOfflinePlaylist(id, namespace: namespace)
            } catch {
                continue
            }
        }
    }

    /// A kept playlist's songs as last saved, for opening it offline.
    func savedPlaylistSongs(_ id: String) async -> [Song]? {
        guard offlinePlaylistIDs.contains(id), let namespace = downloadNamespace else { return nil }
        return await ServerCache.shared.load([Song].self, name: "playlist-" + id, namespace: namespace)
    }

    /// Runs a playlist change on the server, then refreshes the list and any open playlist page.
    @discardableResult
    private func changePlaylists(_ change: (NavidromeAPI) async throws -> Void) async -> Bool {
        guard let api else { return false }
        guard downloads.connected else {
            notice = "Connect to your server to change playlists."
            return false
        }
        do {
            try await change(api)
            guard self.api === api else { return false }
            playlistRevision = UUID()
            await loadPlaylists()
            return true
        } catch {
            if self.api === api { notice = friendlyError(error) }
            return false
        }
    }
}
