import AppKit
import Foundation
import Testing
@testable import Streamly

/// Movie and episode playback through `VODPlaybackController` on
/// `MockPlaybackEngine`: resume, saving, completion, next episode.
@MainActor
struct VODPlaybackControllerTests {
    let harness = LibraryHarness()
    let panel = XtreamPanel()
    let engine = MockPlaybackEngine()
    let player: PlayerViewModel
    let settings = makeTestSettings()

    init() {
        player = PlayerViewModel(engine: engine)
    }

    private func setUp() async throws -> (UUID, VODPlaybackController) {
        let id = try await harness.addAccount(panel)
        harness.library.progressPolicy.saveInterval = .milliseconds(30)
        harness.library.progressPolicy.minimumChange = 1
        return (id, VODPlaybackController(library: harness.library, player: player, settings: settings))
    }

    private func seasons() throws -> [SeasonItem] {
        EpisodeNavigator.seasons(from: try JSONDecoder().decode(XtreamSeriesInfo.self, from: Data(XtreamPanel.seriesInfo().utf8)))
    }

    private func waitUntil(_ condition: () -> Bool, timeout: Double = 5) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test func movieStartsResumesAndSavesOnPauseAndClose() async throws {
        let (id, vod) = try await setUp()
        let movie = try await harness.item(id, key: "m:10001")
        vod.play(.movie(movie), from: nil)
        #expect(vod.isActive)
        #expect(engine.playedURLs.last == panel.server.movieStreamURL(panel.credentials, streamID: 10001, containerExtension: "mp4"))
        #expect(engine.startPositions.last == .some(nil))
        #expect(player.isOnDemand)
        #expect(harness.library.historyItems.first?.key == "m:10001")

        engine.emit(.playing)
        engine.emit(position: 300, duration: 5400)
        #expect(player.canSeek)
        vod.togglePlayPause()
        #expect(engine.pauseCount == 1)
        #expect(harness.library.resumePosition(playlistID: id, contentKey: "m:10001") == 300)

        vod.togglePlayPause()
        engine.emit(position: 420, duration: 5400)
        vod.close()
        #expect(!vod.isActive)
        #expect(engine.stopCount >= 1)
        #expect(harness.library.resumePosition(playlistID: id, contentKey: "m:10001") == 420)
        #expect(harness.library.continueWatching.first?.key == "m:10001")

        // Resume starts at the stored position.
        vod.play(.movie(movie), from: harness.library.resumePosition(playlistID: id, contentKey: "m:10001"))
        #expect(engine.startPositions.last == 420)
        #expect(player.position == 420)
        vod.close()
    }

    @Test func savesPeriodicallyButNotOnEveryTick() async throws {
        let (id, vod) = try await setUp()
        vod.play(.movie(try await harness.item(id, key: "m:10000")), from: nil)
        engine.emit(.playing)
        engine.emit(position: 100, duration: 5400)
        #expect(await waitUntil { harness.library.resumePosition(playlistID: id, contentKey: "m:10000") == 100 })
        let revision = harness.library.progressRevision
        engine.emit(position: 100.5, duration: 5400) // below minimumChange
        try await Task.sleep(for: .milliseconds(120))
        #expect(harness.library.progressRevision == revision, "unchanged position isn't rewritten")
        engine.emit(position: 160, duration: 5400)
        #expect(await waitUntil { harness.library.resumePosition(playlistID: id, contentKey: "m:10000") == 160 })
        vod.close()
    }

    @Test func aStreamErrorKeepsTheLastPosition() async throws {
        let (id, vod) = try await setUp()
        vod.play(.movie(try await harness.item(id, key: "m:10000")), from: nil)
        engine.emit(.playing)
        engine.emit(position: 700, duration: 5400)
        engine.emit(.failed("Network dropped"))
        #expect(harness.library.resumePosition(playlistID: id, contentKey: "m:10000") == 700)
        vod.close()
    }

    @Test func shortAccidentalPlaybackIsNotSaved() async throws {
        let (id, vod) = try await setUp()
        vod.play(.movie(try await harness.item(id, key: "m:10000")), from: nil)
        engine.emit(.playing)
        engine.emit(position: 8, duration: 5400)
        vod.close()
        #expect(harness.library.progress(playlistID: id, key: "m:10000") == nil)
        #expect(harness.library.continueWatching.isEmpty)
    }

