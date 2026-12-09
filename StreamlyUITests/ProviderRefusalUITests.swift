import XCTest

/// End to end through the real app: a provider that refuses the M3U download
/// with HTTP 884 while its Xtream API reports an active account. The test
/// hosts a local mock panel (MockPanelServer) with synthetic data only; the
/// app reaches it over real HTTP on 127.0.0.1.
final class ProviderRefusalUITests: XCTestCase {
    private var server: MockPanelServer?

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDown() {
        server?.stop()
        server = nil
    }

    private func startMockPanel() throws -> UInt16 {
        let server = try MockPanelServer()
        self.server = server
        return try server.start()
    }

    @MainActor
    private func addPlaylist(_ address: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        XCTAssertTrue(app.mainWindow.waitForExistence(timeout: 30))
        app.buttons["onboarding.importURL"].firstMatch.click()
        let url = app.textFields["editor.url"]
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        url.click()
        url.typeText(address)
        // These tests cover the plain M3U download path: turn the API off.
        let useXtream = app.descendants(matching: .any)["editor.useXtream"]
        XCTAssertTrue(useXtream.waitForExistence(timeout: 5), "Xtream-style link detected")
        if "\(useXtream.value ?? "")" == "1" { useXtream.click() }
        XCTAssertEqual("\(useXtream.value ?? "")", "0")
        app.buttons["editor.submit"].click()
        return app
    }

    /// The same URL shape as a provider's M3U Plus link (http, custom port,
    /// no extension, credentials in the query), served by the mock panel.
    @MainActor
    func testExtensionlessHTTPPlaylistImportsOverTheNetwork() throws {
        let port = try startMockPanel()
        let app = addPlaylist("http://127.0.0.1:\(port)/ok/get.php?username=synthetic-user&password=synthetic-pass&type=m3u_plus&output=ts")
        let summary = app.staticTexts["import.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 30))
        let text = summary.value as? String ?? summary.label
        XCTAssertTrue(text.contains("3 channels"), text)
        app.buttons["editor.done"].click()
        app.openLiveTV()
        XCTAssertTrue(app.staticTexts["الجزيرة مباشر"].firstMatch.waitForExistence(timeout: 10)
            || app.outlines.staticTexts["الجزيرة مباشر"].firstMatch.waitForExistence(timeout: 5)
            || app.descendants(matching: .any)["playlist.row"].firstMatch.exists)
    }

    @MainActor
    func testRefusedPlaylistExplainsTheProblemAndOffersAConnectionTest() throws {
        let port = try startMockPanel()
        let app = addPlaylist("http://127.0.0.1:\(port)/refused/get.php?username=synthetic-user&password=synthetic-pass&type=m3u_plus&output=ts")

        // Actionable message, not a generic failure; never the credentials.
        let error = app.staticTexts["import.error"]
        XCTAssertTrue(error.waitForExistence(timeout: 30))
        let message = error.value as? String ?? error.label
        XCTAssertTrue(message.contains("HTTP 884"), message)
        XCTAssertTrue(message.contains("isn't a standard HTTP status"), message)
        XCTAssertFalse(message.contains("synthetic-pass"))
        XCTAssertTrue(app.buttons["editor.retry"].exists)
        XCTAssertTrue(app.buttons["editor.editSource"].exists)
        XCTAssertTrue(app.buttons["editor.close"].exists)

        // Sanitized technical details.
        app.disclosureTriangles["diagnostics.disclosure"].click()
        let report = app.staticTexts["diagnostics.report"]
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        let details = report.value as? String ?? report.label
        XCTAssertTrue(details.contains("HTTP status: 884 (non-standard"), details)
        XCTAssertTrue(details.contains("Error Playlist download disabled for •••"), details)
        XCTAssertFalse(details.contains("synthetic-user"))
        XCTAssertFalse(details.contains("synthetic-pass"))
        attachScreenshot(app, named: "Import failed with HTTP 884")

        // Connection test: the account is active, the refusal is the provider's.
        app.buttons["editor.testConnection"].click()
        let conclusion = app.staticTexts["connectionTest.conclusion"]
        XCTAssertTrue(conclusion.waitForExistence(timeout: 30))
        let verdict = conclusion.value as? String ?? conclusion.label
        XCTAssertTrue(verdict.contains("account is active"), verdict)
        XCTAssertTrue(verdict.contains("provider's side"), verdict)
        XCTAssertFalse(verdict.contains("synthetic-pass"))
        attachScreenshot(app, named: "Connection test")
        app.buttons["connectionTest.done"].click()

        // Closing removes the never-imported playlist: no broken record left.
        app.buttons["editor.close"].click()
        XCTAssertTrue(app.buttons["onboarding.importURL"].waitForExistence(timeout: 10))
    }

    /// Synthetic data only, so screenshots are safe to keep in reports.
    @MainActor
    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.mainWindow.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
