import XCTest

/// Phase 3 screens end to end against `MockPanelServer` (127.0.0.1,
/// synthetic account "good"): Home, Movies, movie details, Series, seasons,
/// favorites, global search, Settings and the movie player overlay.
/// Stream URLs on the mock panel don't exist, so the player is expected to
/// show its error/retry state; real playback is covered by the VOD self-test.
final class MoviesSeriesUITests: XCTestCase {
    private var server: MockPanelServer?
    private var port: UInt16 = 0

    override func setUpWithError() throws {
        continueAfterFailure = false
        let server = try MockPanelServer()
        self.server = server
        port = try server.start()
    }

    override func tearDown() {
        server?.stop()
        server = nil
    }

    /// Launches an isolated app and signs in to the mock panel.
    @MainActor
    private func launchSignedIn(store: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        if let store { app.launchArguments += ["--ui-testing-store=\(store)", "--reset-store"] }
        app.launch()
        XCTAssertTrue(app.mainWindow.waitForExistence(timeout: 30))
        let button = app.buttons["onboarding.xtream"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.click()
        let serverField = app.textFields["xtream.server"]
        XCTAssertTrue(serverField.waitForExistence(timeout: 5))
        serverField.click()
        serverField.typeText("http://127.0.0.1:\(port)/xtream")
        app.textFields["xtream.username"].click()
        app.textFields["xtream.username"].typeText("good")
        app.secureTextFields["xtream.password"].click()
        app.secureTextFields["xtream.password"].typeText("synthetic-pass")
        app.buttons["xtream.submit"].click()
        let status = app.staticTexts["xtream.status"]
        let connected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Connected' OR label == 'Connected'"), object: status)
        XCTAssertEqual(XCTWaiter().wait(for: [connected], timeout: 30), .completed)
        app.buttons["xtream.cancel"].click() // "Done"
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// A poster card: buttons labelled "<title>" or "<title>, <year>…".
    @MainActor
    private func card(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).firstMatch
    }

    /// An element whose label or value contains `text` (rows that combine
    /// their children into one accessibility element).
    @MainActor
    private func containing(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }

    @MainActor
    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.mainWindow.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testSidebarHasAllSections() {
        let app = launchSignedIn()
        for id in ["sidebar.home", "sidebar.liveTV", "sidebar.movies", "sidebar.series", "sidebar.continueWatching",
                   "sidebar.favorites", "sidebar.recents", "sidebar.playlists", "sidebar.settings"] {
            XCTAssertTrue(element(app, id).waitForExistence(timeout: 5), id)
        }
        app.openSection("sidebar.home")
        XCTAssertTrue(element(app, "home").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "home.playlists").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "home.continueWatching").exists, "empty shelves are hidden")
        XCTAssertFalse(element(app, "home.liveTV").exists, "no favorite or recent channels yet: nothing invented")

