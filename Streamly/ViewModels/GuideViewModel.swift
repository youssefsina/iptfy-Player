import Foundation
import Observation

/// TV guide state for every enabled playlist: cached guides, background
/// refresh, now/next lookups for Live TV and the TV Guide screen.
/// Shows only what the provider supplies; channels without data say so.
@MainActor
@Observable
final class GuideViewModel {
    private(set) var guides: [UUID: EPGGuide] = [:]
    private(set) var statuses: [UUID: EPGStatus] = [:]
    /// Current time for progress bars; ticks every 30 s while the app runs.
    private(set) var now = Date()
    /// Increments when any guide changes (views key caches on it).
    private(set) var revision = 0
    /// Short EPG fetched on demand for Xtream channels the full guide lacks.
    private(set) var shortSchedules: [ChannelRef: [EPGProgram]] = [:]

    @ObservationIgnored let library: PlaylistLibrary
    @ObservationIgnored private let loader: EPGLoading
    @ObservationIgnored private let cache: EPGCache?
    @ObservationIgnored private let clock: @MainActor () -> Date
    /// Hours between automatic refreshes (0 = manual only).
    @ObservationIgnored var refreshIntervalHours: () -> Int = { 12 }
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var channelIDs: [UUID: String?] = [:]
    @ObservationIgnored private var shortRequested: [ChannelRef: Date] = [:]
    @ObservationIgnored private var started = false

    init(library: PlaylistLibrary, loader: EPGLoading, cache: EPGCache?, clock: @escaping @MainActor () -> Date = { Date() }) {
        self.library = library
        self.loader = loader
        self.cache = cache
        self.clock = clock
        now = clock()
    }

    // MARK: Lifecycle

