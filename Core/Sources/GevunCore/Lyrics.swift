import Foundation

public struct LyricLine: Codable, Hashable, Sendable {
    public let start: Double?
    public let value: String
    /// The line in parts, each with the time it's sung, if the file has those. Together they make up `value`.
    public let words: [LyricLine]?
    public init(start: Double? = nil, value: String, words: [LyricLine]? = nil) {
        self.start = start
        self.value = value
        self.words = words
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
        return seconds(start)
    }

    /// A time in the lyrics as seconds into the song. Positive offsets show lines earlier.
    private func seconds(_ time: Double) -> Double { max(0, (time - (offset ?? 0)) / 1000) }

    /// Synced lyrics as they're shown: the lines being sung, and the long pauses between them.
    public var cues: [LyricCue] {
        guard synced else { return [] }
        let timed = line.compactMap { line in
            line.start.map { (start: seconds($0), text: line.value.trimmed, words: line.words) }
        }
        var cues: [LyricCue] = []
        if let first = timed.first(where: { !$0.text.isPause }), first.start >= LyricCue.shortestPause {
            cues.append(LyricCue(text: nil, start: 0, end: first.start))
        }
        for (index, line) in timed.enumerated() {
            let next = index + 1 < timed.count ? timed[index + 1].start : nil
            if !line.text.isPause {
                let end = next ?? .infinity
                let words = line.words.flatMap { LyricCue.words($0, seconds: seconds, end: end) } ?? []
                var arrival = line.start - LyricCue.lead
                // Once the last line has been sung, the next one needn't wait until it starts.
                if !words.isEmpty, let sung = cues.last?.words.last?.end {
                    arrival = min(arrival, max(sung + 0.2, line.start - 1))
                }
                cues.append(LyricCue(text: line.text, start: line.start, end: end, words: words, arrival: arrival))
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
    /// Part of a line, and when it's sung.
    public struct Word: Hashable, Sendable {
        public let text: String
        public let start: Double
        public let end: Double
    }

    /// Shorter silences aren't shown.
    public static let shortestPause: Double = 5
    /// Lines light up a touch early, which reads as exactly on time.
    public static let lead = 0.18

    /// Nil for a pause.
    public let text: String?
    public let start: Double
    public let end: Double
    /// Together they make up `text`. Empty if only the line has a time.
    public let words: [Word]
    /// When the line becomes the current one.
    public let arrival: Double

    init(text: String?, start: Double, end: Double, words: [Word] = [], arrival: Double? = nil) {
        self.text = text
        self.start = start
        self.end = end
        self.words = words
        self.arrival = arrival ?? start - Self.lead
    }

    /// The words of a line without the space around it. Nil if their times make no sense.
    fileprivate static func words(_ parts: [LyricLine], seconds: (Double) -> Double, end: Double) -> [Word]? {
        var words: [Word] = []
        for (index, part) in parts.enumerated() {
            let isFirst = parts[..<index].allSatisfy { $0.value.trimmed.isEmpty }
            let isLast = parts[(index + 1)...].allSatisfy { $0.value.trimmed.isEmpty }
            var text = part.value[...]
            if isFirst { text = text.drop(while: \.isWhitespace) }
            if isLast { while text.last?.isWhitespace == true { text.removeLast() } }
            guard !text.isEmpty else { continue }
            // What comes before the first time is sung along with it.
            guard let start = part.start ?? parts.first(where: { $0.start != nil })?.start else { return nil }
            let next = parts[(index + 1)...].first { $0.start != nil }?.start.map(seconds)
            let from = seconds(start), to = next ?? min(end, from + 0.6)
            guard to >= from, from >= words.last?.start ?? 0 else { return nil }
            words.append(Word(text: String(text), start: from, end: to))
        }
        return words.isEmpty ? nil : words
    }

    /// How far through it the song is, from 0 to 1.
    public func progress(at seconds: Double) -> Double {
        guard end > start, end.isFinite, seconds.isFinite else { return 0 }
        return min(1, max(0, (seconds - start) / (end - start)))
    }
}

extension Array where Element == LyricCue {
    /// The line that's current at a moment in the song.
    public func index(at seconds: Double) -> Int? {
        guard seconds.isFinite else { return nil }
        return lastIndex { $0.arrival <= seconds }
    }
}

extension String {
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Whether a line has no words, only space or music notes.
    fileprivate var isPause: Bool { allSatisfy { $0.isWhitespace || "♪♫♬".contains($0) } }
}
