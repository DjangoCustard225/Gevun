import XCTest
@testable import GevunCore

final class PageColorTests: XCTestCase {
    /// Apple Music's photo colours, and its pages' colours as measured on an iPhone.
    func testPagesMatchAppleMusic() throws {
        let pages: [(photo: String, page: (Int, Int, Int))] = [
            ("2c2622", (44, 38, 34)), ("4c494a", (76, 73, 74)), ("131313", (19, 19, 19)), ("674c3a", (103, 76, 58)),
            ("efebf2", (101, 98, 105)), ("e1e4ea", (98, 100, 105)), ("b5b39d", (106, 104, 85)),
        ]
        for (photo, page) in pages {
            let color = try XCTUnwrap(PageColor(hex: photo)).page
            XCTAssertEqual(color.red * 255, Double(page.0), accuracy: 4, photo)
            XCTAssertEqual(color.green * 255, Double(page.1), accuracy: 4, photo)
            XCTAssertEqual(color.blue * 255, Double(page.2), accuracy: 4, photo)
        }
        // A strong blue stays one instead of turning grey.
        let blue = try XCTUnwrap(PageColor(hex: "0090d5")).page
        XCTAssertLessThan(blue.red, 0.1)
        XCTAssertEqual(blue.blue * 255, 172, accuracy: 5)
    }

    func testButtonsAreLight() throws {
        let grey = try XCTUnwrap(PageColor(hex: "d2d4d5"))
        XCTAssertEqual(grey.button, grey)
        let orange = try XCTUnwrap(PageColor(hex: "f08a24")).button
        XCTAssertGreaterThan(orange.red, 0.9)
        XCTAssertGreaterThan(orange.green, 0.65)
        XCTAssertLessThan(orange.blue, orange.green)
    }

    func testHexColors() {
        XCTAssertEqual(PageColor(hex: "ff0000"), PageColor(red: 1, green: 0, blue: 0))
        for text in ["", "fff", "gg0000", "ff00000"] { XCTAssertNil(PageColor(hex: text), text) }
    }
}
