import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Artist pictures and moving covers from Apple Music's public pages. Only names are sent.
public actor AppleMusicClient {
    private let session: URLSession
    /// When Apple was last searched, to stay under the 20 searches a minute it allows.
    private var appleSearches: [Date] = []
    private var clipFiles: [URL: URL] = [:]
    private static let appleSearchesPerMinute = 15
    /// Pictures looked up ahead leave the rest for pages that open and albums that play.
    private static let quietSearchesPerMinute = 8
    /// Says nothing about the app or whoever uses it.
    public static let userAgent = "MusicPlayer/1.0"
    public init(session: URLSession = .shared) { self.session = session }

    /// Too many artists were just looked up on Apple Music to ask about another one yet.
    public struct Busy: Error {}

    /// What Apple Music's page for an artist shows at the top.
    public struct ApplePictures: Codable, Equatable, Sendable {
        public var photo: URL?
        public var photoColor: String?
        public var logo: URL?
        public init(photo: URL? = nil, photoColor: String? = nil, logo: URL? = nil) {
            self.photo = photo
            self.photoColor = photoColor
            self.logo = logo
        }
    }

    /// The artist's pictures on Apple Music. Throws `Busy` when there have been too many searches lately,
    /// unless it `waits` for its turn.
    public func applePictures(name: String, waits: Bool) async throws -> ApplePictures {
        guard Self.names(name) else { return .init() }
        let results = try await searchApple(
            "musicArtist", for: name, waits: waits,
            limit: waits ? Self.quietSearchesPerMinute : Self.appleSearchesPerMinute)
        guard let page = try Self.applePage(results, name: name) else { return .init() }
        return Self.applePictures(inPage: try await request(page))
    }

    /// The moving versions of an album's cover, or nil without any. Waits its turn after other searches.
    public func motion(album: String, artist: String) async throws -> AlbumMotion? {
        guard !Self.normalized(album).isEmpty, Self.names(artist) else { return nil }
        let term = "\(artist) \(album)"
        let results = try await searchApple("album", for: term, waits: true)
        let pages = try Self.applePages(results, album: album, artist: artist).prefix(2)
        if let motion = try await motion(onOneOf: pages) { return motion }
        // That search leaves out some albums, and the explicit edition of many others, which is often the only
        // one with a moving cover. Apple Music's own search has them.
        var search = URLComponents(string: "https://music.apple.com/us/search")!
        search.queryItems = [URLQueryItem(name: "term", value: term)]
        let others = Self.applePages(inSearch: try await request(search.url!), album: album, artist: artist)
        let tried = Set(pages.map(\.lastPathComponent))
        return try await motion(onOneOf: others.filter { !tried.contains($0.lastPathComponent) }.prefix(2))
    }

    /// Reads the pages at the same time, since each takes over a second. The first one's cover goes first.
    private func motion(onOneOf pages: ArraySlice<URL>) async throws -> AlbumMotion? {
        guard let page = pages.first else { return nil }
        async let other = pages.count > 1 ? request(pages[pages.startIndex + 1]) : nil
        if let motion = AlbumMotion.inPage(try await request(page)) { return motion }
        return try await other.flatMap(AlbumMotion.inPage)
    }

    /// Where to download a clip from, as one file.
    public func file(of clip: AlbumMotion.Clip) async throws -> URL? {
        if let file = clipFiles[clip.sizes] { return file }
        let sizes = String(decoding: try await request(clip.sizes), as: UTF8.self)
        guard let size = AlbumMotion.size(in: sizes, from: clip.sizes) else { return nil }
        let file = AlbumMotion.file(in: String(decoding: try await request(size), as: UTF8.self), from: size)
        clipFiles[clip.sizes] = file
        return file
    }

    private func searchApple(
        _ entity: String, for term: String, waits: Bool, limit: Int = appleSearchesPerMinute
    ) async throws -> Data {
        while true {
            appleSearches.removeAll { $0.timeIntervalSinceNow < -60 }
            guard appleSearches.count >= limit, let first = appleSearches.first else { break }
            guard waits else { throw Busy() }
            try await Task.sleep(for: .seconds(max(0.1, first.timeIntervalSinceNow + 60)))
        }
        appleSearches.append(Date())
        var parts = URLComponents(string: "https://itunes.apple.com/search")!
        parts.queryItems = [
            URLQueryItem(name: "term", value: term), URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "10"),
        ]
        return try await request(parts.url!)
    }

    /// The page of the best match with the artist's exact name; Apple lists the best known first.
    static func applePage(_ data: Data, name: String) throws -> URL? {
        struct Response: Decodable { let results: [Item] }
        struct Item: Decodable { let artistName: String?; let artistLinkUrl: String? }
        let match = try JSONDecoder().decode(Response.self, from: data).results.first {
            normalized($0.artistName ?? "") == normalized(name)
        }
        guard let page = https(match?.artistLinkUrl), page.host == "music.apple.com" else { return nil }
        return page
    }

    /// An album as Apple lists it.
    struct AppleAlbum: Equatable {
        let artist, title: String
        let page: URL
    }

    /// The pages of an album in the results of a search.
    static func applePages(_ data: Data, album: String, artist: String) throws -> [URL] {
        struct Response: Decodable { let results: [Item] }
        struct Item: Decodable {
            let artistName: String?
            let collectionName: String?
            let collectionViewUrl: String?
        }
        let found = try JSONDecoder().decode(Response.self, from: data).results.compactMap { item in
            https(item.collectionViewUrl).map {
                AppleAlbum(artist: item.artistName ?? "", title: item.collectionName ?? "", page: $0)
            }
        }
        return editions(of: album, by: artist, in: found)
    }

    /// The pages of an album on Apple Music's search page.
    static func applePages(inSearch data: Data, album: String, artist: String) -> [URL] {
        editions(of: album, by: artist, in: ApplePage.albums(in: data))
    }

    /// First the albums with this exact title, then its other editions.
    private static func editions(of album: String, by artist: String, in found: [AppleAlbum]) -> [URL] {
        let title = normalized(album), plain = AlbumMotion.plainTitle(album)
        let found = found.filter {
            $0.page.host == "music.apple.com" && normalized($0.artist) == normalized(artist)
        }
        let exact = found.filter { normalized($0.title) == title }
        let others = found.filter { normalized($0.title) != title && AlbumMotion.plainTitle($0.title) == plain }
        return (exact + others).map(\.page)
    }

    static func applePictures(inPage data: Data) -> ApplePictures {
        let top = ApplePage.top(of: data)
        var pictures = ApplePictures(photo: applePhoto(inPage: data))
        pictures.logo = ApplePage.picture(ApplePage.dictionary(top?["artistLogo"]), as: "900x450bb.png")
        // The page describes several pictures of the artist, among them this one.
        if let photo = pictures.photo?.deletingLastPathComponent().path {
            let match = top?.values.lazy.compactMap(ApplePage.dictionary).first {
                ApplePage.address($0).flatMap { URL(string: $0)?.path } == photo
            }
            pictures.photoColor = match?["bgColor"] as? String
        }
        return pictures
    }

    /// The photo a page offers for link previews. Artists without one get an album cover or Apple Music's
    /// logo there, which are left out.
    static func applePhoto(inPage data: Data) -> URL? {
        let head = String(decoding: data.prefix(100_000), as: UTF8.self)
        guard
            let tag = head.range(
                of: #"<meta[^>]*property="og:image"[^>]*content="[^"]+""#, options: .regularExpression),
            let content = head[tag].range(of: "content=\""),
            let url = https(
                String(head[content.upperBound..<tag.upperBound].dropLast()).replacingOccurrences(
                    of: "&amp;", with: "&")),
            url.host?.hasSuffix(".mzstatic.com") == true,
            url.path.contains("/AMCArtistImages") || url.path.contains("/Features")
        else { return nil }
        // The last part of the address is the size and crop to send.
        return url.deletingLastPathComponent().appendingPathComponent("1200x1200cc.jpg")
    }

    private func request(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if response.statusCode == 404 { return Data("{}".utf8) }
        guard (200..<300).contains(response.statusCode), data.count <= 4 * 1024 * 1024 else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    /// Whether it's the name of someone, not a stand-in for one.
    private static func names(_ artist: String) -> Bool {
        !["", "unknown artist", "[unknown artist]", "unknown"].contains(normalized(artist))
    }

    public static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func https(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme == "https", url.host != nil, url.user == nil,
            url.password == nil
        else { return nil }
        return url
    }
}