        // Favoriting a channel adds Live TV quick access to Home.
        app.openLiveTV()
        let favorite = app.buttons.matching(identifier: "channel.favorite").firstMatch
        XCTAssertTrue(favorite.waitForExistence(timeout: 10))
        favorite.click()
        app.openSection("sidebar.home")
        XCTAssertTrue(element(app, "home.liveTV").waitForExistence(timeout: 10), "Live TV quick access")
        screenshot(app, "home")
    }

    @MainActor
    func testMoviesGridDetailsFavoriteAndPlayer() {
        let app = launchSignedIn()
        app.openSection("sidebar.movies")
        let grid = element(app, "movies.grid")
        XCTAssertTrue(grid.waitForExistence(timeout: 10))
        XCTAssertTrue(card(app, "Mock Movie 2").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "movies.count").exists)
        screenshot(app, "movies-grid")

        // Search inside Movies.
        let search = app.searchFields["movies.search"].exists ? app.searchFields["movies.search"] : app.textFields["movies.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.click()
        search.typeText("movie 2")
        XCTAssertTrue(card(app, "Mock Movie 2").waitForExistence(timeout: 5))
        let first = NSPredicate(format: "exists == false")
        expectation(for: first, evaluatedWith: card(app, "Mock Movie"))
        waitForExpectations(timeout: 5)
        element(app, "movies.clearSearch").click()

        // Details on demand.
        XCTAssertTrue(card(app, "Mock Movie").waitForExistence(timeout: 5))
        card(app, "Mock Movie").click()
        XCTAssertTrue(element(app, "detail.title").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["A synthetic movie for UI tests."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Mock Director"].exists)
        XCTAssertFalse(element(app, "detail.resume").exists, "no saved position: no Resume")
        screenshot(app, "movie-details")

        // Favorite it; it shows in Favorites under Movies.
        element(app, "detail.favorite").click()
        app.openSection("sidebar.favorites")
        XCTAssertTrue(element(app, "favorites.item").waitForExistence(timeout: 5))
        XCTAssertTrue(card(app, "Mock Movie").exists)
        // Filter segments (a segmented picker: radio buttons).
        let liveSegment = app.radioButtons["Live TV"]
        XCTAssertTrue(liveSegment.waitForExistence(timeout: 5))
        liveSegment.click()
        XCTAssertFalse(element(app, "favorites.item").waitForExistence(timeout: 2), "no favorite channels")
        app.radioButtons["Movies"].click()
        XCTAssertTrue(element(app, "favorites.item").waitForExistence(timeout: 5))

        // Play: the overlay player opens with VOD controls, then fails
        // cleanly (the mock stream doesn't exist) and can be closed.
        element(app, "favorites.item").click()
        XCTAssertTrue(element(app, "detail.play").waitForExistence(timeout: 10))
        element(app, "detail.play").click()
        XCTAssertTrue(element(app, "vod.player").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "vod.title").exists)
        XCTAssertTrue(element(app, "vod.retry").waitForExistence(timeout: 45) || element(app, "vod.message").exists)
        screenshot(app, "movie-player-error")
        app.typeKey(.escape, modifierFlags: [])
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element(app, "vod.player"))
        XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 10), .completed, "Esc closes the player")
        XCTAssertTrue(element(app, "detail.title").waitForExistence(timeout: 10), "back to the details")

        // Recently Watched lists the movie.
        app.openSection("sidebar.recents")
        XCTAssertTrue(element(app, "recents.row").waitForExistence(timeout: 5))
    }

    @MainActor
    func testSeriesSeasonsAndEpisodes() {
        let app = launchSignedIn()
        app.openSection("sidebar.series")
        XCTAssertTrue(card(app, "Mock Show").waitForExistence(timeout: 10))
        card(app, "Mock Show").click()
        XCTAssertTrue(element(app, "detail.playSeries").waitForExistence(timeout: 10))
        XCTAssertTrue(containing(app, "Mock Pilot").waitForExistence(timeout: 10))
        // Episodes are lazy rows under a tall backdrop: bring them on screen.
        containing(app, "Mock Pilot").scroll(byDeltaX: 0, deltaY: -400)
        XCTAssertTrue(containing(app, "Mock Second").waitForExistence(timeout: 5))
        screenshot(app, "series-details")
        XCTAssertTrue(element(app, "detail.seasonPicker").exists)
        // Season chips: switching shows only that season's episodes.
        let seasonTwo = app.buttons["Season 2"]
        XCTAssertTrue(seasonTwo.waitForExistence(timeout: 5))
        seasonTwo.click()
        XCTAssertTrue(containing(app, "Mock Season Two").waitForExistence(timeout: 5))
        XCTAssertFalse(containing(app, "Mock Pilot").exists)
        app.buttons["Season 1"].click()
        XCTAssertTrue(containing(app, "Mock Pilot").waitForExistence(timeout: 5))
    }

    @MainActor
    func testGlobalSearchGroupsResults() {
        let app = launchSignedIn()
        app.typeKey("f", modifierFlags: .command)
        let field = app.textFields["search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("mock")
        XCTAssertTrue(element(app, "search.group.movies").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "search.group.series").exists)
        XCTAssertTrue(element(app, "search.group.categories").exists)
        screenshot(app, "global-search")
        field.typeKey("a", modifierFlags: .command)
        field.typeText("xtream sports")
        XCTAssertTrue(element(app, "search.group.channels").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "search.group.movies").waitForExistence(timeout: 1))
    }

    @MainActor
    func testSettingsInlineAndShortcutsDontFireWhileTyping() {
        let app = launchSignedIn()
        app.openSection("sidebar.settings")
        XCTAssertTrue(element(app, "settings").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "settings.startup").waitForExistence(timeout: 5))
        screenshot(app, "settings-general")
        // The inline tabs are a visible segmented control.
        app.radioButtons["Appearance"].click()
        XCTAssertTrue(element(app, "settings.appearance").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "settings.posterSize").exists)
        XCTAssertTrue(element(app, "settings.reduceMotion").exists)
        // Typing "f" and "m" in a search field must not toggle fullscreen or mute.
        app.openSection("sidebar.movies")
        let search = app.searchFields["movies.search"].exists ? app.searchFields["movies.search"] : app.textFields["movies.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.click()
        search.typeText("fm ")
        XCTAssertEqual(search.value as? String, "fm ")
        XCTAssertFalse(app.mainWindow.frame.equalTo(NSScreen.main?.frame ?? .zero), "no fullscreen while typing")
    }
}