    @Test func reachingTheEndMarksTheMovieWatched() async throws {
        let (id, vod) = try await setUp()
        vod.play(.movie(try await harness.item(id, key: "m:10000")), from: nil)
        engine.emit(.playing)
        engine.emit(position: 5398, duration: 5400)
        engine.emit(.ended)
        #expect(vod.didFinish)
        #expect(vod.upNext == nil, "movies have no next episode")
        #expect(harness.library.progress(playlistID: id, key: "m:10000")?.isFinished == true)
        #expect(harness.library.continueWatching.isEmpty)
        vod.close()
        #expect(harness.library.progress(playlistID: id, key: "m:10000")?.isFinished == true, "closing keeps it watched")
    }

    @Test func episodeEndCountsDownToTheNextSeason() async throws {
        let (id, vod) = try await setUp()
        settings.nextEpisodeCountdown = 1
        let series = try await harness.item(id, key: "s:500")
        let seasons = try seasons()
        let finale = seasons[0].episodes[2] // S1E3
        vod.play(.episode(finale, series: series), from: nil, seasons: seasons, series: series)
        let episodeURL = try #require(engine.playedURLs.last)
        #expect(episodeURL.host() == "panel.example.com")
        #expect(episodeURL.path().contains("/series/"))
        #expect(episodeURL.path().hasSuffix("/\(finale.episode.id).mp4"))
        #expect(vod.previousEpisode == seasons[0].episodes[1])
        #expect(vod.nextEpisode == seasons[1].episodes[0])
        engine.emit(.playing)
        engine.emit(position: 2690, duration: 2700)
        engine.emit(.ended)
        #expect(vod.upNext == seasons[1].episodes[0])
        #expect(vod.countdown == 1)
        #expect(await waitUntil { vod.item?.key == seasons[1].episodes[0].key }, "next season starts by itself")
        #expect(vod.countdown == nil)
        #expect(engine.maxConcurrentStreams == 1, "never two streams at once")
        #expect(harness.library.progress(playlistID: id, key: finale.key)?.isFinished == true)
        #expect(harness.library.historyItems.first?.kind == .episode)
        vod.close()
    }

    @Test func countdownCanBeCancelledOrDisabled() async throws {
        let (id, vod) = try await setUp()
        settings.nextEpisodeCountdown = 1
        let series = try await harness.item(id, key: "s:500")
        let seasons = try seasons()
        vod.play(.episode(seasons[0].episodes[0], series: series), from: nil, seasons: seasons, series: series)
        engine.emit(.playing)
        engine.emit(.ended)
        #expect(vod.countdown != nil)
        vod.cancelCountdown()
        try await Task.sleep(for: .milliseconds(1300))
        #expect(vod.item?.key == seasons[0].episodes[0].key, "cancel keeps the finished episode")
        #expect(vod.upNext != nil, "Play Next is still offered")

        settings.autoPlayNextEpisode = false
        vod.play(.episode(seasons[0].episodes[1], series: series), from: nil)
        engine.emit(.playing)
        engine.emit(.ended)
        #expect(vod.countdown == nil)
        #expect(vod.upNext == seasons[0].episodes[2])
        vod.playNextEpisode()
        #expect(vod.item?.key == seasons[0].episodes[2].key)
        vod.close()
    }

    @Test func nextAndPreviousResumeSavedEpisodes() async throws {
        let (id, vod) = try await setUp()
        let series = try await harness.item(id, key: "s:500")
        let seasons = try seasons()
        let second = seasons[0].episodes[1]
        harness.library.recordProgress(ProgressUpdate(playlistID: id, key: second.key, kind: .episode, title: "S1E2",
                                                      position: 900, duration: 2700, seriesKey: "s:500"))
        vod.play(.episode(seasons[0].episodes[0], series: series), from: nil, seasons: seasons, series: series)
        vod.playNextEpisode()
        #expect(vod.item?.key == second.key)
        #expect(engine.startPositions.last == 900)
        vod.playPreviousEpisode()
        #expect(vod.item?.key == seasons[0].episodes[0].key)
        #expect(engine.startPositions.last == .some(nil))
        vod.close()
    }

