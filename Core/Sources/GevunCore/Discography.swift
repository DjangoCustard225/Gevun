/// A date that may be only a year, or a year and a month.
public struct ReleaseDate: Codable, Hashable, Sendable {
    public let year: Int?
    public let month: Int?
    public let day: Int?

    public init(year: Int?, month: Int? = nil, day: Int? = nil) {
        self.year = year
        self.month = month
        self.day = day
    }

    fileprivate var order: Int { (year ?? 0) * 10_000 + (month ?? 0) * 100 + (day ?? 0) }
}

extension Album {
    /// The most that's known about when the album came out.
    public var released: ReleaseDate? {
        let known = [originalReleaseDate, releaseDate, ReleaseDate(year: year)].compactMap { $0 }
        return known.first { ($0.year ?? 0) > 0 }
    }
}

/// An artist's albums sorted onto the shelves of their page, the newest first.
public struct Discography: Sendable {
    public private(set) var albums: [Album] = []
    public private(set) var singles: [Album] = []
    public private(set) var compilations: [Album] = []
    /// Other artists' albums this one plays on.
    public private(set) var appearsOn: [Album] = []

    public init(_ all: [Album], artistID: String, artistName: String) {
        for album in Self.newestFirst(all) {
            let types = Set((album.releaseTypes ?? []).map { $0.lowercased() })
            let name = album.name.lowercased()
            if !Self.isBy(artistID, artistName, album) {
                appearsOn.append(album)
            } else if album.isCompilation == true || types.contains("compilation") {
                compilations.append(album)
            } else if !types.isDisjoint(with: ["single", "ep"]) || name.hasSuffix(" - single") || name.hasSuffix(" ep")
            {
                singles.append(album)
            } else {
                albums.append(album)
            }
        }
    }

    /// Everything by the artist, the newest first.
    public var own: [Album] { Self.newestFirst(albums + singles + compilations) }

    /// The latest release whose date is known.
    public var latest: Album? { Self.newestFirst(albums + singles).first { $0.released != nil } }

    private static func isBy(_ id: String, _ name: String, _ album: Album) -> Bool {
        let credits = (album.artists ?? []).compactMap(\.id) + [album.artistId].compactMap { $0 }
        return credits.isEmpty || credits.contains(id) || album.artistName == name
    }

    /// Albums without a date come last, in the order the server gave them.
    private static func newestFirst(_ albums: [Album]) -> [Album] {
        albums.enumerated().sorted { first, second in
            let dates = (first.element.released?.order ?? 0, second.element.released?.order ?? 0)
            return dates.0 == dates.1 ? first.offset < second.offset : dates.0 > dates.1
        }.map(\.element)
    }
}
