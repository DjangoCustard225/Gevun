import XCTest

@testable import GevunCore

final class DiscographyTests: XCTestCase {
    private func albums(_ json: String) throws -> [Album] {
        try JSONDecoder().decode([Album].self, from: Data(json.utf8))
    }

    func testSortsAlbumsOntoShelvesNewestFirst() throws {
        let all = try albums(
            #"""
            [{"id":"old","name":"Old","artistId":"a","year":2018},
             {"id":"undated","name":"Undated","artistId":"a","originalReleaseDate":{},"releaseDate":{},"releaseTypes":[]},
             {"id":"new","name":"New","artistId":"a","year":2020,"originalReleaseDate":{"year":2020,"month":9,"day":18}},
             {"id":"single","name":"Song","artistId":"a","releaseTypes":["Single"],"releaseDate":{"year":2020,"month":11}},
             {"id":"named","name":"Song - Single","artistId":"a","year":2019},
             {"id":"ep","name":"Short EP","artistId":"a","year":2017},
             {"id":"best","name":"Best Of","artistId":"a","releaseTypes":["album","compilation"],"year":2022},
             {"id":"guest","name":"Guest","artistId":"b","artists":[{"id":"b","name":"B"}],"year":2025}]
            """#)
        let shelves = Discography(all, artistID: "a", artistName: "A")
        XCTAssertEqual(shelves.albums.map(\.id), ["new", "old", "undated"])
        XCTAssertEqual(shelves.singles.map(\.id), ["single", "named", "ep"])
        XCTAssertEqual(shelves.compilations.map(\.id), ["best"])
        XCTAssertEqual(shelves.appearsOn.map(\.id), ["guest"])
        XCTAssertEqual(shelves.latest?.id, "single")
        XCTAssertEqual(shelves.own.map(\.id), ["best", "single", "new", "named", "old", "ep", "undated"])
    }

    func testReleaseDateFallsBackToTheYear() throws {
        let all = try albums(
            #"[{"id":"1","name":"A","year":2006,"originalReleaseDate":{}},{"id":"2","name":"B","year":0},{"id":"3","name":"C"}]"#
        )
        XCTAssertEqual(all[0].released, ReleaseDate(year: 2006))
        XCTAssertNil(all[1].released)
        XCTAssertNil(all[2].released)
        XCTAssertNil(Discography([all[1], all[2]], artistID: "a", artistName: "A").latest)
    }
}
