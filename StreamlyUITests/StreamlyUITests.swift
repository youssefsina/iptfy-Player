import XCTest

final class StreamlyUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchShowsSidebarAndPlayerControls() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launchEnvironment["STREAMLY_SEED_M3U"] = PlaylistUITests.fixture
        app.launch()

        XCTAssertTrue(app.mainWindow.waitForExistence(timeout: 10))
        // Developer test streams are listed in Debug builds.
        XCTAssertTrue(app.staticTexts["Apple BipBop (HLS, fMP4)"].waitForExistence(timeout: 5))
        app.openLiveTV()
        XCTAssertTrue(app.buttons["player.playPause"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["player.playPause"].isEnabled, "Controls are disabled until a stream is selected")
    }
}
