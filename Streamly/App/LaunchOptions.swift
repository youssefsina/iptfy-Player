import Foundation
import CoreGraphics

/// Command-line switches used for development and automated verification.
///
/// `--playback-self-test`: auto-plays the first test stream and prints a
/// PASS/FAIL line to stdout once video frames and audio buffers are flowing.
/// `--playlist-self-test`: imports a synthetic playlist of public test
/// streams (in memory), plays channel 1, switches to channel 2 and prints
/// `STREAMLY_PLAYLIST_SELFTEST PASS/FAIL`.
/// `--exit-after-self-test`: quits the app after the self-test finishes.
/// `--ui-testing`: isolated in-memory store + in-memory secrets, no logo
/// network requests. Combine with `--ui-testing-store=<name>` for an
/// on-disk store (restart tests) and `--reset-store` to start empty.
///
/// Values are passed as `--flag=value` (one token) on purpose: AppKit treats
/// a bare launch argument such as `restart` as a file to open, and a SwiftUI
/// app launched "to open a file" doesn't create its default window.
/// Environment `STREAMLY_SEED_M3U`: M3U text imported at launch (UI tests).
enum LaunchOptions {
    private static var arguments: [String] { ProcessInfo.processInfo.arguments }
    /// Test-only switches (self-tests, UI testing) exist in Debug builds only.
    /// Release keeps just the hidden, read-only maintenance switches
    /// `--launch-probe` and `--provider-check`.
    private static var testArguments: [String] {
        #if DEBUG
        arguments
        #else
        []
        #endif
    }

    static var playbackSelfTest: Bool { testArguments.contains("--playback-self-test") }
    static var playlistSelfTest: Bool { testArguments.contains("--playlist-self-test") }
    /// `--xtream-self-test=<port>`: Xtream sign-in → sync → play against the
    /// local mock panel (scripts/http-integration/server.py) on 127.0.0.1.
    static var xtreamSelfTestPort: Int? {
        value(of: "--xtream-self-test").flatMap(Int.init).flatMap { (1...65535).contains($0) ? $0 : nil }
    }
    static var exitAfterSelfTest: Bool { testArguments.contains("--exit-after-self-test") }
    static var uiTesting: Bool { testArguments.contains("--ui-testing") }
    static var resetStore: Bool { testArguments.contains("--reset-store") }

    /// Self-tests and UI tests never touch the user's library or Keychain.
    /// `--vod-self-test=<port>`: movies & series end to end (sign-in → sync →
    /// movie playback, seek, resume persistence → episode → next episode)
    /// against the local mock panel on 127.0.0.1.
    static var vodSelfTestPort: Int? {
        value(of: "--vod-self-test").flatMap(Int.init).flatMap { (1...65535).contains($0) ? $0 : nil }
    }

    /// `--showcase` (Debug builds): isolated in-memory library filled with the
    /// synthetic showcase account (ShowcaseCatalog), locally rendered artwork
    /// and a still-frame player. For design work, screenshots and UI tests.
    static var showcase: Bool {
        #if DEBUG
        arguments.contains("--showcase") || showcaseTour != nil
        #else
        false
        #endif
    }
    /// `--showcase-tour=<quick|full|WxH>`: showcase + capture every screen
    /// (ShowcaseTour), printed as base64 PNG lines on stdout.
    static var showcaseTour: String? { value(of: "--showcase-tour") }
    /// `--showcase-empty`: showcase environment without seeding (onboarding).
    static var showcaseEmpty: Bool { arguments.contains("--showcase-empty") }
    /// `--window-size=<W>x<H>` (isolated environments only): initial window frame in points.
    static var windowSize: CGSize? {
        guard isolatedEnvironment, let text = value(of: "--window-size") else { return nil }
        return parseSize(text)
    }

    /// "1280x780" → 1280×780 points; nil for malformed or implausible sizes.
    static func parseSize(_ text: String) -> CGSize? {
        let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, (600...4000).contains(parts[0]), (400...3000).contains(parts[1]) else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }
    /// `--appearance=<dark|light|system>` (isolated environments only).
    static var appearance: String? { isolatedEnvironment ? value(of: "--appearance") : nil }

    /// The app is only the host of the unit-test bundle (`xcodebuild test`):
    /// it must stay in the background and never touch the user's library,
    /// Keychain or provider.
    static var hostingUnitTests: Bool {
        !uiTesting && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
    /// `--launch-probe`: start hidden with an isolated store, print
    /// STREAMLY_LAUNCH_OK and quit. Verifies a build launches (signing,
    /// embedded VLCKit) without showing anything or touching user data.
    static var launchProbe: Bool { arguments.contains("--launch-probe") }
    /// `--provider-check`: hidden, read-only real-provider check (ProviderCheck).
    static var providerCheck: Bool { arguments.contains("--provider-check") }
    /// No window, no Dock icon, no activation.
    static var runsHidden: Bool { hostingUnitTests || launchProbe || providerCheck }
    static var isolatedEnvironment: Bool { launchProbe || providerCheck || hostingUnitTests || uiTesting || playlistSelfTest || xtreamSelfTestPort != nil || vodSelfTestPort != nil || showcase }

    static var uiTestingStoreName: String? { value(of: "--ui-testing-store") }

    static var seedPlaylistText: String? {
        guard uiTesting else { return nil }
        return ProcessInfo.processInfo.environment["STREAMLY_SEED_M3U"]
    }

    private static func value(of flag: String) -> String? {
        let prefix = flag + "="
        guard let argument = testArguments.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        let value = String(argument.dropFirst(prefix.count))
        // Only simple names: this becomes a file name.
        guard value.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil else { return nil }
        return value
    }
}
