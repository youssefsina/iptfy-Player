import Foundation

/// Publicly published test streams, intended for player development.
struct TestStream: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let url: URL

    /// Debug builds only (developer sidebar, self-tests); empty in Release.
    static let catalog: [TestStream] = {
        #if DEBUG
        [
        TestStream(
            id: "apple-bipbop",
            name: "Apple BipBop (HLS, fMP4)",
            // Apple's developer example stream (developer.apple.com/streaming/examples).
            url: URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8")!
        ),
        TestStream(
            id: "mux-bbb",
            name: "Big Buck Bunny (HLS, Mux test)",
            // Mux's public test stream; Big Buck Bunny is CC-BY (Blender Foundation).
            url: URL(string: "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8")!
        ),
        ]
        #else
        []
        #endif
    }()
}
