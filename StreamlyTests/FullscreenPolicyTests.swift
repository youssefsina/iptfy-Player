import Testing
@testable import Streamly

@Suite("Full screen policy")
struct FullscreenPolicyTests {
    private func state(live: Bool = true, vod: Bool = false, liveFS: Bool = false, windowFS: Bool = false,
                       transitioning: Bool = false, owns: Bool = false) -> FullscreenPolicy.State {
        .init(liveSection: live, vodActive: vod, liveFullscreen: liveFS, windowFullscreen: windowFS,
              transitioning: transitioning, ownsWindowFullscreen: owns)
    }

    @Test func entersLiveAndWindowFromAWindow() {
        #expect(FullscreenPolicy.request(state()) == .enterLive(toggleWindow: true))
    }

    @Test func leavesTheWindowItEntered() {
        #expect(FullscreenPolicy.request(state(liveFS: true, windowFS: true, owns: true)) == .exitLive(toggleWindow: true))
    }

    @Test func keepsAnAppThatWasAlreadyFullScreen() {
        #expect(FullscreenPolicy.request(state(windowFS: true)) == .enterLive(toggleWindow: false))
        #expect(FullscreenPolicy.request(state(liveFS: true, windowFS: true, owns: false)) == .exitLive(toggleWindow: false))
    }

    @Test func ignoresRequestsWhileAnimating() {
        #expect(FullscreenPolicy.request(state(transitioning: true)) == .ignore)
        #expect(FullscreenPolicy.request(state(liveFS: true, windowFS: true, transitioning: true, owns: true)) == .ignore)
    }

    @Test func movieAndOtherScreensUseWindowFullScreen() {
        #expect(FullscreenPolicy.request(state(vod: true)) == .toggleWindow)
        #expect(FullscreenPolicy.request(state(live: false)) == .toggleWindow)
    }

    @Test func leavingLiveFromAnotherScreenStillExits() {
        #expect(FullscreenPolicy.request(state(live: false, liveFS: true, windowFS: true, owns: true)) == .exitLive(toggleWindow: true))
    }

    @Test func windowExitAlwaysEndsLiveFullScreen() {
        #expect(FullscreenPolicy.windowDidExit(liveFullscreen: true))
        #expect(!FullscreenPolicy.windowDidExit(liveFullscreen: false))
    }
}
