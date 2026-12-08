import XCTest

final class StreamlyUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchShowsSidebarAndPlayerControls() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Apple BipBop (HLS, fMP4)"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["player.playPause"].exists)
        XCTAssertFalse(app.buttons["player.playPause"].isEnabled, "Controls are disabled until a stream is selected")
    }
}
