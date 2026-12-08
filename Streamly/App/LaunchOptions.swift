import Foundation

/// Command-line switches used for development and automated verification.
///
/// `--playback-self-test`: auto-plays the first test stream and prints a
/// PASS/FAIL line to stdout once video frames and audio buffers are flowing.
/// `--exit-after-self-test`: quits the app after the self-test finishes.
enum LaunchOptions {
    static var playbackSelfTest: Bool {
        ProcessInfo.processInfo.arguments.contains("--playback-self-test")
    }

    static var exitAfterSelfTest: Bool {
        ProcessInfo.processInfo.arguments.contains("--exit-after-self-test")
    }
}
