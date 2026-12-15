import AppKit
import SwiftData

/// `--provider-check`: one hidden, read-only compatibility check of the
/// owner's configured playlists (CLAUDE.md "Real-provider testing").
///
/// - Credentials are read from the Keychain in this process with Keychain UI
///   disabled (no system prompt can appear) and are never printed.
/// - Sign-in first; an expired/disabled/refused account stops the check
///   (no further requests, never retried).
/// - Catalog lists and the guide are downloaded and counted, never saved.
/// - One live channel is played headless (no window, no sound), only when the
///   app isn't running, so the provider's connection limit is respected.
/// Output: `PROVIDER_CHECK …` lines without hosts, URLs or credentials.
@MainActor
enum ProviderCheck {
    static func run() async -> Never {
        func say(_ text: String) { print("PROVIDER_CHECK \(text)"); fflush(stdout) }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard others.isEmpty else {
            say("SKIPPED the app is running (quit it first: one connection, one store user)")
            exit(2)
        }
        // Unattended runs never show a Keychain prompt; with the owner present
        // (STREAMLY_PROVIDER_CHECK_PROMPT=1) macOS may ask once to allow this build.
        if ProcessInfo.processInfo.environment["STREAMLY_PROVIDER_CHECK_PROMPT"] != "1" { KeychainInteraction.disable() }
        let container = PersistenceController.makeContainer()
        let context = ModelContext(container)
        let playlists = (try? context.fetch(FetchDescriptor<Playlist>())) ?? []
        let secrets = PlaylistSecretsStore(store: KeychainService(service: AppEnvironment.keychainService))
        let transport = URLSessionPlaylistDownloader()
        guard !playlists.isEmpty else { say("RESULT no playlist configured"); exit(1) }
        // Local data only (no network): STREAMLY_PROVIDER_CHECK_OFFLINE=1 stops
        // after counting the library and reading each playlist's Keychain item.
        let offline = ProcessInfo.processInfo.environment["STREAMLY_PROVIDER_CHECK_OFFLINE"] == "1"
        if offline {
            func count<T: PersistentModel>(_ type: T.Type) -> Int { (try? context.fetchCount(FetchDescriptor<T>())) ?? -1 }
            say("store playlists=\(playlists.count) channels=\(count(Channel.self)) movies=\(count(Movie.self)) series=\(count(Series.self)) favorites=\(count(Favorite.self)) history=\(count(PlaybackHistory.self)) progress=\(count(PlaybackProgress.self))")
        }
        var exitCode: Int32 = 0
        for (index, playlist) in playlists.enumerated() where playlist.isEnabled {
            let label = "playlist#\(index + 1) kind=\(playlist.kind.rawValue)"
            let stored: PlaylistSecrets?
            do {
                stored = try secrets.secrets(for: playlist.id)
            } catch {
                let code = (error as? KeychainError).flatMap { if case .unexpectedStatus(let s) = $0 { s } else { nil } }
                say("\(label) keychain=unavailable status=\(code.map(String.init) ?? "?") (macOS wants approval for this build: open the app once and choose Always Allow, or use a signed build)")
                exitCode = 1
                continue
            }
            guard let stored else { say("\(label) keychain=missing"); exitCode = 1; continue }
            if offline { say("\(label) keychain=ok (secrets readable; not printed)"); continue }
            if let login = stored.xtream {
                exitCode = max(exitCode, await checkXtream(login, label: label, transport: transport, say: say))
            } else {
                say("\(label) m3u: only Xtream accounts are checked here")
            }
        }
        KeychainInteraction.restore()
        say(exitCode == 0 ? "RESULT PASS" : "RESULT FAIL")
        exit(exitCode)
    }

