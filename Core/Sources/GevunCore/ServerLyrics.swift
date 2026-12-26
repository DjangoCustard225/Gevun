import Foundation

/// Lyrics as an OpenSubsonic server sends them, which keeps the times of words apart from the lines.
struct ServerLyrics: Decodable {
    private struct CueLine: Decodable {
        /// Which line it belongs to.
        let index: Int?
        let value: String?
        let cue: [Cue]?
    }
    private struct Cue: Decodable {
        let start, end: Double?
        /// Where in the line's UTF-8 the word starts.
        let byteStart: Int?
    }
    private enum CodingKeys: CodingKey { case kind, cueLine }
    /// Translations and pronunciations come as lyrics of their own.
    let isMain: Bool
    let lyrics: StructuredLyrics

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try values.decodeIfPresent(String.self, forKey: .kind) ?? ""
        isMain = kind.isEmpty || kind == "main"
        let plain = try StructuredLyrics(from: decoder)
        // Lyrics still show line by line if the words can't be read.
        let cues = (try? values.decodeIfPresent([CueLine].self, forKey: .cueLine)) ?? []
        guard !cues.isEmpty else { lyrics = plain; return }
        var byLine: [Int: CueLine] = [:]
        // The lead vocals come first.
        for cue in cues { if let index = cue.index, byLine[index] == nil { byLine[index] = cue } }
        lyrics = StructuredLyrics(
            displayArtist: plain.displayArtist, displayTitle: plain.displayTitle, lang: plain.lang,
            synced: plain.synced, offset: plain.offset,
            line: plain.line.enumerated().map { index, line in
                LyricLine(
                    start: line.start, value: line.value, words: byLine[index].flatMap { Self.words($0, of: line) })
            })
    }

    /// The line in parts that together make it up, each with its time.
    private static func words(_ cues: CueLine, of line: LyricLine) -> [LyricLine]? {
        // A line split between singers has only the lead's words here.
        guard let text = cues.value, text == line.value, let cue = cues.cue, !cue.isEmpty else { return nil }
        let bytes = Array(text.utf8), starts = cue.map { $0.byteStart ?? -1 }
        guard starts.allSatisfy({ (0..<bytes.count).contains($0) }), starts == starts.sorted() else { return nil }
        var words: [LyricLine] = []
        if starts[0] > 0 {
            guard let lead = String(bytes: bytes[..<starts[0]], encoding: .utf8) else { return nil }
            words.append(LyricLine(value: lead))
        }
        for (index, start) in starts.enumerated() {
            // The space after a word belongs to it.
            let end = index + 1 < starts.count ? starts[index + 1] : bytes.count
            guard let word = String(bytes: bytes[start..<end], encoding: .utf8) else { return nil }
            words.append(LyricLine(start: cue[index].start, value: word))
        }
        if let end = cue.last?.end { words.append(LyricLine(start: end, value: "")) }
        return words
    }
}
