import Foundation

/// The moving versions of an album's cover on Apple Music. Only some albums have any.
public struct AlbumMotion: Codable, Equatable, Sendable {
    public struct Clip: Codable, Equatable, Sendable {
        /// A list of the sizes the clip comes in.
        public let sizes: URL
        /// The clip's first frame.
        public let still: URL
    }
    /// As wide as it's tall.
    public var square: Clip?
    /// Four units tall for every three across, to fill the top of a phone's screen.
    public var tall: Clip?

    /// Reads the clips from an album's page.
    static func inPage(_ data: Data) -> AlbumMotion? {
        guard let top = ApplePage.top(of: data) else { return nil }
        func clip(_ artwork: String, _ name: String, _ size: String) -> Clip? {
            guard let clip = ApplePage.dictionary(top[artwork])?[name] as? [String: Any],
                let sizes = ApplePage.url(clip["video"], on: ".itunes.apple.com"),
                let still = ApplePage.picture(clip["previewFrame"], as: size)
            else { return nil }
            return Clip(sizes: sizes, still: still)
        }
        let motion = AlbumMotion(
            square: clip("videoArtwork", "motionDetailSquare", "1080x1080bb.jpg"),
            tall: clip("tallVideoArtwork", "motionDetailTall", "1080x1440bb.jpg"))
        return motion == AlbumMotion() ? nil : motion
    }

    /// The smallest download that's still sharp on a phone, or else the sharpest there is.
    static func size(in list: String, from address: URL) -> URL? {
        let lines = list.split(whereSeparator: \.isNewline)
        var found: [(width: Int, rate: Int, url: URL)] = []
        for (line, next) in zip(lines, lines.dropFirst()) where line.hasPrefix("#EXT-X-STREAM-INF") {
            guard !next.hasPrefix("#"), let width = number(after: "RESOLUTION=", in: line),
                let rate = number(after: ":BANDWIDTH=", in: line) ?? number(after: ",BANDWIDTH=", in: line),
                let url = ApplePage.url(
                    URL(string: String(next), relativeTo: address)?.absoluteString, on: ".itunes.apple.com")
            else { continue }
            found.append((width, rate, url))
        }
        return
            (found.filter { $0.width >= 1000 }.min { $0.rate < $1.rate }
            ?? found.max { ($0.width, -$0.rate) < ($1.width, -$1.rate) })?.url
    }

    /// The file one size is kept in. All its parts are ranges of a single file that plays by itself.
    static func file(in list: String, from address: URL) -> URL? {
        let parts = Set(list.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") })
        guard parts.count == 1, let part = parts.first, part.hasSuffix(".mp4"), !list.contains("#EXT-X-KEY") else {
            return nil
        }
        return ApplePage.url(URL(string: String(part), relativeTo: address)?.absoluteString, on: ".itunes.apple.com")
    }

    private static func number(after name: String, in line: Substring) -> Int? {
        line.range(of: name).flatMap { Int(line[$0.upperBound...].prefix { $0.isNumber }) }
    }

    /// A title without what sets editions of the same album apart, such as "(Deluxe Edition)" or " - EP".
    static func plainTitle(_ title: String) -> String {
        AppleMusicClient.normalized(
            title.replacingOccurrences(
                of: #"(\s*[(\[][^()\[\]]*[)\]])+\s*$|\s+-\s+(single|ep)\s*$"#, with: "",
                options: [.regularExpression, .caseInsensitive]))
    }
}

/// Finds things in the data Apple Music's web pages are built from.
enum ApplePage {
    /// What the page shows at the top.
    static func top(of data: Data) -> [String: Any]? {
        (sections(of: data).first?["items"] as? [[String: Any]])?.first
    }

    /// The albums a search page lists.
    static func albums(in data: Data) -> [AppleMusicClient.AppleAlbum] {
        func names(_ links: Any?) -> [String] {
            (links as? [[String: Any]] ?? []).compactMap { $0["title"] as? String }
        }
        return sections(of: data).flatMap { $0["items"] as? [[String: Any]] ?? [] }.compactMap { item in
            guard let content = item["contentDescriptor"] as? [String: Any], content["kind"] as? String == "album",
                let title = names(item["titleLinks"]).first, let page = url(content["url"], on: "music.apple.com")
            else { return nil }
            // Several artists are linked one by one. Elsewhere Apple writes them as "A, B & C".
            let artists = names(item["subtitleLinks"])
            let artist = [artists.dropLast().joined(separator: ", "), artists.last ?? ""].filter { !$0.isEmpty }
            return .init(artist: artist.joined(separator: " & "), title: title, page: page)
        }
    }

    private static func sections(of data: Data) -> [[String: Any]] {
        guard let tag = data.range(of: Data(#"id="serialized-server-data""#.utf8)),
            let start = data[tag.upperBound...].firstIndex(of: UInt8(ascii: ">")),
            let end = data.range(of: Data("</script>".utf8), in: start..<data.endIndex),
            let page = try? JSONSerialization.jsonObject(with: data[(start + 1)..<end.lowerBound]) as? [String: Any],
            let content = (page["data"] as? [[String: Any]])?.first?["data"] as? [String: Any]
        else { return [] }
        return content["sections"] as? [[String: Any]] ?? []
    }

    static func dictionary(_ value: Any?) -> [String: Any]? {
        (value as? [String: Any])?["dictionary"] as? [String: Any]
    }

    static func url(_ value: Any?, on host: String) -> URL? {
        guard let url = AppleMusicClient.https(value as? String), url.host?.hasSuffix(host) == true else {
            return nil
        }
        return url
    }

    /// The address of a picture without the size, which its description leaves open.
    static func address(_ picture: Any?) -> String? {
        guard let address = (picture as? [String: Any])?["url"] as? String,
            let size = address.range(of: "/{w}x{h}", options: .backwards)
        else { return nil }
        return String(address[..<size.lowerBound])
    }

    static func picture(_ picture: Any?, as size: String) -> URL? {
        address(picture).flatMap { url($0 + "/" + size, on: ".mzstatic.com") }
    }
}
