import Foundation
import Testing
@testable import Streamly

@MainActor
struct LiveTVViewModelTests {
    let harness = LibraryHarness()
    let engine = MockPlaybackEngine()

    private func makeViewModel() async throws -> (LiveTVViewModel, UUID) {
        let id = try await harness.addRemote(Fixtures.basic)
        let vm = LiveTVViewModel(library: harness.library, player: PlayerViewModel(engine: engine))
        vm.searchDebounce = .zero
        await vm.refreshVisibleChannels()
        return (vm, id)
    }

    @Test func showsAllChannelsInPlaylistOrder() async throws {
        let (vm, _) = try await makeViewModel()
        #expect(vm.visibleChannels.map(\.name) == ["News One HD", "Sport One", "الجزيرة الإخبارية", "TF1 Séries Films"])
        #expect(vm.sectionTitle == "All Channels")
    }

    @Test func categoryNavigation() async throws {
        let (vm, id) = try await makeViewModel()
        vm.selection = .group(GroupKey(playlistID: id, name: "Sports"))
        await vm.refreshVisibleChannels()
        #expect(vm.visibleChannels.map(\.name) == ["Sport One"])
        #expect(vm.sectionTitle == "Sports")

        // Selecting Playlists keeps the last channel list for next/previous.
        vm.selection = .playlists
        await vm.refreshVisibleChannels()
        #expect(vm.channelSection == .group(GroupKey(playlistID: id, name: "Sports")))
    }

    @Test(arguments: [
        ("news", ["News One HD"]),
        ("NEWS one", ["News One HD"]),
        ("201", ["Sport One"]),
        ("sports", ["Sport One"]),
        ("الجزيره", ["الجزيرة الإخبارية"]),
        ("الاخبارية", ["الجزيرة الإخبارية"]),
        ("series", ["TF1 Séries Films"]),
        ("séries", ["TF1 Séries Films"]),
        ("test", ["News One HD", "Sport One", "الجزيرة الإخبارية", "TF1 Séries Films"]), // playlist name
        ("nothing-matches", []),
    ])
    func searchMatchesNameNumberCategoryAndPlaylist(query: String, expected: [String]) async throws {
        let (vm, _) = try await makeViewModel()
        vm.searchText = query
        await vm.refreshVisibleChannels()
        #expect(vm.visibleChannels.map(\.name) == expected)
    }

    @Test func searchIsDebounced() async throws {
        let (vm, _) = try await makeViewModel()
        vm.searchDebounce = .milliseconds(300)
        vm.searchText = "n"
        vm.searchText = "ne"
        vm.searchText = "news"
        #expect(vm.visibleChannels.count == 4, "not filtered yet")
        try await Task.sleep(for: .milliseconds(600))
        #expect(vm.visibleChannels.map(\.name) == ["News One HD"])
    }

    @Test func playDecryptsURLAndRecordsHistory() async throws {
        let (vm, _) = try await makeViewModel()
        let channel = vm.visibleChannels[0]
        vm.play(channel)
        #expect(engine.playedURLs.map(\.absoluteString) == [Fixtures.streamURLs[0]])
        #expect(vm.player.nowPlaying?.title == "News One HD")
        #expect(vm.player.nowPlaying?.subtitle == "News · Test")
        #expect(vm.isCurrent(channel))
        #expect(harness.library.recents == [channel.ref])
    }

