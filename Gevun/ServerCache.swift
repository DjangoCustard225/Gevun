import Foundation
import GevunCore

/// Server lists saved on this device, per server, so pages open with their last-known content
/// straight away and still have something to show offline. Files are read and written off the main thread.
/// Writes and deletions take turns, so they land in order; reads run side by side, since writes are atomic.
actor ServerCache {
    static let shared = ServerCache()
    private let root: URL

    private init() {
        var root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ServerCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        self.root = root
    }

    @concurrent nonisolated func load<Value: Decodable & Sendable>(
        _ type: Value.Type, name: String, namespace: String
    ) async -> Value? {
        guard let data = try? Data(contentsOf: file(name, namespace: namespace)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func save<Value: Encodable & Sendable>(_ value: Value, name: String, namespace: String) {
        let url = file(name, namespace: namespace)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    /// Deletes one saved list.
    func remove(name: String, namespace: String) {
        try? FileManager.default.removeItem(at: file(name, namespace: namespace))
    }

    /// Deletes everything saved for a removed server.
    func remove(namespace: String) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(namespace, isDirectory: true))
    }

    private nonisolated func file(_ name: String, namespace: String) -> URL {
        root.appendingPathComponent(namespace, isDirectory: true).appendingPathComponent(name + ".json")
    }
}

/// The Library tab's lists as last loaded, so a fresh launch shows them while they refresh.
struct LibrarySnapshot: Codable, Sendable {
    /// Only so many items are kept; scrolling further loads the rest from the server as usual.
    static let limit = 300
    var albumOrder: String?
    var albums: [Album] = []
    var artists: [Artist] = []
    var songs: [Song] = []
    var recentAlbums: [Album] = []
    var playlists: [Playlist] = []
}
