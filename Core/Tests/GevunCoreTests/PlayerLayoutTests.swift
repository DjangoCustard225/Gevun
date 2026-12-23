import XCTest
@testable import GevunCore

final class PlayerLayoutTests: XCTestCase {
    private func layout(
        _ width: CGFloat, _ height: CGFloat, top: CGFloat = 0, left: CGFloat = 0, right: CGFloat = 0,
        fold: CGRect? = nil
    ) -> PlayerLayout.Panes? {
        PlayerLayout(
            safeArea: CGRect(x: left, y: top, width: width - left - right, height: height - top), fold: fold
        ).panes
    }

    func testTallScreensUseOneColumn() {
        XCTAssertNil(layout(402, 874))
        XCTAssertNil(layout(834, 1194))
        XCTAssertNil(layout(669, 951))
        // A narrow window beside another app.
        XCTAssertNil(layout(400, 330))
    }

    func testWideScreensUseTwoEqualPanesInsideUnevenMargins() throws {
        let panes = try XCTUnwrap(layout(951, 669, left: 60, right: 10))
        XCTAssertEqual(panes.content.width, panes.controls.width)
        XCTAssertGreaterThanOrEqual(panes.content.minX, 60)
        XCTAssertLessThanOrEqual(panes.controls.maxX, 941)
        XCTAssertGreaterThan(panes.controls.minX, panes.content.maxX)
        XCTAssertNotNil(layout(874, 402))
        XCTAssertNotNil(layout(1194, 834))
    }

    func testPanesStayClearOfTheFold() throws {
        let book = CGRect(x: 465, y: 0, width: 21, height: 669)
        let open = try XCTUnwrap(layout(951, 669, fold: book))
        XCTAssertLessThan(open.content.maxX, book.minX)
        XCTAssertGreaterThan(open.controls.minX, book.maxX)
        // Tall, but folded on a table: artwork stands up and the controls lie flat.
        let table = CGRect(x: 0, y: 465, width: 669, height: 21)
        let tent = try XCTUnwrap(layout(669, 951, top: 50, fold: table))
        XCTAssertLessThan(tent.content.maxY, table.minY)
        XCTAssertGreaterThan(tent.controls.minY, table.maxY)
        XCTAssertGreaterThanOrEqual(tent.content.minY, 50)
        // A fold can be reported as a line.
        XCTAssertNotNil(layout(669, 951, fold: CGRect(x: 0, y: 475, width: 669, height: 0)))
    }

    func testFoldOutsideASplitViewWindowIsIgnored() {
        XCTAssertNil(layout(460, 669, fold: CGRect(x: 460, y: 0, width: 21, height: 669)))
        // Too little room on one side for controls.
        XCTAssertNil(layout(500, 800, fold: CGRect(x: 400, y: 0, width: 21, height: 800)))
    }
}