    @Test func rapidSwitchingKeepsOneStreamAndSavesEach() async throws {
        let (id, vod) = try await setUp()
        for key in ["m:10000", "m:10001", "m:10002", "m:10003", "m:10004"] {
            vod.play(.movie(try await harness.item(id, key: key)), from: nil)
            engine.emit(.playing)
            engine.emit(position: 120, duration: 5400)
        }
        #expect(engine.maxConcurrentStreams == 1)
        #expect(engine.playedURLs.count == 5)
        vod.close()
        #expect(harness.library.continueWatching.count == 5, "each switch saved the previous title")
    }

    @Test func liveStreamsCannotSeek() async throws {
        player.play(NowPlaying(id: "live", title: "Live", url: URL(string: "https://live.example.com/a.m3u8")!))
        engine.emit(.playing)
        engine.emit(position: 30, duration: 0, seekable: false)
        #expect(!player.isOnDemand)
        #expect(!player.canSeek)
        player.skip(by: 10)
        player.seek(to: 100)
        #expect(engine.seeks.isEmpty)
    }

    @Test func playerControlsForOnDemandMedia() async throws {
        let (id, vod) = try await setUp()
        vod.play(.movie(try await harness.item(id, key: "m:10000")), from: nil)
        engine.emit(.playing)
        engine.emit(position: 100, duration: 5400)
        player.skip(by: 10)
        player.skip(by: -30)
        #expect(engine.seeks == [110, 80])
        player.seek(to: 99_999)
        #expect(engine.seeks.last == 5399, "clamped inside the duration")
        player.rate = 1.5
        #expect(engine.rate == 1.5)
        player.aspect = .ratio16x9
        #expect(engine.aspect == .ratio16x9)
        player.volume = 50
        player.changeVolume(by: 10)
        #expect(player.volume == 60)
        player.changeVolume(by: 100)
        #expect(player.volume == 100)
        vod.close()
    }
}

/// A fetcher that serves canned responses and records requests.
final class FakeArtworkFetcher: ArtworkFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [URL: (Data, Int)] = [:]
    private var transientFailures: [URL: Int] = [:]
    private(set) var requests: [URL] = []
    var delay: Duration = .zero

    func set(_ url: URL, data: Data, status: Int = 200) { lock.withLock { responses[url] = (data, status) } }
    func failTransiently(_ url: URL, times: Int) { lock.withLock { transientFailures[url] = times } }
    var requestCount: Int { lock.withLock { requests.count } }

    func fetch(_ url: URL) async throws -> (Data, Int) {
        lock.withLock { requests.append(url) }
        if delay > .zero { try await Task.sleep(for: delay) }
        let failure: Bool = lock.withLock {
            guard let remaining = transientFailures[url], remaining > 0 else { return false }
            transientFailures[url] = remaining - 1
            return true
        }
        if failure { throw URLError(.timedOut) }
        guard let response = lock.withLock({ responses[url] }) else { return (Data(), 404) }
        return response
    }
}

extension MemoryHeavySuites {
struct ArtworkLoaderTests {
    private func makeLoader(_ fetcher: FakeArtworkFetcher, diskLimit: Int64 = 50 * 1024 * 1024,
                            expiration: TimeInterval = 3600) throws -> (ArtworkLoader, URL) {
        let dir = try TempDirectory.make()
        var configuration = ArtworkCacheConfiguration()
        configuration.diskLimitBytes = diskLimit
        configuration.expiration = expiration
        configuration.failureCooldown = 600
        return (ArtworkLoader(configuration: configuration, fetcher: fetcher, directory: dir), dir)
    }

    @Test func downloadsOnceThenServesFromMemoryAndDisk() async throws {
        let fetcher = FakeArtworkFetcher()
        let url = URL(string: "https://img.example.com/poster.png")!
        fetcher.set(url, data: TestImages.png(width: 400, height: 600))
        let (loader, dir) = try makeLoader(fetcher)
        defer { try? FileManager.default.removeItem(at: dir) }

        let image = try #require(await loader.image(for: url, maxPixelSize: 120))
        #expect(max(image.size.width, image.size.height) <= 128, "downsampled to the size bucket")
        #expect(loader.cachedImage(for: url, maxPixelSize: 120) != nil)
        _ = await loader.image(for: url, maxPixelSize: 120)
        #expect(fetcher.requestCount == 1)
        #expect(loader.statistics.memoryHits >= 1)

        // A new loader on the same directory reads the disk cache.
        var configuration = ArtworkCacheConfiguration()
        configuration.diskLimitBytes = 50 * 1024 * 1024
        let second = ArtworkLoader(configuration: configuration, fetcher: fetcher, directory: dir)
        #expect(await second.image(for: url, maxPixelSize: 300) != nil)
        #expect(fetcher.requestCount == 1)
        #expect(second.statistics.diskHits == 1)
    }

