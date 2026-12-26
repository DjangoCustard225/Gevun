import XCTest
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
@testable import GevunCore

final class AppleMusicTests: XCTestCase {
    private let list = URL(string: "https://mvod.itunes.apple.com/itunes-assets/v4/P9_default.m3u8")!

    func testClipsComeFromTheTopOfThePage() {
        func motion(_ top: String) -> AlbumMotion? {
            AlbumMotion.inPage(
                Data(
                    #"<script id="serialized-server-data">{"data":[{"data":{"sections":[{"items":[{\#(top)}]}]}}]}</script>"#
                        .utf8))
        }
        let still = "https://is1-ssl.mzstatic.com/image/thumb/Video211/a.png"
        func clip(_ name: String, video: String) -> String {
            #"{"dictionary":{"\#(name)":{"previewFrame":{"bgColor":"245789","gradient":{"y2":0.29},"#
                + #""url":"\#(still)/{w}x{h}bb.{f}"},"video":"\#(video)"}}}"#
        }
        let found = motion(#""tallVideoArtwork":\#(clip("motionDetailTall", video: list.absoluteString))"#)
        XCTAssertNil(found?.square)
        XCTAssertEqual(found?.tall?.sizes, list)
        XCTAssertEqual(found?.tall?.still.absoluteString, still + "/1080x1440bb.jpg")
        XCTAssertNil(motion(#""videoArtwork":null"#))
        XCTAssertNil(
            motion(#""videoArtwork":\#(clip("motionDetailSquare", video: "https://example.com/a.m3u8"))"#))
        XCTAssertNil(AlbumMotion.inPage(Data("<html></html>".utf8)))
    }

    func testSearchPageListsAlbumsWithTheirArtists() {
        func item(_ kind: String, _ title: String, _ artists: [String], _ id: Int) -> String {
            let links = artists.map { #"{"title":"\#($0)"}"# }.joined(separator: ",")
            return #"{"titleLinks":[{"title":"\#(title)"}],"subtitleLinks":[\#(links)],"#
                + #""contentDescriptor":{"kind":"\#(kind)","url":"https://music.apple.com/us/album/x/\#(id)"}}"#
        }
        let top =
            #"{"title":"OCTANE","contentDescriptor":{"kind":"album","url":"https://music.apple.com/us/album/x/1"}}"#
        let shelf = [
            item("album", "OCTANE", ["Don Toliver"], 1), item("album", "OCTANE", ["Someone"], 2),
            item("album", "OCTANE (Deluxe)", ["Don Toliver"], 3), item("playlist", "OCTANE", ["Don Toliver"], 4),
            item("album", "Trio", ["A", "B", "C"], 5),
        ].joined(separator: ",")
        let page = Data(
            #"<script id="serialized-server-data">{"data":[{"data":{"sections":[{"items":[\#(top)]},{"items":[\#(shelf)]}]}}]}</script>"#
                .utf8)
        func pages(_ title: String, _ artist: String) -> [String] {
            AppleMusicClient.applePages(inSearch: page, album: title, artist: artist).map(\.lastPathComponent)
        }
        XCTAssertEqual(pages("Octane", "Don Toliver"), ["1", "3"])
        XCTAssertEqual(pages("Trio", "A, B & C"), ["5"])
        XCTAssertEqual(pages("Trio", "A"), [])
        XCTAssertEqual(AppleMusicClient.applePages(inSearch: Data(), album: "Trio", artist: "A"), [])
    }

    func testPicksTheSmallestSharpSize() {
        func size(_ streams: [(Int, Int)]) -> String? {
            let text = streams.map {
                "#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=9,BANDWIDTH=\($0.1),RESOLUTION=\($0.0)x\($0.0)\n\($0.0)_\($0.1).m3u8"
            }
            return AlbumMotion.size(in: "#EXTM3U\n" + text.joined(separator: "\n"), from: list)?.lastPathComponent
        }
        XCTAssertEqual(size([(486, 100), (1080, 4000), (1078, 3000), (2160, 7000)]), "1078_3000.m3u8")
        XCTAssertEqual(size([(360, 100), (486, 900), (486, 600)]), "486_600.m3u8")
        XCTAssertNil(size([]))
    }

    func testOnlyUnprotectedSingleFilesAreUsed() {
        let parts = "#EXTM3U\n#EXT-X-MAP:URI=\"a.mp4\",BYTERANGE=\"9@0\"\n#EXT-X-BYTERANGE:5@9\na.mp4\n"
        XCTAssertEqual(
            AlbumMotion.file(in: parts + "#EXT-X-BYTERANGE:5@14\na.mp4", from: list)?.absoluteString,
            "https://mvod.itunes.apple.com/itunes-assets/v4/a.mp4")
        XCTAssertNil(AlbumMotion.file(in: parts + "b.mp4", from: list))
        XCTAssertNil(AlbumMotion.file(in: "#EXT-X-KEY:METHOD=SAMPLE-AES\n" + parts, from: list))
    }

    func testAlbumsMatchByArtistAndTitle() throws {
        func album(_ artist: String, _ title: String, _ id: Int) -> String {
            #"{"artistName":"\#(artist)","collectionName":"\#(title)","collectionViewUrl":"https://music.apple.com/\#(id)"}"#
        }
        let results = Data(
            #"""
            {"results":[\#(album("Taylor Swift", "Midnights (The Til Dawn Edition)", 1)),
            \#(album("Taylor Swift", "Midnights", 2)),\#(album("Someone", "Midnights", 3)),
            \#(album("Taylor Swift", "Midnights Live", 4))]}
            """#.utf8)
        func pages(_ title: String) throws -> [String] {
            try AppleMusicClient.applePages(results, album: title, artist: "taylor swift").map(\.lastPathComponent)
        }
        XCTAssertEqual(try pages("Midnights"), ["2", "1"])
        XCTAssertEqual(try pages("Midnights [Deluxe]"), ["1", "2"])
        XCTAssertEqual(try pages("Lover"), [])
        XCTAssertEqual(AlbumMotion.plainTitle("ALL MY LOVE - Single"), "all my love")
        XCTAssertEqual(AlbumMotion.plainTitle("30"), "30")
    }

    func testApplePicksTheFirstArtistWithTheExactName() throws {
        func page(_ name: String) throws -> URL? {
            try AppleMusicClient.applePage(
                Data(
                    #"{"results":[{"artistName":"Kristian Bush","artistLinkUrl":"https://music.apple.com/us/artist/3"},{"artistName":"Beyoncé","artistLinkUrl":"https://music.apple.com/us/artist/beyonc%C3%A9/1?uo=4"},{"artistName":"Beyoncé","artistLinkUrl":"https://music.apple.com/us/artist/2"},{"artistName":"Odd","artistLinkUrl":"https://example.com/4"},{"artistName":"None"}]}"#
                        .utf8), name: name)
        }
        XCTAssertEqual(try page("beyonce")?.absoluteString, "https://music.apple.com/us/artist/beyonc%C3%A9/1?uo=4")
        for name in ["Bush", "Odd", "None"] { XCTAssertNil(try page(name), name) }
    }

    func testApplePhotosLeaveOutCoversAndLogos() {
        func photo(_ url: String) -> String? {
            AppleMusicClient.applePhoto(
                inPage: Data(
                    #"<head><meta name="x" content="y"><meta property="og:image" content="\#(url)"></head>"#.utf8)
            )?.absoluteString
        }
        let images = "https://is1-ssl.mzstatic.com/image/thumb/"
        XCTAssertEqual(
            photo(images + "AMCArtistImages211/v4/a8/file_cropped.png/1200x630cw.png"),
            images + "AMCArtistImages211/v4/a8/file_cropped.png/1200x1200cc.jpg")
        XCTAssertNotNil(photo(images + "Features221/v4/9c/mza_51.jpeg/1200x630cw.png"))
        for other in [
            images + "Music221/v4/0f/453897.jpg/1200x630cw.png", "https://music.apple.com/assets/meta/apple-music.png",
            "https://example.com/AMCArtistImages211/a.png/1200x630cw.png", "",
        ] { XCTAssertNil(photo(other), other) }
    }

    func testApplePicturesComeFromThePageData() {
        let images = "https://is1-ssl.mzstatic.com/image/thumb/", photo = images + "AMCArtistImages221/v4/63/a.png"
        func pictures(_ top: String) -> AppleMusicClient.ApplePictures {
            AppleMusicClient.applePictures(
                inPage: Data(
                    #"""
                    <meta property="og:image" content="\#(photo)/1200x630cw.png"><script type="application/json" \#
                    id="serialized-server-data">{"data":[{"data":{"sections":[{"items":[{\#(top)}]}]}}]}</script>
                    """#.utf8))
        }
        let found = pictures(
            #"""
            "artistLogo":{"dictionary":{"bgColor":"7332b4","url":"\#(images)bvq/{w}x{h}{c}.{f}"},"cropStyle":"bb"},
            "artwork":{"dictionary":{"bgColor":"ffffff","url":"\#(images)Features/b.png/{w}x{h}{c}.{f}"}},
            "colorBackdropArtwork":{"dictionary":{"bgColor":"0090d5","url":"\#(photo)/{w}x{h}{c}.{f}"}}
            """#)
        XCTAssertEqual(found.photo?.absoluteString, photo + "/1200x1200cc.jpg")
        XCTAssertEqual(found.photoColor, "0090d5")
        XCTAssertEqual(found.logo?.absoluteString, images + "bvq/900x450bb.png")
        let bare = pictures(#""artistLogo":null,"artwork":{"dictionary":{"url":"https://example.com/{w}x{h}.png"}}"#)
        XCTAssertNotNil(bare.photo)
        XCTAssertNil(bare.photoColor)
        XCTAssertNil(bare.logo)
        XCTAssertNil(pictures(#""artistLogo":{"dictionary":{"url":"https://example.com/a/{w}x{h}{c}.{f}"}}"#).logo)
    }

    func testAppleSearchesStayUnderItsLimit() async throws {
        AppleProtocol.configure { _ in (200, Data(#"{"results":[]}"#.utf8)) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AppleProtocol.self]
        let client = AppleMusicClient(session: URLSession(configuration: config))
        for index in 0..<15 {
            let pictures = try await client.applePictures(name: "Artist \(index)", waits: false)
            XCTAssertEqual(pictures, .init())
        }
        do {
            _ = try await client.applePictures(name: "One more", waits: false)
            XCTFail("Expected it to be too busy")
        } catch is AppleMusicClient.Busy {}
        XCTAssertEqual(AppleProtocol.requests.count, 15)
        XCTAssertEqual(AppleProtocol.requests.first?.url?.host, "itunes.apple.com")
    }
}

private final class AppleProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> (Int, Data))?
    private static var recorded: [URLRequest] = []
    static var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }
    static func configure(_ handler: @escaping (URLRequest) -> (Int, Data)) {
        lock.lock(); defer { lock.unlock() }
        self.handler = handler
        recorded = []
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.recorded.append(request)
        let handler = Self.handler
        Self.lock.unlock()
        let (status, data) = handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
