import XCTest

/// UI tests run the app with `--ui-testing`: an isolated store and in-memory
/// secrets (never the user's library or Keychain), no logo downloads.
final class PlaylistUITests: XCTestCase {
    /// Stream URLs use the reserved `.invalid` TLD: nothing real is contacted.
    static let fixture = """
    #EXTM3U
    #EXTINF:-1 tvg-id="news.one" tvg-chno="101" group-title="News",News One HD
    http://stream.example.invalid/live/u/p/1001.ts
    #EXTINF:-1 tvg-id="sport.one" tvg-chno="201" group-title="Sports",Sport One
    http://stream.example.invalid/live/u/p/2001.ts
    #EXTINF:-1 tvg-id="aljazeera" group-title="عربي",الجزيرة الإخبارية
    http://stream.example.invalid/live/u/p/3001.ts
    #EXTINF:-1 tvg-id="tf1" group-title="France",TF1 Séries Films
    http://stream.example.invalid/live/u/p/4001.ts
    """

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(seed: Bool, store: String? = nil, reset: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        // One token: a separate bare value would be treated by AppKit as a
        // file to open, and the app would launch without a window.
        if let store { app.launchArguments.append("--ui-testing-store=\(store)") }
        if reset { app.launchArguments.append("--reset-store") }
        if seed { app.launchEnvironment["STREAMLY_SEED_M3U"] = Self.fixture }
        app.launch()
        // The first launch after a rebuild can be slow while macOS scans the
        // freshly signed app (VLCKit is ~420 MB).
        XCTAssertTrue(app.mainWindow.waitForExistence(timeout: 30))
        return app
    }

    @MainActor
    func testOnboardingShownWhenLibraryIsEmpty() throws {
        let app = launch(seed: false)
        XCTAssertTrue(app.buttons["onboarding.importURL"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["onboarding.importFile"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Welcome to iptfy Player"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAddPlaylistValidatesURL() throws {
        let app = launch(seed: false)
        app.buttons["onboarding.importURL"].firstMatch.click()
        let url = app.textFields["editor.url"]
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        url.click()
        url.typeText("provider.example.com/list.m3u")
        app.buttons["editor.submit"].click()
        XCTAssertTrue(app.staticTexts["Include http:// or https:// at the start of the address."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["editor.url"].exists, "sheet stays open on invalid input")
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(app.buttons["onboarding.importURL"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testUnreachableServerShowsErrorAndRetry() throws {
        let app = launch(seed: false)
        app.buttons["onboarding.importURL"].firstMatch.click()
        let url = app.textFields["editor.url"]
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        url.click()
        url.typeText("https://unreachable.example.invalid/get.php?username=u&password=p")
        app.buttons["editor.submit"].click()
        let error = app.staticTexts["import.error"]
        XCTAssertTrue(error.waitForExistence(timeout: 30))
        XCTAssertFalse((error.value as? String ?? error.label).contains("password"))
        XCTAssertTrue(app.buttons["editor.retry"].exists)
        app.buttons["editor.close"].click()
        // A playlist that never imported is removed when the sheet closes.
        XCTAssertTrue(app.buttons["onboarding.importURL"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testCategoryNavigationSearchAndFavorites() throws {
        let app = launch(seed: true)
        app.openLiveTV()
        XCTAssertTrue(app.staticTexts["News One HD"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Sport One"].waitForExistence(timeout: 5))

        // Category.
        app.liveCategories.staticTexts["Sports"].click()
        XCTAssertTrue(app.staticTexts["Sport One"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["News One HD"].waitForExistence(timeout: 1))

        // Search (Arabic, without hamza/ta marbuta) across all channels.
        app.liveCategories.staticTexts["All Channels"].click()
        let search = app.textFields["channels.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.click()
        search.typeText("الاخباريه")
        XCTAssertTrue(app.staticTexts["الجزيرة الإخبارية"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["News One HD"].waitForExistence(timeout: 1))
        app.buttons["channels.clearSearch"].click()
        XCTAssertTrue(app.staticTexts["News One HD"].waitForExistence(timeout: 5))

        // Favorite the first channel, then open Favorites.
        app.buttons.matching(identifier: "channel.favorite").firstMatch.click()
        app.liveCategories.staticTexts["Favorites"].click()
        XCTAssertTrue(app.staticTexts["News One HD"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Sport One"].waitForExistence(timeout: 1))
    }

    @MainActor
    func testSelectingChannelStartsPlaybackAndShowsStatus() throws {
        let app = launch(seed: true)
        app.openLiveTV()
        let channel = app.staticTexts["Sport One"]
        XCTAssertTrue(channel.waitForExistence(timeout: 15))
        channel.click()
        XCTAssertTrue(app.buttons["player.playPause"].waitForExistence(timeout: 5))
        let enabled = NSPredicate(format: "isEnabled == true")
        expectation(for: enabled, evaluatedWith: app.buttons["player.playPause"])
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.buttons["player.next"].isEnabled)
        // The stream host doesn't exist, so the player must surface an error
        // with a retry button instead of hanging.
        XCTAssertTrue(app.buttons["player.retry"].waitForExistence(timeout: 45))
    }

    @MainActor
    func testPlaylistsScreenShowsStatusAndDeletes() throws {
        let app = launch(seed: true)
        app.openLiveTV()
        XCTAssertTrue(app.staticTexts["News One HD"].waitForExistence(timeout: 15))
        app.openSection("sidebar.playlists")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "playlist.row").firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["4 channels"].exists)
        XCTAssertTrue(app.staticTexts["4 groups"].exists)

        app.descendants(matching: .any).matching(identifier: "playlist.row").firstMatch.rightClick()
        app.menuItems["Delete…"].click()
        let confirm = app.buttons["playlists.confirmDelete"].exists ? app.buttons["playlists.confirmDelete"] : app.buttons["Delete"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.click()
        XCTAssertTrue(app.buttons["onboarding.importURL"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testLibraryAndFavoritesPersistAcrossRestart() throws {
        var app = launch(seed: true, store: "restart", reset: true)
        app.openLiveTV()
        XCTAssertTrue(app.staticTexts["TF1 Séries Films"].waitForExistence(timeout: 15))
        app.buttons.matching(identifier: "channel.favorite").element(boundBy: 3).click()
        app.terminate()

        app = launch(seed: false, store: "restart")
        app.openLiveTV()
        XCTAssertTrue(app.staticTexts["TF1 Séries Films"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["onboarding.importURL"].exists)
        app.liveCategories.staticTexts["Favorites"].click()
        XCTAssertTrue(app.staticTexts["TF1 Séries Films"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["News One HD"].waitForExistence(timeout: 1))
        app.terminate()
    }
}
