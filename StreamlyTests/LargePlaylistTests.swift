import Foundation
import Testing
@testable import Streamly

/// Synthetic large-playlist checks. Timings are printed (`PERF …`) so they
/// can be read from the test log; assertions use generous ceilings so the
/// suite stays reliable on slower machines / Debug builds.
extension MemoryHeavySuites {
@Suite(.serialized)
@MainActor
struct LargePlaylistTests {
    private func log(_ text: String) { print("PERF \(text)") }

    @Test(arguments: [1_000, 10_000, 50_000, 100_000])
    func parsesLargePlaylists(count: Int) throws {
        let text = Fixtures.synthetic(count: count)
        let clock = ContinuousClock()
        var result: M3UParseResult?
        let elapsed = clock.measure { result = M3UParser().parse(text) }
        let parsed = try #require(result)
        #expect(parsed.entries.count == count)
        #expect(parsed.skipped.isEmpty)
        log("parse \(count) channels (\(text.utf8.count / 1024) KB): \(elapsed)")
        #expect(elapsed < .seconds(30))
    }

    @Test(arguments: [10_000, 100_000])
    func importsSearchesAndReloadsLargePlaylist(count: Int) async throws {
        let dir = try TempDirectory.make()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appending(path: "large.store")
        let store = InMemorySecureStore()
        let clock = ContinuousClock()

        let h = LibraryHarness(container: try PersistenceController.makeContainerThrowing(url: storeURL), store: store)
        let importStart = clock.now
        let id = try await h.addRemote(Fixtures.synthetic(count: count, groups: 200), url: "https://big.example.com/\(count).m3u")
        let importTime = clock.now - importStart
        guard case .finished(let summary) = h.library.job(for: id)?.state else {
            Issue.record("import failed: \(String(describing: h.library.job(for: id)?.state))"); return
        }
        #expect(summary.channelCount == count)
        #expect(summary.groupCount == 200)
        #expect(h.library.catalog.channels.count == count)
        log("import \(count) channels (download→parse→encrypt→save→catalog): \(importTime), parse \(summary.parseDuration)")

        // Search over the whole catalog.
        let vm = LiveTVViewModel(library: h.library, player: PlayerViewModel(engine: MockPlaybackEngine()))
        vm.searchDebounce = .zero
        for query in ["chaine 9999", "قناة 1", "group 7", "zzz-no-match"] {
            vm.searchText = query
            let start = clock.now
            await vm.refreshVisibleChannels()
            log("search '\(query)' over \(count): \(clock.now - start) → \(vm.visibleChannels.count) results")
        }
        // Index count-1 is divisible by 3 for both sizes → a Latin name.
        vm.searchText = "Channel \(count - 1) HD"
        await vm.refreshVisibleChannels()
        #expect(vm.visibleChannels.map(\.name) == ["Channel \(count - 1) HD"])

        // Category navigation.
        vm.searchText = ""
        vm.selection = .group(GroupKey(playlistID: id, name: "Group 7"))
        await vm.refreshVisibleChannels()
        #expect(vm.visibleChannels.count == count / 200)

        // Cold reload, as after an app restart.
        let h2 = LibraryHarness(container: try PersistenceController.makeContainerThrowing(url: storeURL), store: store)
        let reloadStart = clock.now
        await h2.library.bootstrap()
        log("restart: bootstrap + load catalog of \(count): \(clock.now - reloadStart)")
        #expect(h2.library.catalog.channels.count == count)

        // Delete is a batch operation.
        let deleteStart = clock.now
        await h2.library.delete(id)
        log("delete playlist of \(count): \(clock.now - deleteStart)")
        #expect(try await h2.library.database.channelCount(playlistID: id) == 0)
    }

    @Test func logoLimiterBoundsConcurrency() async throws {
        let semaphore = AsyncSemaphore(permits: 3)
        let counter = Counter()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<30 {
                group.addTask {
                    try? await semaphore.acquire()
                    await counter.enter()
                    try? await Task.sleep(for: .milliseconds(10))
                    await counter.leave()
                    semaphore.release()
                }
            }
        }
        #expect(await counter.peak == 3)
        #expect(semaphore.availablePermits == 3)
    }

    @Test func limiterWaitersCanBeCancelled() async throws {
        let semaphore = AsyncSemaphore(permits: 1)
        try await semaphore.acquire()
        let waiter = Task { try await semaphore.acquire() }
        try await Task.sleep(for: .milliseconds(50))
        waiter.cancel()
        await #expect(throws: CancellationError.self) { try await waiter.value }
        semaphore.release()
        #expect(semaphore.availablePermits == 1, "cancelled waiter didn't consume a permit")
    }
}
}
private actor Counter {
    var current = 0
    var peak = 0
    func enter() { current += 1; peak = max(peak, current) }
    func leave() { current -= 1 }
}