    @Test func concurrentRequestsAreCoalesced() async throws {
        let fetcher = FakeArtworkFetcher()
        fetcher.delay = .milliseconds(100)
        let url = URL(string: "https://img.example.com/shared.png")!
        fetcher.set(url, data: TestImages.png())
        let (loader, dir) = try makeLoader(fetcher)
        defer { try? FileManager.default.removeItem(at: dir) }
        let results = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<12 { group.addTask { await loader.image(for: url, maxPixelSize: 200) != nil } }
            return await group.reduce(into: [Bool]()) { $0.append($1) }
        }
        #expect(results.allSatisfy { $0 })
        #expect(fetcher.requestCount == 1)
        #expect(loader.statistics.coalesced >= 1)
    }

    @Test func cancellationReturnsNilWithoutCachingAFailure() async throws {
        let fetcher = FakeArtworkFetcher()
        fetcher.delay = .milliseconds(400)
        let url = URL(string: "https://img.example.com/slow.png")!
        fetcher.set(url, data: TestImages.png())
        let (loader, dir) = try makeLoader(fetcher)
        defer { try? FileManager.default.removeItem(at: dir) }
        let task = Task { await loader.image(for: url, maxPixelSize: 100) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        #expect(await task.value == nil)
        #expect(loader.statistics.failures == 0)
        fetcher.delay = .zero
        #expect(await loader.image(for: url, maxPixelSize: 100) != nil, "a later request still loads")
    }

    @Test func corruptAndMissingImagesFailGracefullyWithCooldown() async throws {
        let fetcher = FakeArtworkFetcher()
        let corrupt = URL(string: "https://img.example.com/corrupt.jpg")!
        let missing = URL(string: "https://img.example.com/missing.jpg")!
        fetcher.set(corrupt, data: Data("<html>not an image</html>".utf8))
        let (loader, dir) = try makeLoader(fetcher)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(await loader.image(for: corrupt, maxPixelSize: 100) == nil)
        #expect(loader.statistics.corrupted == 1)
        #expect(await loader.image(for: missing, maxPixelSize: 100) == nil)
        let requests = fetcher.requestCount
        #expect(await loader.image(for: missing, maxPixelSize: 100) == nil)
        #expect(fetcher.requestCount == requests, "failed URLs aren't hammered")
        #expect(await loader.diskUsage() == 0, "nothing broken is cached")
        // Truncated data is rejected too.
        let truncated = URL(string: "https://img.example.com/truncated.png")!
        fetcher.set(truncated, data: TestImages.png().prefix(60))
        #expect(await loader.image(for: truncated, maxPixelSize: 100) == nil)
    }

    @Test func transientErrorsAreRetriedOnce() async throws {
        let fetcher = FakeArtworkFetcher()
        let url = URL(string: "https://img.example.com/flaky.png")!
        fetcher.set(url, data: TestImages.png())
        fetcher.failTransiently(url, times: 1)
        let (loader, dir) = try makeLoader(fetcher)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(await loader.image(for: url, maxPixelSize: 100) != nil)
        #expect(fetcher.requestCount == 2)
    }

    @Test func diskCacheIsHashedTrimmedExpiredAndClearable() async throws {
        let fetcher = FakeArtworkFetcher()
        let (loader, dir) = try makeLoader(fetcher)
        defer { try? FileManager.default.removeItem(at: dir) }
        let secret = URL(string: "https://img.example.com/poster.png?token=SECRET-TOKEN")!
        fetcher.set(secret, data: TestImages.png())
        #expect(await loader.image(for: secret, maxPixelSize: 100) != nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names == [ArtworkDiskCache.fileName(for: secret)])
        #expect(names.allSatisfy { $0.count == 64 && !$0.contains("SECRET") && !$0.contains("example") })

        let disk = ArtworkDiskCache(directory: dir, limit: 10_000, expiration: 3600)
        for index in 0..<10 {
            await disk.store(Data(repeating: UInt8(index), count: 2_000), for: URL(string: "https://img.example.com/\(index)")!)
        }
        await disk.trim()
        #expect(await disk.totalSize() <= 8_000, "trimmed to 80 % of the limit")

        let expiring = ArtworkDiskCache(directory: dir, limit: 1_000_000, expiration: -1)
        let url = URL(string: "https://img.example.com/old")!
        await expiring.store(Data([1, 2, 3]), for: url)
        #expect(await expiring.data(for: url) == nil, "expired entries are dropped")

        await loader.clear()
        #expect(await loader.diskUsage() == 0)
        #expect(loader.cachedImage(for: secret, maxPixelSize: 100) == nil)
    }

    @Test func onlyPlainWebURLsAreFetched() {
        #expect(ArtworkURL.validated("https://img.example.com/a.jpg") != nil)
        #expect(ArtworkURL.validated("http://img.example.com/a.jpg") != nil)
        #expect(ArtworkURL.validated("https://user:pass@img.example.com/a.jpg") == nil, "no embedded credentials")
        #expect(ArtworkURL.validated("file:///etc/passwd") == nil)
        #expect(ArtworkURL.validated("javascript:alert(1)") == nil)
        #expect(ArtworkURL.validated("data:image/png;base64,AAAA") == nil)
        #expect(ArtworkURL.validated("") == nil)
        #expect(ArtworkURL.validated(String?.none) == nil)
    }

    @Test func sizesAreBucketed() {
        #expect(ArtworkLoader.bucket(50) == 64)
        #expect(ArtworkLoader.bucket(129) == 256)
        #expect(ArtworkLoader.bucket(5000) == 2048)
    }
}
}
@MainActor
struct SettingsAndNavigationTests {
    @Test func settingsPersistAndRejectInvalidValues() {
        let suite = "dev.streamly.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.appearance == .system)
        #expect(settings.autoPlayNextEpisode)
        #expect(settings.nextEpisodeCountdown == 10)
        #expect(settings.skipInterval == 10)
        settings.appearance = .dark
        settings.startupScreen = .movies
        settings.autoPlayNextEpisode = false
        settings.nextEpisodeCountdown = 20
        settings.resumePreference = .alwaysStartOver
        settings.defaultVolume = 45
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.appearance == .dark)
        #expect(reloaded.startupScreen == .movies)
        #expect(!reloaded.autoPlayNextEpisode)
        #expect(reloaded.nextEpisodeCountdown == 20)
        #expect(reloaded.resumePreference == .alwaysStartOver)
        #expect(reloaded.defaultVolume == 45)

