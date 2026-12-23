import Foundation

public enum RepeatMode: String, CaseIterable, Codable, Sendable { case off, all, one }

public struct PlaybackQueue: Codable, Sendable {
    public private(set) var songs: [Song] = []
    public private(set) var index: Int = 0
    public var repeatMode: RepeatMode = .off
    public private(set) var shuffled = false
    /// The order to go back to when shuffle is turned off.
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
    public var following: Song? {
        var lookahead = self
        return lookahead.advance(automatic: true) ? lookahead.current : nil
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
    /// Steps back one song, wrapping to the last with repeat-all. Returns whether the song changed.
    @discardableResult
    public mutating func previous() -> Bool {
        if index > 0 {
            index -= 1
            return true
        }
        guard repeatMode == .all, songs.count > 1 else { return false }
        index = songs.count - 1
        return true
    }
    public mutating func select(_ index: Int) { if songs.indices.contains(index) { self.index = index } }
    /// The songs after the current one.
    public var upcoming: ArraySlice<Song> { songs.isEmpty ? [] : songs[(index + 1)...] }
    public mutating func append(_ song: Song, next: Bool) { append([song], next: next) }
    /// Adds songs after the current one (`next`) or at the end, in the given order.
    public mutating func append(_ added: [Song], next: Bool) {
        guard !added.isEmpty else { return }
        let playing = current
        songs.insert(contentsOf: added, at: next && !songs.isEmpty ? index + 1 : songs.count)
        // Keep the unshuffled order in step so "Play next" survives toggling shuffle.
        if !shuffled {
            original = songs
        } else if next, let playing, let position = original.firstIndex(where: { $0.id == playing.id }) {
            original.insert(contentsOf: added, at: position + 1)
        } else {
            original.append(contentsOf: added)
        }
    }
    /// Removes songs after the current one; `offsets` are positions in `songs`. Earlier songs and the
    /// current one stay, and the unshuffled order loses the same songs.
    public mutating func removeUpcoming(at offsets: IndexSet) {
        let valid = offsets.filter { $0 > index && songs.indices.contains($0) }
        guard !valid.isEmpty else { return }
        var removed: [String: Int] = [:]
        for offset in valid { removed[songs[offset].id, default: 0] += 1 }
        for offset in valid.sorted(by: >) { songs.remove(at: offset) }
        guard shuffled else {
            original = songs
            return
        }
        // Drop the same number of each song from the unshuffled order, never the one playing.
        let playing = current?.id
        var keptPlaying = false
        original = original.filter { song in
            if song.id == playing, !keptPlaying {
                keptPlaying = true
                return true
            }
            guard let count = removed[song.id], count > 0 else { return true }
            removed[song.id] = count - 1
            return false
        }
    }
    /// Moves a song that's still to come to another place after the current one. Both are positions in
    /// `songs`, the second being where the song ends up. While shuffled, the unshuffled order stays.
    public mutating func moveUpcoming(from source: Int, to destination: Int) {
        guard source > index, destination > index, source != destination, songs.indices.contains(source),
            songs.indices.contains(destination)
        else { return }
        songs.insert(songs.remove(at: source), at: destination)
        if !shuffled { original = songs }
    }
    /// Removes everything after the playing song.
    public mutating func clearUpcoming() {
        guard songs.indices.contains(index) else { return }
        removeUpcoming(at: IndexSet((index + 1)..<songs.count))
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

    private enum CodingKeys: String, CodingKey { case songs, index, repeatMode, original }

    /// Only shuffled queues are saved with their original order.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        songs = try values.decode([Song].self, forKey: .songs)
        index = try values.decode(Int.self, forKey: .index)
        repeatMode = try values.decode(RepeatMode.self, forKey: .repeatMode)
        let order = try values.decodeIfPresent([Song].self, forKey: .original)
        shuffled = order != nil
        original = order ?? songs
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(songs, forKey: .songs)
        try values.encode(index, forKey: .index)
        try values.encode(repeatMode, forKey: .repeatMode)
        // Only a shuffled queue has another order, and a long queue is saved every few seconds.
        if shuffled { try values.encode(original, forKey: .original) }
    }
}
