import Foundation

public enum RepeatMode: String, CaseIterable, Codable, Sendable { case off, all, one }

public struct PlaybackQueue: Codable, Sendable {
    public private(set) var songs: [Song] = []
    public private(set) var index: Int = 0
    public var repeatMode: RepeatMode = .off
    public private(set) var shuffled = false
    private var original: [Song] = []
    public var current: Song? { songs.indices.contains(index) ? songs[index] : nil }
    public init() {}
    public mutating func replace(_ songs: [Song], startingAt index: Int = 0, shuffle: Bool = false) {
        original = songs
        self.songs = songs
        self.index = max(0, min(index, songs.count - 1))
        shuffled = shuffle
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
        let playing = current
        songs.insert(song, at: next && !songs.isEmpty ? index + 1 : songs.count)
        // Keep the unshuffled order in step so "Play next" survives toggling shuffle.
        if !shuffled {
            original = songs
        } else if next, let playing, let position = original.firstIndex(where: { $0.id == playing.id }) {
            original.insert(song, at: position + 1)
        } else {
            original.append(song)
        }
    }
    /// Removes a song that isn't playing. The playing song stays where it is.
    public mutating func remove(at position: Int) {
        guard songs.indices.contains(position), position != index else { return }
        let song = songs.remove(at: position)
        if position < index { index -= 1 }
        if !shuffled {
            original = songs
        } else if let match = original.firstIndex(where: { $0.id == song.id }) {
            original.remove(at: match)
        }
    }

    /// Removes everything after the playing song.
    public mutating func clearUpcoming() {
        guard index + 1 < songs.count else { return }
        songs.removeSubrange((index + 1)...)
        original = shuffled ? original.filter { song in songs.contains { $0.id == song.id } } : songs
    }

    public mutating func toggleShuffle() {
        guard let current else { return }
        if shuffled {
            songs = original
            index = songs.firstIndex(where: { $0.id == current.id }) ?? 0
        } else {
            songs = [current] + songs.enumerated().filter { $0.offset != index }.map(\.element).shuffled()
            index = 0
        }
        shuffled.toggle()
    }
}
