import XCTest

/// Signs in to a Navidrome server, opens the main screens and saves a screenshot of each to the test
/// results. The server and account come from the `GEVUN_SERVER`, `GEVUN_USERNAME` and
/// `GEVUN_PASSWORD` environment variables (set them as `TEST_RUNNER_GEVUN_…` for `xcodebuild`).
///
/// Every test launches the app afresh and walks to its screen, so one screen failing to load
/// doesn't stop the others from being captured. This class takes them upright;
/// `LandscapeScreenshotTour` repeats them sideways.
class ScreenshotTour: XCTestCase {
    class var orientation: UIDeviceOrientation { .portrait }

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    @MainActor func testLibrary() throws {
        let app = try start()
        snap("01-library", settle: 4)
        try open("albums", in: app)
        try tap(first("album-card", in: app))
        try wait(for: first("play-all", in: app))
        snap("03-album", settle: 4)
    }

    @MainActor func testArtists() throws {
        let app = try start()
        try tap(app.buttons["library.artists"])
        let artist = first("artist-item", in: app)
        try wait(for: artist)
        snap("04-artists", settle: 4)
        try tap(artist)
        // Artist pages load their albums, top songs and biography separately.
        _ = app.staticTexts["Albums"].waitForExistence(timeout: 30)
        snap("05-artist", settle: 6)
    }

    @MainActor func testOtherSections() throws {
        let app = try start()
        try tap(app.buttons["library.playlists"])
        snap("06-playlists", settle: 5)
        app.terminate()
        let relaunched = try start()
        try tap(relaunched.buttons["library.songs"])
        snap("07-songs", settle: 5)
    }

    @MainActor func testPlayer() throws {
        let app = try start()
        try open("albums", in: app)
        try tap(first("album-card", in: app))
        try tap(first("play-all", in: app))
        try tap(first("mini-player", in: app))
        try wait(for: app.buttons["Lyrics"])
        snap("08-player", settle: 4)
        try tap(app.buttons["Lyrics"])
        snap("09-lyrics", settle: 5)
        close(app)
        try tap(app.buttons["Queue"])
        snap("10-queue", settle: 3)
    }

    @MainActor func testSettings() throws {
        let app = try start()
        try tap(app.buttons["Settings"].firstMatch)
        snap("11-settings", settle: 2)
    }

    // MARK: Steps

    /// Launches the app in this class's orientation and signs in if it isn't already.
    @MainActor private func start() throws -> XCUIApplication {
        XCUIDevice.shared.orientation = Self.orientation
        let app = XCUIApplication()
        app.launch()
        let address = app.textFields["Server URL"]
        if address.waitForExistence(timeout: 8) {
            let environment = ProcessInfo.processInfo.environment
            let server = try XCTUnwrap(environment["GEVUN_SERVER"], "Set GEVUN_SERVER to a Navidrome address.")
            try type(server, into: address)
            try tap(app.buttons["Continue"])
            try type(environment["GEVUN_USERNAME"] ?? "demo", into: app.textFields["Username"])
            try tap(app.buttons["Continue"])
            try type(environment["GEVUN_PASSWORD"] ?? "demo", into: app.secureTextFields["Password"])
            try tap(app.buttons["Continue"])
            try tap(app.buttons["Sign in"])
        }
        try wait(for: app.buttons["library.albums"], timeout: 60)
        return app
    }

    @MainActor private func open(_ section: String, in app: XCUIApplication) throws {
        try tap(app.buttons["library.\(section)"])
        try wait(for: first("album-card", in: app))
        snap("02-\(section)", settle: 4)
    }

    /// Closes the sheet on top, with its close button or, failing that, a swipe down.
    @MainActor private func close(_ app: XCUIApplication) {
        let button = app.buttons["Close"].firstMatch
        if button.waitForExistence(timeout: 3) {
            button.tap()
        } else {
            app.swipeDown(velocity: .fast)
        }
        sleep(1)
    }

    @MainActor private func first(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor private func wait(for element: XCUIElement, timeout: TimeInterval = 30) throws {
        guard element.waitForExistence(timeout: timeout) else {
            snap("timed-out", settle: 0)
            throw XCTSkip("Timed out waiting for \(element)")
        }
    }

    @MainActor private func tap(_ element: XCUIElement) throws {
        try wait(for: element)
        element.tap()
    }

    @MainActor private func type(_ text: String, into field: XCUIElement) throws {
        try tap(field)
        field.typeText(text)
    }

    /// Waits for covers and lists to finish loading, then attaches a screenshot named for the device,
    /// orientation and screen, such as `iPad-landscape-03-album`.
    @MainActor private func snap(_ screen: String, settle seconds: UInt32) {
        if seconds > 0 { sleep(seconds) }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "\(device)-\(Self.orientation.isLandscape ? "landscape" : "portrait")-\(screen)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// The same screens with the device held sideways. Only iPad rotates; iPhone stays upright.
final class LandscapeScreenshotTour: ScreenshotTour {
    override class var orientation: UIDeviceOrientation { .landscapeLeft }
}
