import XCTest

/// Phase 3 navigation: the main sidebar holds sections (Home, Live TV,
/// Movies, Series…); Live TV has its own category column.
extension XCUIApplication {
    var mainSidebar: XCUIElement { outlines["sidebar"] }

    /// The main window. Matched by its SwiftUI identifier because recent
    /// macOS versions expose a SwiftUI WindowGroup window to XCUITest with
    /// the Dialog role, so `windows.firstMatch` never matches.
    var mainWindow: XCUIElement {
        descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'main-AppWindow'")).firstMatch
    }
    var liveCategories: XCUIElement { outlines["live.categories"] }

    /// Selects a main sidebar section by its accessibility identifier
    /// (e.g. "sidebar.liveTV").
    func openSection(_ identifier: String, timeout: TimeInterval = 10) {
        let row = mainSidebar.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "missing sidebar row \(identifier)")
        row.click()
    }

    /// Opens Live TV and waits for its category column.
    func openLiveTV(timeout: TimeInterval = 10) {
        openSection("sidebar.liveTV", timeout: timeout)
        XCTAssertTrue(liveCategories.waitForExistence(timeout: 5))
    }
}
