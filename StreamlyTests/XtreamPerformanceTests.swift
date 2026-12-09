import Foundation
import SwiftData
import Testing
@testable import Streamly

/// Large synthetic Xtream catalogs through the real decode + SwiftData path.
/// Timings are printed (`PERF …`); assertions check correctness only, so the
/// numbers in docs are whatever this machine measured.
extension MemoryHeavySuites {
@MainActor
@Suite(.serialized)
struct XtreamPerformanceTests {
    private func log(_ text: String) { print("PERF xtream \(text)") }

    @Test func decodesLargeCatalogs() throws {
        let clock = ContinuousClock()
        for (label, json, decode) in [
            ("10000 live", XtreamPanel.live(10_000), { (d: Data) in try JSONDecoder().decode(LossyList<XtreamLiveChannel>.self, from: d).elements.count }),
            ("50000 movies", XtreamPanel.movies(50_000), { (d: Data) in try JSONDecoder().decode(LossyList<XtreamMovie>.self, from: d).elements.count }),
            ("20000 series", XtreamPanel.series(20_000), { (d: Data) in try JSONDecoder().decode(LossyList<XtreamSeries>.self, from: d).elements.count }),
        ] as [(String, String, (Data) throws -> Int)] {
            let data = Data(json.utf8)
            var count = 0
            let elapsed = try clock.measure { count = try decode(data) }
            log("decode \(label) (\(data.count / 1024) KB): \(elapsed)")
            #expect(count == Int(label.split(separator: " ")[0]))
        }
    }

    @Test func fullSyncOfLargeAccount() async throws {
        let harness = LibraryHarness()
        let panel = XtreamPanel()
        panel.serve(on: harness.downloader, liveCount: 10_000, movieCount: 50_000, seriesCount: 20_000)
        let clock = ContinuousClock()

        let start = clock.now
        let id = try harness.library.addXtreamPlaylist(name: "Large", login: panel.login)
        let job = try #require(harness.library.job(for: id))
        // Time until Live TV rows exist (the catalog becomes usable at activation).
        await job.wait()
        let total = clock.now - start
        guard case .finished(let summary) = job.state else { Issue.record("sync failed: \(job.state)"); return }
        let xtream = try #require(summary.xtream)
        log("sync 10k live + 50k movies + 20k series: total \(total) (auth \(xtream.authenticationDuration), fetch+decode \(xtream.fetchDuration), save \(xtream.saveDuration))")

        let playlist = try #require(harness.library.playlist(id))
        #expect(playlist.channelCount == 10_000)
        #expect(playlist.movieCount == 50_000)
        #expect(playlist.seriesCount == 20_000)
        #expect(harness.library.catalog.channels.count == 10_000)

        let searchStart = clock.now
        let found = try await harness.library.movies(id, search: "movie 4999", limit: 50)
        log("movie search over 50000: \(clock.now - searchStart) → \(found.count) results")
        #expect(found.contains { $0.name == "Movie 4999" })

        let pageStart = clock.now
        let page = try await harness.library.series(id, categoryID: "2", offset: 5_000, limit: 200)
        log("series category page (offset 5000): \(clock.now - pageStart)")
        #expect(page.count == 200)

        // Refresh: a second generation is written, then the first is removed.
        let refreshStart = clock.now
        harness.library.refresh(id)
        await harness.library.job(for: id)?.wait()
        log("refresh (re-sync, swap generations): \(clock.now - refreshStart)")
        let context = ModelContext(harness.container)
        #expect(try context.fetchCount(FetchDescriptor<Movie>()) == 50_000)

        let reloadStart = clock.now
        let restarted = PlaylistLibrary(container: harness.container, secrets: PlaylistSecretsStore(store: harness.store),
                                        importer: PlaylistImportService(downloader: harness.downloader, database: PlaylistDatabase(container: harness.container)))
        await restarted.bootstrap()
        log("restart: bootstrap + load live catalog: \(clock.now - reloadStart)")
        #expect(restarted.catalog.channels.count == 10_000)

        let deleteStart = clock.now
        await harness.library.delete(id)
        log("delete account: \(clock.now - deleteStart)")
        #expect(try context.fetchCount(FetchDescriptor<Series>()) == 0)
    }
}
}
