import Foundation

/// Command-line switches used for development and automated verification.
///
/// `--playback-self-test`: auto-plays the first test stream and prints a
/// PASS/FAIL line to stdout once video frames and audio buffers are flowing.
/// `--playlist-self-test`: imports a synthetic playlist of public test
/// streams (in memory), plays channel 1, switches to channel 2 and prints
/// `STREAMLY_PLAYLIST_SELFTEST PASS/FAIL`.
/// `--exit-after-self-test`: quits the app after the self-test finishes.
/// `--ui-testing`: isolated in-memory store + in-memory secrets, no logo
/// network requests. Combine with `--ui-testing-store <name>` for an
/// on-disk store (restart tests) and `--reset-store` to start empty.
/// Environment `STREAMLY_SEED_M3U`: M3U text imported at launch (UI tests).
enum LaunchOptions {
    private static var arguments: [String] { ProcessInfo.processInfo.arguments }

    static var playbackSelfTest: Bool { arguments.contains("--playback-self-test") }
    static var playlistSelfTest: Bool { arguments.contains("--playlist-self-test") }
    static var exitAfterSelfTest: Bool { arguments.contains("--exit-after-self-test") }
    static var uiTesting: Bool { arguments.contains("--ui-testing") }
    static var resetStore: Bool { arguments.contains("--reset-store") }

    /// Self-tests and UI tests never touch the user's library or Keychain.
    static var isolatedEnvironment: Bool { uiTesting || playlistSelfTest }

    static var uiTestingStoreName: String? { value(after: "--ui-testing-store") }

    static var seedPlaylistText: String? {
        guard uiTesting else { return nil }
        return ProcessInfo.processInfo.environment["STREAMLY_SEED_M3U"]
    }

    private static func value(after flag: String) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        let value = arguments[index + 1]
        // Only simple names: this becomes a file name.
        guard value.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil else { return nil }
        return value
    }
}