    private static func checkXtream(_ login: XtreamLogin, label: String, transport: PlaylistDownloading,
                                    say: (String) -> Void) async -> Int32 {
        let client = XtreamAPIClient(login: login, transport: transport, retry: .none)
        // 1. Sign-in: account state as the provider reports it.
        let account: XtreamAccount
        do {
            account = try await client.account()
            try XtreamAuthenticationService.check(account, now: Date())
        } catch let error as XtreamError {
            switch error {
            case .accountExpired(let date):
                say("\(label) auth=EXPIRED expires=\(date.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "unknown") (account problem, not network) — stopping")
            case .accountDisabled(let status):
                say("\(label) auth=DISABLED status=\(Redactor.scrub(status)) (account problem) — stopping")
            case .authenticationFailed:
                say("\(label) auth=REFUSED (wrong or revoked credentials) — stopping")
            default:
                say("\(label) auth=ERROR \(Redactor.scrub(error.localizedDescription))")
            }
            return 1
        } catch let error as PlaylistImportError {
            say("\(label) auth=NETWORK \(Redactor.scrub(error.localizedDescription)) (temporary/network, not an account problem)")
            return 1
        } catch {
            say("\(label) auth=ERROR \(type(of: error))")
            return 1
        }
        say("\(label) auth=active expires=\(account.expiresAt.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "never") connections=\(account.activeConnections ?? 0)/\(account.maxConnections ?? 0)")
        if let max = account.maxConnections, let active = account.activeConnections, active >= max {
            say("\(label) connection limit reached (another device is watching) — stopping before any stream")
            return 1
        }
        // 2. Catalog lists (counted, not saved).
        var live: [XtreamLiveChannel] = []
        do {
            live = try await client.liveStreams().elements
            let movies = try await client.movies().elements.count
            let series = try await client.series().elements.count
            say("\(label) sync live=\(live.count) movies=\(movies) series=\(series)")
        } catch {
            say("\(label) sync=ERROR \(Redactor.scrub(error.localizedDescription))")
            return 1
        }
        // 3. TV guide for those channels.
        let ids = Set(live.compactMap { $0.epgChannelID.map(EPGGuide.normalizedID) }.filter { !$0.isEmpty })
        let filter = XMLTVParser.Filter(channelIDs: ids, windowStart: Date().addingTimeInterval(-6 * 3600),
                                        windowEnd: Date().addingTimeInterval(8 * 86_400))
        do {
            let guide = try await EPGLoader(transport: transport).load(
                EPGRequest(playlistID: UUID(), urls: [login.server.xmltvURL(login.credentials)], filter: filter))
            say("\(label) epg channels=\(guide.channelCount)/\(ids.count) programmes=\(guide.programCount)")
        } catch {
            say("\(label) epg=ERROR \(Redactor.scrub(error.localizedDescription))")
        }
        // 4. One live channel, headless, single connection.
        guard let channel = live.first(where: { $0.streamID > 0 }) else { say("\(label) playback=skipped (no live channel)"); return 0 }
        let url = login.server.liveStreamURL(login.credentials, streamID: channel.streamID, format: "ts")
        let engine = VLCPlaybackEngine(headless: true)
        engine.play(url: url, startAt: nil)
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            if engine.state == .playing, engine.diagnostics.displayedPictures > 0 { break }
            if case .failed = engine.state { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        try? await Task.sleep(for: .seconds(2))
        let d = engine.diagnostics
        let ok = engine.state == .playing && d.displayedPictures > 0
        engine.stop()
        say("\(label) playback=\(ok ? "ok" : "FAILED state=\(engine.state)") video=\(Int(d.videoSize.width))x\(Int(d.videoSize.height)) \(d.videoCodec ?? "?")/\(d.audioCodec ?? "?") pictures=\(d.displayedPictures)")
        return ok ? 0 : 1
    }
}

/// Turns Keychain UI off for this process so a read that would need the
/// user's approval fails instead of showing a system prompt. The legacy API
/// is looked up at run time (it's deprecated, with no replacement for
/// file-based keychain items).
enum KeychainInteraction {
    private typealias Setter = @convention(c) (DarwinBoolean) -> OSStatus
    private static var setter: Setter? {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecKeychainSetUserInteractionAllowed") else { return nil }
        return unsafeBitCast(symbol, to: Setter.self)
    }
    static func disable() { _ = setter?(false) }
    static func restore() { _ = setter?(true) }
}
