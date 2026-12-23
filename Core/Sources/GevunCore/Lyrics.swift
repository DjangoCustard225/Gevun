import Foundation

public struct LyricLine: Codable, Hashable, Sendable {
    public let start: Double?
    public let value: String
    public init(start: Double? = nil, value: String) {
        self.start = start
        self.value = value
    }
}

public struct StructuredLyrics: Codable, Hashable, Sendable {
    public let displayArtist: String?
    public let displayTitle: String?
    public let lang: String?
    public let synced: Bool
    public let offset: Double?
    public let line: [LyricLine]

    public init(
        displayArtist: String? = nil, displayTitle: String? = nil, lang: String? = nil,
        synced: Bool = false, offset: Double? = nil, line: [LyricLine]
    ) {
        self.displayArtist = displayArtist
        self.displayTitle = displayTitle
        self.lang = lang
        self.synced = synced
        self.offset = offset
        self.line = line
    }

    public var hasContent: Bool { line.contains { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    /// When a line begins, in seconds.
    public func seekTime(for index: Int) -> Double? {
        guard synced, line.indices.contains(index), let start = line[index].start else { return nil }
        // OpenSubsonic positive offsets show lines earlier.
        return max(0, (start - (offset ?? 0)) / 1000)
    }

    /// Synced lyrics as they're shown: the lines being sung, and the long pauses between them.
    public var cues: [LyricCue] {
        guard synced else { return [] }
        let timed = line.enumerated().compactMap { index, line in
            seekTime(for: index).map { (start: $0, text: line.value.trimmed) }
        }
        var cues: [LyricCue] = []
        if let first = timed.first(where: { !$0.text.isPause }), first.start >= LyricCue.shortestPause {
            cues.append(LyricCue(text: nil, start: 0, end: first.start))
        }
        for (index, line) in timed.enumerated() {
            let next = index + 1 < timed.count ? timed[index + 1].start : nil
            if !line.text.isPause {
                cues.append(LyricCue(text: line.text, start: line.start, end: next ?? .infinity))
            } else if !cues.isEmpty, cues.last?.text != nil,
                // An empty line marks where the last one ended. Several in a row are one pause.
                let end = timed[index...].first(where: { !$0.text.isPause })?.start,
                end - line.start >= LyricCue.shortestPause
            {
                cues.append(LyricCue(text: nil, start: line.start, end: end))
            }
        }
        return cues
    }
}

/// A line of synced lyrics, or a pause between lines. Times are in seconds.
public struct LyricCue: Hashable, Sendable {
    /// Shorter silences aren't shown.
    public static let shortestPause: Double = 5

    /// Nil for a pause.
    public let text: String?
    public let start: Double
    public let end: Double

    /// How far through it the song is, from 0 to 1.
    public func progress(at seconds: Double) -> Double {
        guard end > start, end.isFinite, seconds.isFinite else { return 0 }
        return min(1, max(0, (seconds - start) / (end - start)))
    }
}

extension Array where Element == LyricCue {
    public func index(at seconds: Double) -> Int? {
        guard seconds.isFinite else { return nil }
        return lastIndex { $0.start <= seconds }
    }
}

extension String {
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Whether a line has no words, only space or music notes.
    fileprivate var isPause: Bool { allSatisfy { $0.isWhitespace || "♪♫♬".contains($0) } }
}
