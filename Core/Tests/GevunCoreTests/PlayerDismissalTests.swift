import XCTest
@testable import GevunCore

final class PlayerDismissalTests: XCTestCase {
    func testPullTracksFingerBeforeResistanceAndNeverMovesUpward() {
        let motion = PlayerDismissalPhysics(height: 850)
        XCTAssertEqual(motion.offset(for: -50), 0)
        for distance in [0.0, 1, 10, 100, 300, 510] {
            XCTAssertEqual(motion.offset(for: distance), distance, accuracy: 0.000001)
        }
    }

    func testLongPullResistanceIsContinuousBoundedAndInvertible() {
        let motion = PlayerDismissalPhysics(height: 850)
        var previous = 0.0
        for distance in stride(from: 0.0, through: 3000, by: 0.5) {
            let offset = motion.offset(for: distance)
            XCTAssertGreaterThanOrEqual(offset, previous)
            XCTAssertLessThan(offset, 850 * 0.85)
            XCTAssertEqual(motion.distance(for: offset), distance, accuracy: 0.000001)
            previous = offset
        }
        XCTAssertEqual(motion.offset(for: 510.001) - motion.offset(for: 510), 0.001, accuracy: 0.000001)
        XCTAssertEqual(motion.velocity(600, at: 510), 600)
        XCTAssertLessThan(motion.velocity(600, at: 1000), 600)
    }

    func testIntentionalDistanceAndFlicksDismissButTinyPullsDoNot() {
        let motion = PlayerDismissalPhysics(height: 850)
        XCTAssertTrue(motion.shouldDismiss(offset: 170, velocity: 0))
        XCTAssertTrue(motion.shouldDismiss(offset: 40, velocity: 900))
        XCTAssertFalse(motion.shouldDismiss(offset: 20, velocity: 3000))
        XCTAssertFalse(motion.shouldDismiss(offset: 90, velocity: 100))
        XCTAssertFalse(motion.shouldDismiss(offset: 40, velocity: 490))
    }

    func testUpwardReversalCancelsEvenAfterALongPull() {
        let motion = PlayerDismissalPhysics(height: 850)
        XCTAssertFalse(motion.shouldDismiss(offset: 500, velocity: -600))
        XCTAssertFalse(motion.shouldDismiss(offset: 200, velocity: -180))
        XCTAssertTrue(motion.shouldDismiss(offset: 200, velocity: -50))
    }

    func testThresholdAdaptsToScreenSizeWithinComfortableBounds() {
        XCTAssertEqual(PlayerDismissalPhysics(height: 300).threshold, 110)
        XCTAssertEqual(PlayerDismissalPhysics(height: 850).threshold, 153)
        XCTAssertEqual(PlayerDismissalPhysics(height: 1400).threshold, 180)
    }

    func testSpringStartsWhereItIsAndSettles() {
        for damping in [0.45, 0.8, 1] {
            for velocity in [0.0, 12] {
                let spring = PlayerSpring(response: 0.35, damping: damping)
                XCTAssertEqual(spring.remaining(at: 0, velocity: velocity), 1)
                let speed = (spring.remaining(at: 0.00001, velocity: velocity) - 1) / 0.00001
                XCTAssertEqual(speed, velocity, accuracy: 0.02)
                XCTAssertEqual(spring.remaining(at: 1.5, velocity: velocity), 0, accuracy: 0.001)
            }
        }
    }

    func testSpringWithoutBounceNeverPassesItsTarget() {
        let spring = PlayerSpring(response: 0.35, damping: 1)
        var previous = 1.0
        for frame in 1...120 {
            let remaining = spring.remaining(at: Double(frame) / 120)
            XCTAssertGreaterThan(remaining, 0)
            XCTAssertLessThan(remaining, previous)
            previous = remaining
        }
    }

    func testMorphStartsAsTheMiniPlayerAndEndsAsTheFullScreen() {
        XCTAssertEqual(PlayerMorph.row(opening: 0), 1)
        XCTAssertEqual(PlayerMorph.row(opening: 1), 0)
        for part in [
            PlayerMorph.controls(opening:), PlayerMorph.backdrop(opening:), { PlayerMorph.controls(closing: $0) },
            { PlayerMorph.controls(closing: $0, sideways: true) },
            PlayerMorph.backdrop(closing:),
        ] {
            XCTAssertEqual(part(0), 0)
            XCTAssertEqual(part(1), 1)
            for step in 1...50 { XCTAssertGreaterThanOrEqual(part(Double(step) / 50), part(Double(step - 1) / 50)) }
        }
        XCTAssertEqual(PlayerMorph.shade(covering: -0.1), 0)
    }
}
