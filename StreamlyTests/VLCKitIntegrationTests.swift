import Foundation
import Testing
import VLCKit
@testable import Streamly

@MainActor
struct VLCKitIntegrationTests {
    @Test func libVLCLoadsAndReportsVersion() {
        let version = VLCLibrary.shared().version
        #expect(version.hasPrefix("3."))
    }

    @Test func engineInitializesIdleWithVideoView() {
        let engine = VLCPlaybackEngine()
        #expect(engine.state == .idle)
        #expect(engine.videoView is VLCVideoView)
    }

    @Test func testStreamCatalogUsesHTTPS() {
        #expect(!TestStream.catalog.isEmpty)
        #expect(TestStream.catalog.allSatisfy { $0.url.scheme == "https" })
    }
}