    @Test func channelSwitchingKeepsOneStreamAndWraps() async throws {
        let (vm, _) = try await makeViewModel()
        vm.play(vm.visibleChannels[0])
        vm.playNext()
        vm.playNext()
        vm.playPrevious()
        #expect(engine.playedURLs.map(\.absoluteString) == [
            Fixtures.streamURLs[0], Fixtures.streamURLs[1], Fixtures.streamURLs[2], Fixtures.streamURLs[1],
        ])
        #expect(engine.maxConcurrentStreams == 1)
        #expect(vm.currentChannel?.name == "Sport One")

        vm.play(vm.visibleChannels[3])
        vm.playNext()
        #expect(vm.currentChannel?.name == "News One HD", "wraps around")
        vm.playPrevious()
        #expect(vm.currentChannel?.name == "TF1 Séries Films")
    }

    @Test func favoritesSectionAndToggle() async throws {
        let (vm, _) = try await makeViewModel()
        let channel = vm.visibleChannels[2]
        vm.toggleFavorite(channel)
        #expect(vm.isFavorite(channel))
        vm.selection = .favorites
        await vm.refreshVisibleChannels()
        #expect(vm.visibleChannels.map(\.id) == [channel.id])
        #expect(vm.favoritesCount == 1)
        vm.toggleFavorite(channel)
        await vm.refreshVisibleChannels()
        #expect(vm.visibleChannels.isEmpty)
    }

    @Test func recentsSection() async throws {
        let (vm, _) = try await makeViewModel()
        vm.play(vm.visibleChannels[1])
        vm.play(vm.visibleChannels[3])
        vm.selection = .recents
        await vm.refreshVisibleChannels()
        #expect(vm.visibleChannels.map(\.name) == ["TF1 Séries Films", "Sport One"])
    }

    @Test func deletingPlayingPlaylistStopsPlayback() async throws {
        let (vm, id) = try await makeViewModel()
        vm.play(vm.visibleChannels[0])
        await harness.library.delete(id)
        #expect(engine.stopCount >= 1)
        #expect(vm.player.nowPlaying == nil)
        #expect(vm.currentChannel == nil)
        await vm.refreshVisibleChannels()
        #expect(vm.visibleChannels.isEmpty)
    }

    @Test func missingKeyShowsPlaybackError() async throws {
        let (vm, id) = try await makeViewModel()
        try harness.library.secrets.remove(for: id)
        vm.play(vm.visibleChannels[0])
        #expect(vm.playbackError != nil)
        #expect(engine.playedURLs.isEmpty)
    }

    @Test func selectingSampleStreamPlaysIt() async throws {
        let (vm, _) = try await makeViewModel()
        vm.selection = .sample(TestStream.catalog[1].id)
        #expect(engine.playedURLs == [TestStream.catalog[1].url])
        #expect(vm.player.currentStream == TestStream.catalog[1])
        #expect(vm.currentChannel == nil)
    }
}

@MainActor
struct PlayerViewModelExtendedTests {
    let engine = MockPlaybackEngine()

    @Test func muteIsForwardedToEngine() {
        let vm = PlayerViewModel(engine: engine)
        vm.toggleMute()
        #expect(engine.isMuted)
        vm.toggleMute()
        #expect(!engine.isMuted)
    }

    @Test func tracksPropagateAndSelectionIsForwarded() {
        let vm = PlayerViewModel(engine: engine)
        vm.play(TestStream.catalog[0])
        engine.emit(tracks: MediaTracks(
            audio: [MediaTrack(id: 1, name: "English"), MediaTrack(id: 2, name: "العربية")],
            subtitles: [MediaTrack(id: -1, name: "Disable"), MediaTrack(id: 3, name: "Français")],
            currentAudioID: 1, currentSubtitleID: -1
        ))
        #expect(vm.tracks.audio.count == 2)
        vm.selectAudioTrack(2)
        vm.selectSubtitleTrack(3)
        #expect(engine.selectedAudioIDs == [2])
        #expect(engine.selectedSubtitleIDs == [3])
        #expect(vm.tracks.currentAudioID == 2)
    }

    @Test func retryReplaysCurrentItem() {
        let vm = PlayerViewModel(engine: engine)
        vm.play(TestStream.catalog[0])
        engine.emit(.failed("boom"))
        #expect(vm.failureMessage == "boom")
        vm.retry()
        #expect(engine.playedURLs == [TestStream.catalog[0].url, TestStream.catalog[0].url])
        #expect(vm.currentStream == TestStream.catalog[0])
    }

    @Test func watchdogFailsStreamsThatNeverStart() async throws {
        let vm = PlayerViewModel(engine: engine)
        vm.openingTimeout = .milliseconds(100)
        vm.play(TestStream.catalog[0])
        #expect(vm.isLoading)
        try await Task.sleep(for: .milliseconds(400))
        #expect(vm.failureMessage?.contains("didn't start") == true)
        #expect(engine.stopCount == 1)
    }

    @Test func watchdogIsDisarmedOncePlaying() async throws {
        let vm = PlayerViewModel(engine: engine)
        vm.openingTimeout = .milliseconds(100)
        vm.play(TestStream.catalog[0])
        engine.emit(.playing)
        try await Task.sleep(for: .milliseconds(300))
        #expect(vm.state == .playing)
        #expect(engine.stopCount == 0)
    }

    @Test func clearForgetsCurrentItem() {
        let vm = PlayerViewModel(engine: engine)
        vm.play(TestStream.catalog[0])
        vm.clear()
        #expect(vm.nowPlaying == nil)
        #expect(!vm.canControl)
        #expect(vm.state == .idle)
    }
}
