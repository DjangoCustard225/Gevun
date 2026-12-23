import XCTest
@testable import GevunCore

final class SongMixTests: XCTestCase {
    private let rate = 44_100.0

    /// Plays `seconds` of a tone through `mix` in uneven buffers, as a player would.
    private func play(_ mix: SongMix, hertz: Double, from start: Double, seconds: Double) -> [Float] {
        var mix = mix
        var samples = (0..<Int(seconds * rate)).map { Float(0.5 * sin(2 * .pi * hertz * Double($0) / rate)) }
        samples.withUnsafeMutableBufferPointer { all in
            var offset = 0
            while offset < all.count {
                let count = min(all.count - offset, offset.isMultiple(of: 2) ? 1024 : 777)
                let buffer = UnsafeMutableBufferPointer(rebasing: all[offset..<offset + count])
                mix.process([buffer], at: start + Double(offset) / rate, rate: rate)
                offset += count
            }
        }
        return samples
    }
    private func loudness(_ samples: [Float], at seconds: Double) -> Float {
        let middle = Int(seconds * rate)
        return samples[max(0, middle - 2205)..<min(samples.count, middle + 2205)].map(abs).max() ?? 0
    }

    func testSongsPassThroughUntouchedOutsideAFade() {
        let plain = play(SongMix(), hertz: 440, from: 0, seconds: 1)
        var mix = SongMix()
        mix.fadeIn = .init(start: 0, duration: 4)
        mix.fadeOut = .init(start: 100, duration: 4)
        XCTAssertEqual(play(mix, hertz: 440, from: 50, seconds: 1), plain)
    }

    func testTrebleCrossesEvenlyAndBassSwapsHalfway() {
        var incoming = SongMix()
        incoming.fadeIn = .init(start: 2, duration: 4)
        var outgoing = SongMix()
        outgoing.fadeOut = .init(start: 180, duration: 4)
        let trebleIn = play(incoming, hertz: 4000, from: 2, seconds: 5)
        let trebleOut = play(outgoing, hertz: 4000, from: 180, seconds: 5)
        XCTAssertEqual(loudness(trebleIn, at: 2), 0.354, accuracy: 0.02)
        XCTAssertEqual(loudness(trebleOut, at: 2), 0.354, accuracy: 0.02)
        XCTAssertEqual(loudness(trebleIn, at: 4.5), 0.5, accuracy: 0.01)
        XCTAssertEqual(loudness(trebleOut, at: 4.5), 0, accuracy: 0.001)
        // A quarter of the way in, only the old song has bass; three quarters in, only the new one.
        let bassIn = play(incoming, hertz: 50, from: 2, seconds: 5)
        let bassOut = play(outgoing, hertz: 50, from: 180, seconds: 5)
        XCTAssertLessThan(loudness(bassIn, at: 1), 0.12)
        XCTAssertGreaterThan(loudness(bassOut, at: 1), 0.42)
        XCTAssertGreaterThan(loudness(bassIn, at: 3), 0.42)
        XCTAssertLessThan(loudness(bassOut, at: 3), 0.12)
    }

    func testGainGlidesAndNeverClips() {
        var mix = SongMix(gain: 1)
        mix.gain = 4
        let raised = play(mix, hertz: 440, from: 10, seconds: 1)
        XCTAssertEqual(raised[0], 0)
        XCTAssertLessThan(raised[..<100].map(abs).max()!, 0.66)
        XCTAssertLessThanOrEqual(raised.map(abs).max()!, 1)
        XCTAssertEqual(
            loudness(play(SongMix(gain: 0.5), hertz: 440, from: 0, seconds: 1), at: 0.5), 0.25, accuracy: 0.01)
    }

    func testCrossfadesFitTheMusic() throws {
        let plain = try XCTUnwrap(CrossfadePlan(seconds: 4, duration: 200, nextDuration: 180))
        XCTAssertEqual(plain.fadeOut, .init(start: 196, duration: 4))
        XCTAssertEqual(plain.fadeIn, .init(start: 0, duration: 4))
        // Silence at both ends is skipped, and a long fade-out is overlapped.
        let trimmed = try XCTUnwrap(
            CrossfadePlan(seconds: 4, duration: 200, ending: SongEnding(audible: 190), nextDuration: 180, intro: 1.5))
        XCTAssertEqual(trimmed.fadeOut, .init(start: 186, duration: 4))
        XCTAssertEqual(trimmed.fadeIn, .init(start: 1.5, duration: 4))
        let faded = try XCTUnwrap(
            CrossfadePlan(seconds: 4, duration: 200, ending: SongEnding(audible: 198, faded: 185), nextDuration: 180))
        XCTAssertEqual(faded.fadeOut.end, 189)
        // Short songs give up at most half, and a late start shortens the fade.
        XCTAssertEqual(CrossfadePlan(seconds: 12, duration: 200, nextDuration: 6)?.fadeOut.duration, 3)
        XCTAssertEqual(
            CrossfadePlan(seconds: 4, duration: 200, nextDuration: 180, earliest: 198)?.fadeOut,
            .init(start: 198, duration: 2))
        XCTAssertNil(CrossfadePlan(seconds: 4, duration: 200, nextDuration: 180, earliest: 199.8))
        XCTAssertNil(CrossfadePlan(seconds: 0, duration: 200, nextDuration: 180))
    }

    func testFindsHowASongEndsAndBegins() throws {
        let loud = [Float](repeating: -12, count: 400)
        let silence = [Float](repeating: -90, count: 100)
        let ending = try XCTUnwrap(SongEnding(decibels: loud + silence, first: 100, window: 0.05))
        XCTAssertEqual(try XCTUnwrap(ending.audible), 120, accuracy: 0.001)
        // A steady fall of 40 dB over ten seconds is a fade-out.
        let falling = (0..<200).map { -12 - Float($0) / 5 }
        let fade = try XCTUnwrap(SongEnding(decibels: loud + falling, first: 0, window: 0.05))
        XCTAssertEqual(try XCTUnwrap(fade.faded), 24.5, accuracy: 0.6)
        XCTAssertNil(SongEnding(decibels: silence, first: 0, window: 0.05))
        XCTAssertEqual(
            SongEnding.intro(decibels: Array(silence.prefix(20)) + loud, window: 0.05), 0.95, accuracy: 0.001)
        XCTAssertEqual(SongEnding.intro(decibels: loud, window: 0.05), 0)
    }
}