    /// Loads cached guides, then refreshes stale ones in the background.
    func start() {
        guard !started else { return }
        started = true
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                self.now = self.clock()
                // Hourly staleness check (cheap: dates only).
                if Calendar.current.component(.minute, from: self.now) == 0 { self.refreshStale() }
            }
        }
        Task { await loadCachesAndRefresh() }
    }

    func loadCachesAndRefresh() async {
        for playlist in library.playlists where playlist.isEnabled && guides[playlist.id] == nil {
            if let cached = await cache?.read(playlist.id) {
                guides[playlist.id] = cached
                statuses[playlist.id] = Self.status(for: cached)
                bump()
            }
        }
        refreshStale()
    }

    /// Re-downloads guides older than the refresh interval (or missing).
    func refreshStale() {
        let hours = refreshIntervalHours()
        for playlist in library.playlists where playlist.isEnabled && playlist.currentGeneration > 0 {
            if let guide = guides[playlist.id] {
                guard hours > 0, clock().timeIntervalSince(guide.fetchedAt) >= Double(hours) * 3600 else { continue }
            } else if case .failed = statuses[playlist.id] {
                // Don't retry a failing source automatically within the interval.
                continue
            } else if hours == 0, statuses[playlist.id] != nil {
                continue
            }
            refresh(playlist.id)
        }
    }

    func refreshAll() {
        for playlist in library.playlists where playlist.isEnabled && playlist.currentGeneration > 0 {
            refresh(playlist.id)
        }
    }

    /// Downloads one playlist's guide (one at a time per playlist).
    func refresh(_ playlistID: UUID) {
        guard tasks[playlistID] == nil else { return }
        let urls = library.epgURLs(for: playlistID)
        guard !urls.isEmpty else {
            statuses[playlistID] = .noSource
            return
        }
        let filter = library.epgFilter(for: playlistID, now: clock())
        // Channels not loaded yet: wait for the catalog (`catalogChanged`).
        guard filter.channelIDs?.isEmpty == false || !filter.channelNames.isEmpty else { return }
        let request = EPGRequest(playlistID: playlistID, urls: urls, filter: filter)
        statuses[playlistID] = .loading
        tasks[playlistID] = Task { [weak self, loader, cache] in
            do {
                let guide = try await loader.load(request)
                await cache?.write(guide, for: playlistID)
                guard let self else { return }
                self.guides[playlistID] = guide
                self.statuses[playlistID] = Self.status(for: guide)
                self.bump()
            } catch is CancellationError {
                self?.statuses[playlistID] = self?.guides[playlistID].map(Self.status) ?? nil
            } catch {
                // Keep the cached guide; report the failure.
                self?.statuses[playlistID] = .failed(error.localizedDescription)
            }
            self?.tasks[playlistID] = nil
        }
    }

    /// Forgets a deleted playlist's guide.
    func remove(_ playlistID: UUID) {
        tasks[playlistID]?.cancel()
        tasks[playlistID] = nil
        guides[playlistID] = nil
        statuses[playlistID] = nil
        cache?.remove(playlistID)
        bump()
    }

    /// Call when the channel catalog changes (ids may map differently).
    func catalogChanged() {
        bump()
        if started { refreshStale() }
    }

    private func bump() {
        channelIDs = [:]
        revision += 1
    }

    private static func status(for guide: EPGGuide) -> EPGStatus {
        guide.isEmpty ? .empty(fetchedAt: guide.fetchedAt)
            : .loaded(channels: guide.channelCount, programs: guide.programCount, fetchedAt: guide.fetchedAt)
    }

    // MARK: Lookups

    var isLoading: Bool { statuses.values.contains(.loading) }

    var hasAnyGuide: Bool { guides.values.contains { !$0.isEmpty } || !shortSchedules.isEmpty }

    private func guideChannelID(_ channel: ChannelSummary) -> String? {
        if let cached = channelIDs[channel.id] { return cached }
        let id = guides[channel.playlistID]?.channelID(tvgID: channel.tvgID, names: [channel.tvgName, channel.name].compactMap { $0 })
        channelIDs[channel.id] = .some(id)
        return id
    }

    func hasSchedule(_ channel: ChannelSummary) -> Bool {
        guideChannelID(channel) != nil || shortSchedules[channel.ref]?.isEmpty == false
    }

    func nowNext(_ channel: ChannelSummary, at date: Date? = nil) -> (now: EPGProgram?, next: EPGProgram?) {
        let date = date ?? now
        if let id = guideChannelID(channel), let guide = guides[channel.playlistID] {
            return guide.nowNext(id, at: date)
        }
        guard let list = shortSchedules[channel.ref] else { return (nil, nil) }
        let index = list.firstIndex { $0.end > date }
        guard let index else { return (nil, nil) }
        if list[index].contains(date) { return (list[index], index + 1 < list.count ? list[index + 1] : nil) }
        return (nil, list[index])
    }

    func programs(_ channel: ChannelSummary, from start: Date, to end: Date) -> [EPGProgram] {
        if let id = guideChannelID(channel), let guide = guides[channel.playlistID] {
            return Array(guide.programs(id, from: start, to: end))
        }
        return (shortSchedules[channel.ref] ?? []).filter { $0.end > start && $0.start < end }
    }

    /// Fetches an Xtream channel's short EPG when the full guide has nothing
    /// for it. At most once every 15 minutes per channel.
    func loadShortScheduleIfNeeded(_ channel: ChannelSummary) {
        guard let streamID = channel.xtreamStreamID, guideChannelID(channel) == nil else { return }
        let ref = channel.ref
        if let last = shortRequested[ref], clock().timeIntervalSince(last) < 15 * 60 { return }
        shortRequested[ref] = clock()
        guard let client = library.xtreamClient(for: channel.playlistID) else { return }
        Task { [weak self] in
            guard let entries = try? await client.shortEPG(streamID: streamID, limit: 8) else { return }
            let programs = entries.compactMap { entry -> EPGProgram? in
                guard let start = entry.start, let end = entry.end, end > start else { return nil }
                return EPGProgram(start: start, end: end, title: entry.title, summary: entry.description)
            }.sorted { $0.start < $1.start }
            guard let self, !programs.isEmpty else { return }
            self.shortSchedules[ref] = programs
            self.revision += 1
        }
    }

    // MARK: Summary for the UI

    /// Overall state across enabled playlists, for empty/error states.
    var overallStatus: EPGStatus {
        let enabled = library.playlists.filter(\.isEnabled).map(\.id)
        let values = enabled.compactMap { statuses[$0] }
        if values.contains(.loading) { return .loading }
        if let loaded = values.first(where: { if case .loaded = $0 { true } else { false } }) { return loaded }
        if let failed = values.first(where: { if case .failed = $0 { true } else { false } }) { return failed }
        if let empty = values.first(where: { if case .empty = $0 { true } else { false } }) { return empty }
        return .noSource
    }

    var lastUpdated: Date? { guides.values.map(\.fetchedAt).max() }
}
