import Foundation
import Security
import Testing
@testable import Streamly

/// Guards the app's security configuration (tests are hosted in Streamly.app).
struct AppConfigurationTests {
    @Test func atsAllowsHTTPPlaylistsWithoutOtherExceptions() throws {
        let ats = try #require(Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any])
        #expect(ats["NSAllowsArbitraryLoads"] as? Bool == true)
        // Only the single, documented exception: no per-domain TLS downgrades.
        #expect(Set(ats.keys) == ["NSAllowsArbitraryLoads"])
    }

    @Test func sandboxEntitlementsAreNarrow() throws {
        let task = try #require(SecTaskCreateFromSelf(nil))
        func value(_ key: String) -> Bool {
            SecTaskCopyValueForEntitlement(task, key as CFString, nil) as? Bool == true
        }
        #expect(value("com.apple.security.app-sandbox"))
        #expect(value("com.apple.security.network.client"))
        #expect(value("com.apple.security.files.user-selected.read-only"))
        #expect(value("com.apple.security.files.bookmarks.app-scope"))
        #expect(!value("com.apple.security.files.user-selected.read-write"))
        #expect(!value("com.apple.security.network.server"))
    }

    @MainActor
    @Test func httpURLsAreAcceptedWithAWarning() {
        let library = LibraryHarness().library
        let editor = PlaylistEditorViewModel(library: library, mode: .add)
        editor.urlText = "http://provider.example.com:8080/get.php?username=u&password=p&type=m3u_plus"
        #expect(editor.canSubmit)
        #expect(editor.urlIsInsecureWarning)
        #expect(editor.urlMessage?.contains("isn't encrypted") == true)
        #expect(editor.urlMessage?.contains("password") == false)
    }
}
