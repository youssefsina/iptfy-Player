import XCTest

/// Xtream Codes login end to end against `MockPanelServer` (127.0.0.1,
/// synthetic accounts "good", "expired", "slow"). No real provider.
final class XtreamUITests: XCTestCase {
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

    @MainActor
    private func launch(store: String? = nil, reset: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        if let store { app.launchArguments.append("--ui-testing-store=\(store)") }
        if reset { app.launchArguments.append("--reset-store") }
        app.launch()
        XCTAssertTrue(app.mainWindow.waitForExistence(timeout: 30))
        return app
    }

    /// Opens the login sheet from onboarding and fills it in.
    @MainActor
    private func fillLogin(_ app: XCUIApplication, user: String, password: String = "synthetic-pass", name: String? = nil) {
        let button = app.buttons["onboarding.xtream"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.click()
        let server = app.textFields["xtream.server"]
        XCTAssertTrue(server.waitForExistence(timeout: 5))
        if let name {
            app.textFields["xtream.name"].click()
            app.textFields["xtream.name"].typeText(name)
        }
        server.click()
        server.typeText("http://127.0.0.1:\(port)/xtream")
        app.textFields["xtream.username"].click()
        app.textFields["xtream.username"].typeText(user)
        app.secureTextFields["xtream.password"].click()
        app.secureTextFields["xtream.password"].typeText(password)
    }

    @MainActor
    private func text(of element: XCUIElement) -> String { element.value as? String ?? element.label }

    @MainActor
    private func waitForStatus(_ app: XCUIApplication, _ title: String, timeout: TimeInterval = 30) -> Bool {
        let status = app.staticTexts["xtream.status"]
        let predicate = NSPredicate(format: "value == %@ OR label == %@", title, title)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: status)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor
    func testOnboardingOffersThreeMethods() {
        let app = launch()
        XCTAssertTrue(app.buttons["onboarding.xtream"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["onboarding.importURL"].exists)
        XCTAssertTrue(app.buttons["onboarding.importFile"].exists)
    }

    @MainActor
    func testLoginFormValidationAndPasswordToggle() {
        let app = launch()
        fillLogin(app, user: "good")
        // HTTP server: warned, not blocked.
        XCTAssertTrue(app.descendants(matching: .any)["xtream.httpWarning"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["xtream.submit"].isEnabled)

        // Hidden by default; the toggle reveals and hides it again.
        XCTAssertTrue(app.secureTextFields["xtream.password"].exists)
        XCTAssertFalse(app.textFields["xtream.passwordVisible"].exists)
        app.buttons["xtream.togglePassword"].click()
        XCTAssertTrue(app.textFields["xtream.passwordVisible"].waitForExistence(timeout: 5))
        XCTAssertEqual(text(of: app.textFields["xtream.passwordVisible"]), "synthetic-pass")
        app.buttons["xtream.togglePassword"].click()
        XCTAssertTrue(app.secureTextFields["xtream.password"].waitForExistence(timeout: 5))

        // Clearing the server disables submission.
        app.textFields["xtream.server"].doubleClick()
        app.textFields["xtream.server"].typeKey("a", modifierFlags: .command)
        app.textFields["xtream.server"].typeKey(.delete, modifierFlags: [])
        XCTAssertFalse(app.buttons["xtream.submit"].isEnabled)
        app.buttons["xtream.cancel"].click()
        XCTAssertTrue(app.buttons["onboarding.xtream"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testWrongCredentialsShowAuthenticationError() {
        let app = launch()
        fillLogin(app, user: "nobody")
        app.buttons["xtream.submit"].click()
        XCTAssertTrue(waitForStatus(app, "Authentication failed"))
        let detail = text(of: app.staticTexts["xtream.statusDetail"])
        XCTAssertFalse(detail.contains("synthetic-pass"))
        XCTAssertFalse(detail.contains("127.0.0.1"))
        attachScreenshot(app, "xtream-auth-failed")
        app.buttons["xtream.cancel"].click()
        XCTAssertTrue(app.buttons["onboarding.xtream"].waitForExistence(timeout: 5), "nothing was added")
    }

    @MainActor
    func testExpiredAccountIsReportedAsExpired() {
        let app = launch()
        fillLogin(app, user: "expired")
        app.buttons["xtream.test"].click()
        XCTAssertTrue(waitForStatus(app, "Account expired"))
    }

    @MainActor
    func testSuccessfulLoginSyncsShowsAccountAndPersists() {
        var app = launch(store: "xtream-restart", reset: true)
        fillLogin(app, user: "good", name: "Mock Provider")
        app.buttons["xtream.submit"].click()
        XCTAssertTrue(waitForStatus(app, "Connected"))
        XCTAssertTrue(text(of: app.staticTexts["xtream.statusDetail"]).contains("3 live channels"))
        attachScreenshot(app, "xtream-connected")
        app.buttons["xtream.cancel"].click() // "Done"

        // Live TV: Xtream channels in the provider's categories.
        app.openLiveTV()
        let categories = app.liveCategories
        XCTAssertTrue(categories.staticTexts["Mock Sports"].waitForExistence(timeout: 10))
        categories.staticTexts["Mock Sports"].click()
        XCTAssertTrue(app.staticTexts["Xtream Sports"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Xtream News One"].waitForExistence(timeout: 1))
        categories.staticTexts["All Channels"].click()
        XCTAssertTrue(app.staticTexts["Xtream News Two"].waitForExistence(timeout: 5))

        // Playlists screen: kind badge and account details.
        app.openSection("sidebar.playlists")
        XCTAssertTrue(app.descendants(matching: .any)["account.details"].waitForExistence(timeout: 5))
        XCTAssertEqual(text(of: app.staticTexts["account.statusBadge"]), "Active")
        // Matched by content: the row's own identifier replaces its children's.
        XCTAssertTrue(app.staticTexts["3 channels · 2 groups · 2 movies · 1 series"].exists)
        XCTAssertTrue(app.staticTexts["Up to 2"].exists || app.staticTexts["0 of 2 in use"].exists)
        attachScreenshot(app, "xtream-account-details")
        app.terminate()

        // Restart: library and account snapshot are still there.
        app = launch(store: "xtream-restart")
        XCTAssertFalse(app.buttons["onboarding.xtream"].waitForExistence(timeout: 3))
        app.openSection("sidebar.playlists")
        XCTAssertTrue(app.descendants(matching: .any)["account.details"].waitForExistence(timeout: 10))
        XCTAssertEqual(text(of: app.staticTexts["account.statusBadge"]), "Active")
        app.terminate()
    }

    @MainActor
    func testSyncProgressCanBeCancelled() {
        let app = launch()
        fillLogin(app, user: "slow")
        app.buttons["xtream.submit"].click()
        // Signing in, then waiting on the (slow) channel list.
        let stop = app.buttons["xtream.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 15))
        XCTAssertTrue(waitForStatus(app, "Synchronizing…", timeout: 10) || waitForStatus(app, "Signing in…", timeout: 1))
        stop.click()
        XCTAssertTrue(waitForStatus(app, "Cancelled", timeout: 10))
        XCTAssertTrue(app.buttons["xtream.submit"].isEnabled, "can try again")
        app.buttons["xtream.cancel"].click()
        XCTAssertTrue(app.buttons["onboarding.xtream"].waitForExistence(timeout: 10), "half-added account removed")
    }

    /// A provider's M3U link (get.php with username/password) pasted in the
    /// M3U form is imported through the Xtream API.
    @MainActor
    func testXtreamStyleM3ULinkImportsViaAPI() {
        let app = launch()
        app.buttons["onboarding.importURL"].firstMatch.click()
        let url = app.textFields["editor.url"]
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        url.click()
        url.typeText("http://127.0.0.1:\(port)/xtream/get.php?username=good&password=synthetic-pass&type=m3u_plus&output=ts")
        let toggle = app.descendants(matching: .any)["editor.useXtream"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual("\(toggle.value ?? "")", "1", "on by default")
        app.buttons["editor.submit"].click()
        let summary = app.staticTexts["import.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 30))
        XCTAssertTrue(text(of: summary).contains("3 live channels"), text(of: summary))
        attachScreenshot(app, "xtream-link-imported")
        app.buttons["editor.done"].click()
        app.openLiveTV()
        XCTAssertTrue(app.liveCategories.staticTexts["Mock Sports"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func attachScreenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.mainWindow.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
