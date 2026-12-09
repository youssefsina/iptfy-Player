import Foundation

/// An episode with its season, as shown and played.
struct EpisodeItem: Identifiable, Hashable, Sendable {
    var id: String { episode.id }
    let seasonNumber: Int
    /// Position within the season (1-based), used when the provider has no
    /// usable episode number.
    let position: Int
    let episode: XtreamEpisode

    var key: String { "e:\(episode.id)" }
    /// The provider's number when present, else the position.
    var displayNumber: Int { episode.episodeNumber.flatMap { $0 > 0 ? $0 : nil } ?? position }
    var code: String { seasonNumber == 0 ? "Special \(displayNumber)" : "S\(seasonNumber) · E\(displayNumber)" }

    func hash(into hasher: inout Hasher) { hasher.combine(episode.id) }
}

/// A season as shown in the selector.
struct SeasonItem: Identifiable, Hashable, Sendable {
    var id: Int { number }
    let number: Int
    let title: String
    let overview: String?
    let coverURL: URL?
    let episodes: [EpisodeItem]

    func hash(into hasher: inout Hasher) { hasher.combine(number) }
}

/// What the series' primary button does.
struct SeriesPlayTarget: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case start
        case resume
        case next
        case rewatch
    }
    let action: Action
    let episode: EpisodeItem
    let position: Double?

    var title: String {
        switch action {
        case .start: "Start Watching"
        case .resume: "Continue \(episode.code)"
        case .next: "Play \(episode.code)"
        case .rewatch: "Watch Again"
        }
    }
}

/// Season/episode ordering, next/previous and resume logic. Provider data
/// is untrusted: seasons and episodes may be missing, duplicated, unnumbered
/// or out of order, and specials (season 0) are optional.
enum EpisodeNavigator {
    /// Regular seasons ascending, then specials. Within a season: by episode
    /// number when given, else provider order; duplicate ids are dropped;
    /// seasons with no episodes are dropped.
    nonisolated static func seasons(from info: XtreamSeriesInfo) -> [SeasonItem] {
        var seen = Set<String>()
        var result: [SeasonItem] = []
        let ordered = info.seasons.sorted { lhs, rhs in
            switch (lhs.number == 0, rhs.number == 0) {
            case (true, false): return false
            case (false, true): return true
            default: return lhs.number < rhs.number
            }
        }
        for season in ordered {
            let indexed = season.episodes.enumerated().filter { seen.insert($0.element.id).inserted }
            let sorted = indexed.sorted { a, b in
                let na = a.element.episodeNumber.flatMap { $0 > 0 ? $0 : nil }
                let nb = b.element.episodeNumber.flatMap { $0 > 0 ? $0 : nil }
                switch (na, nb) {
                case let (x?, y?) where x != y: return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.offset < b.offset
                }
            }
            let episodes = sorted.enumerated().map { EpisodeItem(seasonNumber: season.number, position: $0.offset + 1, episode: $0.element.element) }
            guard !episodes.isEmpty else { continue }
            let title = season.number == 0 ? "Specials" : (season.name.flatMap { $0.isEmpty ? nil : $0 } ?? "Season \(season.number)")
            result.append(SeasonItem(number: season.number, title: title, overview: season.overview,
                                     coverURL: ArtworkURL.validated(season.coverURL), episodes: episodes))
        }
        return result
    }

    /// The episode after `episodeID`. Regular episodes continue into the
    /// next season; the last regular episode has no next (specials aren't
    /// auto-played after a finale). Specials continue within specials.
    nonisolated static func next(after episodeID: String, in seasons: [SeasonItem]) -> EpisodeItem? {
        guard let (seasonIndex, episodeIndex) = locate(episodeID, in: seasons) else { return nil }
        let season = seasons[seasonIndex]
        if episodeIndex + 1 < season.episodes.count { return season.episodes[episodeIndex + 1] }
        if season.number == 0 { return nil }
        return seasons[(seasonIndex + 1)...].first { $0.number != 0 }?.episodes.first
    }

    nonisolated static func previous(before episodeID: String, in seasons: [SeasonItem]) -> EpisodeItem? {
        guard let (seasonIndex, episodeIndex) = locate(episodeID, in: seasons) else { return nil }
        let season = seasons[seasonIndex]
        if episodeIndex > 0 { return season.episodes[episodeIndex - 1] }
        if season.number == 0 { return nil }
        return seasons[..<seasonIndex].last { $0.number != 0 }?.episodes.last
    }

    nonisolated static func episode(_ episodeID: String, in seasons: [SeasonItem]) -> EpisodeItem? {
        locate(episodeID, in: seasons).map { seasons[$0.0].episodes[$0.1] }
    }

    private nonisolated static func locate(_ episodeID: String, in seasons: [SeasonItem]) -> (Int, Int)? {
        for (s, season) in seasons.enumerated() {
            if let e = season.episodes.firstIndex(where: { $0.episode.id == episodeID }) { return (s, e) }
        }
        return nil
    }

    /// The primary action: resume the most recent unfinished episode, else
    /// play the one after the most recently finished, else start (or rewatch).
    nonisolated static func playTarget(seasons: [SeasonItem], progress: [String: ProgressEntry],
                                       minimumSeconds: Double = ProgressPolicy.standard.minimumSeconds) -> SeriesPlayTarget? {
        guard let first = seasons.first(where: { $0.number != 0 })?.episodes.first ?? seasons.first?.episodes.first else { return nil }
        let known = progress.values
            .filter { entry in episode(String(entry.key.dropFirst(2)), in: seasons) != nil }
            .sorted { $0.updatedAt > $1.updatedAt }
        guard let latest = known.first, let latestEpisode = episode(String(latest.key.dropFirst(2)), in: seasons) else {
            return SeriesPlayTarget(action: .start, episode: first, position: nil)
        }
        if !latest.isFinished, latest.position >= minimumSeconds {
            return SeriesPlayTarget(action: .resume, episode: latestEpisode, position: latest.position)
        }
        if latest.isFinished {
            if let next = next(after: latestEpisode.episode.id, in: seasons) {
                let nextProgress = progress[next.key]
                let resume = nextProgress.flatMap { !$0.isFinished && $0.position >= minimumSeconds ? $0.position : nil }
                return SeriesPlayTarget(action: resume == nil ? .next : .resume, episode: next, position: resume)
            }
            return SeriesPlayTarget(action: .rewatch, episode: first, position: nil)
        }
        return SeriesPlayTarget(action: .resume, episode: latestEpisode, position: nil)
    }
}
