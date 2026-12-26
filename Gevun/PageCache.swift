import Foundation
import GevunCore

/// What pages showed last, in memory, so opening one again has its content in the first frame while it's checked
/// against the server. The system empties it when memory runs short.
@MainActor
final class PageCache {
    private final class Entry {
        let value: Any
        init(_ value: Any) { self.value = value }
    }

    /// An artist's page, whose parts arrive one by one.
    struct ArtistPage {
        var detail: Artist?
        var topSongs: [Song]?
        var info: ArtistInfo?
        var biography: String?
    }

    /// The albums of a genre so far, and how far into the server's list they reach.
    struct GenrePage {
        var albums: [Album]
        var offset: Int
        var more: Bool
    }

    private let entries: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 150
        return cache
    }()

    private subscript<Value>(kind: String, id: String) -> Value? {
        get { entries.object(forKey: "\(kind):\(id)" as NSString)?.value as? Value }
        set {
            let key = "\(kind):\(id)" as NSString
            if let newValue {
                entries.setObject(Entry(newValue), forKey: key)
            } else {
                entries.removeObject(forKey: key)
            }
        }
    }

    subscript(album id: String) -> Album? {
        get { self["album", id] }
        set { self["album", id] = newValue }
    }
    subscript(artist id: String) -> ArtistPage? {
        get { self["artist", id] }
        set { self["artist", id] = newValue }
    }
    subscript(playlist id: String) -> Playlist? {
        get { self["playlist", id] }
        set { self["playlist", id] = newValue }
    }
    subscript(genre name: String) -> GenrePage? {
        get { self["genre", name] }
        set { self["genre", name] = newValue }
    }
    var genres: [Genre]? {
        get { self["list", "genres"] }
        set { self["list", "genres"] = newValue }
    }
    var favorites: FavoritesView.Lists? {
        get { self["list", "favorites"] }
        set { self["list", "favorites"] = newValue }
    }

    /// Forgets everything, such as when switching servers.
    func clear() { entries.removeAllObjects() }
}

extension Array where Element: Sendable {
    /// Sorted by name as people expect it. Comparing names this way takes a while in a long list, so it's done
    /// off the main thread.
    @concurrent func sortedByName(_ name: @Sendable (Element) -> String) async -> [Element] {
        sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
    }
}
