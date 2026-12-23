import XCTest
@testable import GevunCore

final class ReplayGainTests: XCTestCase {
    private func song(_ gain: String) throws -> Song {
        try JSONDecoder().decode(Song.self, from: Data(#"{"id":"1","title":"One","replayGain":\#(gain)}"#.utf8))
    }

    func testReadsWhatTheServerSends() throws {
        let full = try song(#"{"trackGain":-7.43,"albumGain":1.5,"trackPeak":0.988,"albumPeak":1.02}"#)
        XCTAssertEqual(
            full.replayGain.map(ReplayGain.init), ReplayGain(song: -7.43, album: 1.5, songPeak: 0.988, albumPeak: 1.02))
        XCTAssertEqual(full.volume(for: .song), 0.425, accuracy: 0.001)
        XCTAssertEqual(full.volume(for: .off), 1)
        // Nonsense gains are ignored, and a peak of zero means it isn't known.
        XCTAssertEqual(try song(#"{"trackGain":-900}"#).volume(for: .song), 1)
        XCTAssertEqual(try song(#"{"trackGain":6,"trackPeak":0}"#).volume(for: .song), 1.995, accuracy: 0.001)
        XCTAssertEqual(try song("{}").volume(for: .song), 1)
        XCTAssertEqual(try song("null").volume(for: .song), 1)
    }

    func testScaleFollowsTheModeAndFallsBack() {
        let both = ReplayGain(song: -6, album: -12)
        XCTAssertEqual(both.scale(for: .off), 1)
        XCTAssertEqual(both.scale(for: .song), 0.501, accuracy: 0.001)
        XCTAssertEqual(both.scale(for: .album), 0.251, accuracy: 0.001)
        XCTAssertEqual(ReplayGain(song: -6).scale(for: .album), 0.501, accuracy: 0.001)
        XCTAssertEqual(ReplayGain(album: -12).scale(for: .song), 0.251, accuracy: 0.001)
        XCTAssertEqual(ReplayGain().scale(for: .song), 1)
    }

    func testRaisingASongStopsAtItsPeak() {
        XCTAssertEqual(ReplayGain(song: 6, songPeak: 0.8).scale(for: .song), 1.25, accuracy: 0.001)
        XCTAssertEqual(ReplayGain(song: 6, songPeak: 1.1).scale(for: .song), 1)
        XCTAssertEqual(ReplayGain(song: 6).scale(for: .song), 1.995, accuracy: 0.001)
        // Peaks don't matter when turning a song down.
        XCTAssertEqual(ReplayGain(song: -6, songPeak: 1.4).scale(for: .song), 0.501, accuracy: 0.001)
    }
}
