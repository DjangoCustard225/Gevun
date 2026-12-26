import Foundation

/// A Navidrome playlist. List responses leave out `entry`; `getPlaylist` includes the songs in order.
public struct Playlist: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let comment: String?
    public let owner: String?
    public let isPublic: Bool?
    public let songCount: Int?
    public let duration: Int?
    public let coverArt: String?
    public let changed: String?
    /// Navidrome marks smart playlists (`.nsp` files) as read-only.
    public let readonly: Bool?
    public let entry: [Song]?

    enum CodingKeys: String, CodingKey {
        case id, name, comment, owner, songCount, duration, coverArt, changed, readonly, entry
        case isPublic = "public"
    }

    public var songs: [Song] { entry ?? [] }

    /// Only the owner can change a playlist, and never a smart playlist.
    public func isEditable(by username: String) -> Bool {
        readonly != true && owner?.caseInsensitiveCompare(username) == .orderedSame
    }

    public var changedDate: Date? {
        guard let changed else { return nil }
        return Self.precise.date(from: changed) ?? Self.whole.date(from: changed)
    }

    // Making one takes far longer than using it.
    private nonisolated(unsafe) static let whole = ISO8601DateFormatter()
    private nonisolated(unsafe) static let precise = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// Trims a typed name, falling back to a default for blank input.
    public static func cleanName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Playlist" : String(trimmed.prefix(200))
    }
}