        defaults.set(999, forKey: "nextEpisodeCountdown")
        defaults.set(-4, forKey: "skipInterval")
        defaults.set("neon", forKey: "appearance")
        let sanitized = AppSettings(defaults: defaults)
        #expect(AppSettings.countdownChoices.contains(sanitized.nextEpisodeCountdown))
        #expect(AppSettings.skipChoices.contains(sanitized.skipInterval))
        #expect(sanitized.appearance == .system)
    }

    @Test func sectionsPersistAndStartupScreenIsHonored() {
        #expect(AppSection(storageKey: AppSection.movies.storageKey ?? "") == .movies)
        #expect(AppSection(storageKey: "nonsense") == nil)
        #expect(AppSection.startup(.series, last: "movies") == .series)
        #expect(AppSection.startup(.lastUsed, last: AppSection.favorites.storageKey) == .favorites)
        #expect(AppSection.startup(.lastUsed, last: nil) == .home)
        #expect(!AppSection.home.title.isEmpty && !AppSection.home.symbol.isEmpty)
    }

    @Test func liveOutputFormatOnlyOffersReportedFormats() {
        #expect(LiveOutputFormat.choices(reported: ["m3u8", "ts"]) == [.automatic, .mpegTS, .hls])
        #expect(LiveOutputFormat.choices(reported: ["ts"]) == [.automatic, .mpegTS])
        #expect(LiveOutputFormat.choices(reported: []) == [.automatic, .mpegTS, .hls], "provider didn't say: both standard formats")
    }
}
