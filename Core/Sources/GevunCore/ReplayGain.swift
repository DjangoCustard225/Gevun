import Foundation

public enum ReplayGainMode: String, CaseIterable, Identifiable, Sendable {
    case off, song, album
    public var id: Self { self }
    public var title: String {
        switch self {
        case .off: "Off"
        case .song: "Song"
        case .album: "Album"
        }
    }
}

/// How much louder or quieter a song should play to match others, from its ReplayGain tags.
public struct ReplayGain: Equatable, Sendable {
    /// Decibels to add.
    public var song: Double?
    public var album: Double?
    /// The loudest sample, where 1 is full scale.
    public var songPeak: Double?
    public var albumPeak: Double?

    public init(song: Double? = nil, album: Double? = nil, songPeak: Double? = nil, albumPeak: Double? = nil) {
        self.song = song
        self.album = album
        self.songPeak = songPeak
        self.albumPeak = albumPeak
    }

    /// What the server read from the song's tags. Values no tagger would write are ignored, so a
    /// bad tag can't blast a song.
    public init(_ metadata: MetadataReplayGain) {
        self.init(
            song: Self.decibels(metadata.trackGain), album: Self.decibels(metadata.albumGain),
            songPeak: Self.peak(metadata.trackPeak), albumPeak: Self.peak(metadata.albumPeak))
    }

    /// What to multiply samples by. Falls back to the other gain when a song has only one, and
    /// never raises a song so far that its known peak would clip.
    public func scale(for mode: ReplayGainMode) -> Float {
        let choice: (gain: Double?, peak: Double?)
        switch mode {
        case .off: return 1
        case .song: choice = song != nil ? (song, songPeak) : (album, albumPeak)
        case .album: choice = album != nil ? (album, albumPeak) : (song, songPeak)
        }
        guard let gain = choice.gain else { return 1 }
        let scale = pow(10, gain / 20)
        guard scale > 1, let peak = choice.peak else { return Float(scale) }
        return Float(max(1, min(scale, 1 / peak)))
    }

    private static func decibels(_ value: Double?) -> Double? {
        value.flatMap { $0.isFinite && abs($0) <= 40 ? min($0, 20) : nil }
    }
    private static func peak(_ value: Double?) -> Double? { value.flatMap { $0 > 0 && $0 < 100 ? $0 : nil } }
}

extension Song {
    /// What to multiply the song's samples by to match others.
    public func volume(for mode: ReplayGainMode) -> Float { replayGain.map(ReplayGain.init)?.scale(for: mode) ?? 1 }
}
