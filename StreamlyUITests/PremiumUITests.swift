import XCTest

/// Phase 4: redesigned screens, driven by the synthetic showcase library
/// (`--showcase`: in-process Xtream panel on `showcase.invalid`, locally
/// rendered artwork, still-frame engine). No network, no real provider.
final class PremiumUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launchShowcase(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        // Single-token arguments only (see CLAUDE.md).
        app.launchArguments = ["--ui-testing", "--showcase"] + extra
        app.launch()
        XCTAssertTrue(app.mainWindow.waitForExistence(timeout: 30))
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.mainWindow.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testHomeHeroResumesIntoThePlayer() {
        let app = launchShowcase()
        XCTAssertTrue(element(app, "home.hero").waitForExistence(timeout: 20), "hero from the library's own artwork")
        XCTAssertTrue(element(app, "home.continueWatching").exists)
        attach(app, "home")
        let play = element(app, "home.hero.play")
        XCTAssertTrue(play.exists)
        XCTAssertTrue(element(app, "home.hero.details").exists)
        play.click()
        XCTAssertTrue(element(app, "vod.player").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "vod.timeline").waitForExistence(timeout: 10), "VOD shows a timeline")
        XCTAssertTrue(element(app, "vod.title").exists)
        element(app, "vod.back").click()
        XCTAssertTrue(element(app, "home.hero").waitForExistence(timeout: 10), "back to Home")
    }

    /// Entering and leaving full screen keeps the same player (no restart).
    @MainActor
    func testVODFullscreenRoundTripKeepsPlaying() {
        let app = launchShowcase()
        XCTAssertTrue(element(app, "home.hero.play").waitForExistence(timeout: 20))
        element(app, "home.hero.play").click()
        let title = element(app, "vod.title")
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let windowed = app.mainWindow.frame
        let fullscreen = element(app, "vod.fullscreen")
        XCTAssertTrue(fullscreen.waitForExistence(timeout: 5))
        fullscreen.click()
        // A full-screen window is reported as the screen minus the menu-bar strip.
        let screen = NSScreen.main?.frame ?? .zero
        let visible = NSScreen.main?.visibleFrame ?? .zero
        let isFull = NSPredicate { _, _ in
            let frame = app.mainWindow.frame
            return frame.width == screen.width && frame.height >= visible.height && frame.size != windowed.size
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: isFull, object: nil)], timeout: 10), .completed,
                       "window fills the screen: \(app.mainWindow.frame) vs \(screen)")
        XCTAssertTrue(element(app, "vod.player").exists, "same player overlay in full screen")
        // Controls may have faded: move the pointer to bring them back.
        app.mainWindow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).hover()
        XCTAssertTrue(fullscreen.waitForExistence(timeout: 5))
        fullscreen.click()
        let isWindowed = NSPredicate { _, _ in app.mainWindow.frame.size == windowed.size }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: isWindowed, object: nil)], timeout: 10), .completed)
        XCTAssertTrue(element(app, "vod.player").exists)
        XCTAssertEqual(title.label, element(app, "vod.title").label, "still the same title")
    }

    @MainActor
    func testLiveColumnsCollapseAndPlayerHasNoTimeline() {
        let app = launchShowcase()
        app.openLiveTV(timeout: 20)
        let channels = app.descendants(matching: .any).matching(identifier: "channels.search").firstMatch
        XCTAssertTrue(channels.waitForExistence(timeout: 10))

        // Hide and show the category column from the toolbar.
        let toggleCategories = app.buttons["toolbar.toggleCategories"].firstMatch
        XCTAssertTrue(toggleCategories.waitForExistence(timeout: 5))
        toggleCategories.click()
        XCTAssertTrue(app.liveCategories.waitForNonExistence(timeout: 5))
        toggleCategories.click()
        XCTAssertTrue(app.liveCategories.waitForExistence(timeout: 5))

        // Hide and show the channel list.
        let toggleChannels = app.buttons["toolbar.toggleChannels"].firstMatch
        toggleChannels.click()
        XCTAssertTrue(channels.waitForNonExistence(timeout: 5))
        toggleChannels.click()
        XCTAssertTrue(channels.waitForExistence(timeout: 5))

        // Play a channel: live controls, no seeking, diagnostics only on demand.
        let row = element(app, "channels.list").staticTexts["Meridian News"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.click()
        XCTAssertTrue(element(app, "player.playPause").waitForExistence(timeout: 10))
        let status = element(app, "player.status")
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        let playing = NSPredicate { _, _ in ((status.value as? String) ?? status.label).contains("Playing") }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: playing, object: nil)], timeout: 10), .completed,
                       "status: \(status.label) \(String(describing: status.value))")
        XCTAssertFalse(element(app, "vod.timeline").exists, "no timeline for live")
        XCTAssertFalse(element(app, "player.diagnosticsPanel").exists, "statistics hidden by default")
        let info = element(app, "player.diagnostics")
        XCTAssertTrue(info.waitForExistence(timeout: 10))
        info.click()
        XCTAssertTrue(element(app, "player.diagnosticsPanel").waitForExistence(timeout: 5))
        attach(app, "live-diagnostics")
        info.click()
        XCTAssertTrue(element(app, "player.diagnosticsPanel").waitForNonExistence(timeout: 5), "the info button toggles the panel")
    }

    @MainActor
    func testSeriesDetailsHighlightUpNextAndSwitchSeasons() {
        let app = launchShowcase()
        app.openSection("sidebar.series", timeout: 20)
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Harbor Lights")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        card.click()
        let play = element(app, "detail.playSeries")
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertTrue(play.label.contains("S1") && play.label.contains("E3"), "resumes the in-progress episode: \(play.label)")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "CONTINUE")).firstMatch
            .waitForExistence(timeout: 5), "the episode to resume is highlighted")
        XCTAssertTrue(app.buttons["Specials"].exists, "specials are listed as a season")
        app.buttons["Season 2"].click()
        XCTAssertTrue(app.buttons["Season 2"].isSelected || app.buttons["Season 2"].value as? String == "1"
            || element(app, "detail.episodes").exists)
        attach(app, "series-details")
    }

    @MainActor
    func testFavoritesFilterAndHistoryClearNeedsConfirmation() {
        let app = launchShowcase()
        app.openSection("sidebar.favorites", timeout: 20)
        let count = element(app, "favorites.count")
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        func countText() -> String { (count.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? count.label }
        XCTAssertEqual(countText(), "12 favorites")
        let filter = element(app, "favorites.filter")
        filter.radioButtons["Live TV"].click()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in countText() == "5 favorites" }, object: nil)],
                                      timeout: 5), .completed, "Live TV filter: 5 channels")
        filter.radioButtons["Movies"].click()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in countText() == "4 favorites" }, object: nil)],
                                      timeout: 5), .completed)
        XCTAssertTrue(element(app, "favorites.sort").exists)

        app.openSection("sidebar.recents")
        XCTAssertTrue(element(app, "recents.row").waitForExistence(timeout: 10))
        element(app, "recents.clear").click()
        let confirm = element(app, "recents.confirmClear")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "clearing asks first")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element(app, "recents.row").exists, "cancel keeps the history")
    }

    @MainActor
    func testSearchFocusEscapeClearsAndArabicMatches() {
        let app = launchShowcase()
        XCTAssertTrue(element(app, "home.hero").waitForExistence(timeout: 20))
        app.typeKey("f", modifierFlags: .command)
        let field = app.textFields["search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("ليالي")
        XCTAssertTrue(element(app, "search.group.movies").waitForExistence(timeout: 10), "Arabic title matches")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(field.value as? String ?? "", "", "Escape clears the query")
        XCTAssertFalse(element(app, "search.group.movies").exists)
        field.typeText("jardin d hiver")
        XCTAssertTrue(element(app, "search.group.movies").waitForExistence(timeout: 10), "French title matches without accents")
    }

    @MainActor
    func testSettingsAppearanceTabAndPosterSizeToolbar() {
        let app = launchShowcase()
        app.openSection("sidebar.settings", timeout: 20)
        XCTAssertTrue(element(app, "settings.tabs").waitForExistence(timeout: 5))
        for tab in ["General", "Playback", "Appearance", "Storage", "About"] {
            XCTAssertTrue(app.radioButtons[tab].exists, "tab \(tab)")
        }
        app.radioButtons["About"].click()
        XCTAssertTrue(element(app, "settings.engineVersion").waitForExistence(timeout: 5))
        app.radioButtons["Appearance"].click()
        XCTAssertTrue(element(app, "settings.posterSize").waitForExistence(timeout: 5))
        let reduceMotion = element(app, "settings.reduceMotion")
        XCTAssertTrue(reduceMotion.exists)
        reduceMotion.click()
        XCTAssertEqual(reduceMotion.value as? Int, 1)
        reduceMotion.click()

        app.openSection("sidebar.movies")
        let size = element(app, "toolbar.posterSize")
        XCTAssertTrue(size.waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "movies.sort").exists)
        XCTAssertTrue(element(app, "movies.toggleCategories").exists)
    }

    /// Smallest supported test viewport: toolbar items and filters stay reachable.
    @MainActor
    func testCompactWindowKeepsControlsReachable() {
        let app = launchShowcase(["--window-size=960x600"])
        app.openSection("sidebar.movies", timeout: 20)
        for id in ["toolbar.posterSize", "movies.sort", "movies.search", "movies.toggleCategories"] {
            let control = element(app, id)
            XCTAssertTrue(control.waitForExistence(timeout: 10), id)
            XCTAssertTrue(control.isHittable, "\(id) reachable at 960×600")
        }
        app.openSection("sidebar.playlists")
        XCTAssertTrue(element(app, "playlist.row").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "account.refresh").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "account.refresh").isHittable, "account actions visible at narrow widths")
        attach(app, "playlists-compact")
    }

    @MainActor
    func testTVGuideShowsProgrammesDetailsAndWatch() {
        let app = launchShowcase()
        XCTAssertTrue(element(app, "home.hero").waitForExistence(timeout: 20))
        app.openSection("sidebar.guide")
        XCTAssertTrue(element(app, "guide.grid").waitForExistence(timeout: 20), "guide loads from the showcase XMLTV")
        let program = element(app, "guide.program")
        XCTAssertTrue(program.waitForExistence(timeout: 10))
        element(app, "guide.later").click()
        element(app, "guide.now").click()
        program.click()
        XCTAssertTrue(element(app, "guide.detail.title").waitForExistence(timeout: 5), "programme details open")
        element(app, "guide.detail.watch").click()
        XCTAssertTrue(app.buttons["player.playPause"].waitForExistence(timeout: 15), "Watch Channel starts playback")
    }

    @MainActor
    func testOnboardingOffersThreeOptionsWithoutImplyingContent() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--showcase", "--showcase-empty"]
        app.launch()
        XCTAssertTrue(app.mainWindow.waitForExistence(timeout: 30))
        for id in ["onboarding.xtream", "onboarding.importURL", "onboarding.importFile"] {
            XCTAssertTrue(element(app, id).waitForExistence(timeout: 10), id)
        }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@",
                                                           "doesn't include any channels", "doesn't include any channels"))
            .firstMatch.exists)
    }
}
