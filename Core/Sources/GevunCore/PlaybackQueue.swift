import Foundation

public enum RepeatMode: String, CaseIterable, Codable, Sendable { case off, all, one }

public struct PlaybackQueue: Codable, Sendable {
    public private(set) var songs: [Song] = []
    public private(set) var index: Int = 0
    public var repeatMode: RepeatMode = .off
    public var current: Song? { songs.indices.contains(index) ? songs[index] : nil }
    public init() {}
    public mutating func replace(_ songs: [Song], startingAt index: Int = 0, shuffle: Bool = false) {
        self.songs = songs
        self.index = max(0, min(index, songs.count - 1))
        if shuffle, let current {
            self.songs = [current] + songs.enumerated().filter { $0.offset != self.index }.map(\.element).shuffled()
            self.index = 0
        }
    }
    /// The song an automatic advance would play next, if any.
    public var upcoming: Song? {
        guard !songs.isEmpty else { return nil }
        if repeatMode == .one { return current }
        if index + 1 < songs.count { return songs[index + 1] }
        return repeatMode == .all ? songs.first : nil
    }

    public mutating func advance(automatic: Bool = false) -> Bool {
        guard !songs.isEmpty else { return false }
        if automatic && repeatMode == .one { return true }
        if index + 1 < songs.count {
            index += 1
            return true
        }
        if repeatMode == .all {
            index = 0
            return true
        }
        return false
    }
    public mutating func previous() { index = max(0, index - 1) }
    public mutating func select(_ index: Int) { if songs.indices.contains(index) { self.index = index } }
    public mutating func append(_ song: Song, next: Bool) {
        songs.insert(song, at: next && !songs.isEmpty ? index + 1 : songs.count)
    }
    /// Removes a song that isn't playing. The playing song stays where it is.
    public mutating func remove(at position: Int) {
        guard songs.indices.contains(position), position != index else { return }
        songs.remove(at: position)
        if position < index { index -= 1 }
    }

    /// Removes everything after the playing song.
    public mutating func clearUpcoming() {
        guard index + 1 < songs.count else { return }
        songs.removeSubrange((index + 1)...)
    }
}
