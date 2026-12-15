import Foundation
import Observation

/// Sidebar destinations.
enum LiveTVSection: Hashable, Sendable {
    case all
    case favorites
    case recents
    case group(GroupKey)
    case playlists
    case sample(String)

    var showsChannels: Bool {
        switch self {
        case .all, .favorites, .recents, .group: true
        case .playlists, .sample: false
        }
    }
}

@MainActor
@Observable
final class LiveTVViewModel {
    let library: PlaylistLibrary
    let player: PlayerViewModel

    var selection: LiveTVSection? = .all {
        didSet {
            guard selection != oldValue else { return }
            if case .sample(let id)? = selection, let stream = TestStream.catalog.first(where: { $0.id == id }) {
                playSample(stream)
            }
            if selection?.showsChannels == true { lastChannelSection = selection }
            scheduleFilter(debounce: false)
        }
    }

    var searchText = "" {
        didSet { if searchText != oldValue { scheduleFilter(debounce: true) } }
    }

    /// Channel list currently shown (filtered by section and search).
    private(set) var visibleChannels: [ChannelSummary] = []
    private(set) var currentRef: ChannelRef?
    private(set) var playbackError: String?
    /// Last section that shows channels (what the middle column displays).
    private(set) var lastChannelSection: LiveTVSection? = .all
    /// While the search field has focus, single-key shortcuts are disabled.
    var isSearchFocused = false
    var channelListSelection: ChannelSummary.ID?

    @ObservationIgnored var searchDebounce: Duration = .milliseconds(150)
    @ObservationIgnored private var filterTask: Task<Void, Never>?

    init(library: PlaylistLibrary, player: PlayerViewModel) {
        self.library = library
        self.player = player
        library.onCatalogChange = { [weak self] in self?.scheduleFilter(debounce: false) }
        library.onPlaylistRemoved = { [weak self] id in
            guard let self, self.currentRef?.playlistID == id else { return }
            self.player.clear()
            self.currentRef = nil
        }
    }

    // MARK: - Derived state

    var currentChannel: ChannelSummary? { currentRef.flatMap(library.catalog.channel(for:)) }

    var channelSection: LiveTVSection { lastChannelSection ?? .all }

    var sectionTitle: String {
        switch channelSection {
        case .all: "All Channels"
        case .favorites: "Favorites"
        case .recents: "Recently Watched"
        case .group(let key):
            key.name.isEmpty ? "Uncategorized" : key.name
        case .playlists: "Playlists"
        case .sample: "Samples"
        }
    }

    var favoritesCount: Int { library.favorites.lazy.filter { self.library.catalog.indexByRef[$0] != nil }.count }

    var recentsCount: Int { library.recents.lazy.filter { self.library.catalog.indexByRef[$0] != nil }.count }

    func isFavorite(_ channel: ChannelSummary) -> Bool { library.isFavorite(channel.ref) }

    func isCurrent(_ channel: ChannelSummary) -> Bool { channel.ref == currentRef }

    // MARK: - Filtering

    /// Re-filters immediately and waits for the result (tests, programmatic use).
    func refreshVisibleChannels() async {
        scheduleFilter(debounce: false)
        await filterTask?.value
    }

    private func scheduleFilter(debounce: Bool) {
        filterTask?.cancel()
        let catalog = library.catalog
        let section = channelSection
        let favorites = library.favorites
        let recents = library.recents
        let query = searchText
        let delay = debounce && !query.isEmpty ? searchDebounce : nil
        filterTask = Task { [weak self] in
            if let delay {
                try? await Task.sleep(for: delay)
                if Task.isCancelled { return }
            }
            let result = await Self.filter(catalog: catalog, section: section, favorites: favorites, recents: recents, query: query)
            guard !Task.isCancelled, let result, let self else { return }
            self.visibleChannels = result
        }
    }

    /// Pure filter, run off the main actor. Returns `nil` if cancelled.
    @concurrent
    nonisolated static func filter(
        catalog: ChannelCatalog,
        section: LiveTVSection,
        favorites: [ChannelRef],
        recents: [ChannelRef],
        query: String
    ) async -> [ChannelSummary]? {
        let base: [ChannelSummary]
        switch section {
        case .favorites: base = favorites.compactMap(catalog.channel(for:))
        case .recents: base = recents.compactMap(catalog.channel(for:))
        case .group(let key): base = (catalog.indicesByGroup[key] ?? []).map { catalog.channels[$0] }
        case .all, .playlists, .sample: base = catalog.channels
        }
        let tokens = SearchNormalizer.tokens(for: query)
        guard !tokens.isEmpty else { return base }
        var result: [ChannelSummary] = []
        for (offset, channel) in base.enumerated() {
            if offset % 4096 == 0, Task.isCancelled { return nil }
            if SearchNormalizer.matches(channel.searchText, tokens: tokens) { result.append(channel) }
        }
        return result
    }

    // MARK: - Playback

    func play(_ channel: ChannelSummary) {
        playbackError = nil
        let url: URL
        do {
            url = try library.streamURL(for: channel)
        } catch {
            playbackError = "This channel's address couldn't be unlocked from the Keychain. Refresh the playlist and try again."
            return
        }
        currentRef = channel.ref
        channelListSelection = channel.id
        let playlistName = library.playlist(channel.playlistID)?.name
        let subtitle = [channel.groupName.isEmpty ? nil : channel.groupName, playlistName].compactMap { $0 }.joined(separator: " · ")
        player.play(NowPlaying(
            id: channel.id.uuidString, title: channel.name, subtitle: subtitle.isEmpty ? nil : subtitle,
            url: url, logoURL: channel.logoURL, number: channel.number, playlistID: channel.playlistID
        ))
        library.recordPlayback(channel)
    }

    /// Another player (movies/episodes) took the engine: forget the channel.
    func releasePlayer() {
        currentRef = nil
        playbackError = nil
    }

    func playSample(_ stream: TestStream) {
        playbackError = nil
        currentRef = nil
        player.play(stream)
    }

    func playNext() { step(by: 1) }

    func playPrevious() { step(by: -1) }

    private func step(by delta: Int) {
        let list = visibleChannels.isEmpty ? library.catalog.channels : visibleChannels
        guard !list.isEmpty else { return }
        guard let currentRef, let index = list.firstIndex(where: { $0.ref == currentRef }) else {
            play(delta > 0 ? list[0] : list[list.count - 1])
            return
        }
        let next = (index + delta + list.count) % list.count
        play(list[next])
    }

    func toggleFavorite(_ channel: ChannelSummary) {
        library.toggleFavorite(channel)
        if channelSection == .favorites { scheduleFilter(debounce: false) }
    }

    func toggleFavoriteForCurrent() {
        guard let channel = currentChannel else { return }
        toggleFavorite(channel)
    }
}
