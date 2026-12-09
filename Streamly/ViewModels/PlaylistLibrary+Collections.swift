import Foundation
import SwiftData

/// A favorite or history entry of any kind, as shown in Favorites, Recently
/// Watched and on Home. Carries display info so these screens never need to
/// load catalogs.
struct LibraryEntry: Identifiable, Hashable, Sendable {
    var id: String { "\(playlistID.uuidString)/\(key)" }
    let playlistID: UUID
    let key: String
    let kind: LibraryItemKind
    let title: String
    let subtitle: String?
    let artworkURL: URL?
    let date: Date
    var seriesKey: String? = nil

    var ref: ChannelRef { ChannelRef(playlistID: playlistID, key: key) }

    init(playlistID: UUID, key: String, kind: LibraryItemKind, title: String, subtitle: String?,
         artworkURL: URL?, date: Date = .now, seriesKey: String? = nil) {
        self.playlistID = playlistID
        self.key = key
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.artworkURL = artworkURL
        self.date = date
        self.seriesKey = seriesKey
    }

    init(_ row: Favorite) {
        self.init(playlistID: row.playlistID, key: row.channelKey, kind: LibraryItemKind(rawValue: row.kindRaw) ?? .channel,
                  title: row.channelName, subtitle: row.subtitle, artworkURL: ArtworkURL.validated(row.artworkURLString),
                  date: row.createdAt)
    }

    init(_ row: PlaybackHistory) {
        self.init(playlistID: row.playlistID, key: row.channelKey, kind: LibraryItemKind(rawValue: row.kindRaw) ?? .channel,
                  title: row.channelName, subtitle: row.subtitle, artworkURL: ArtworkURL.validated(row.artworkURLString),
                  date: row.lastWatchedAt, seriesKey: row.seriesKey)
    }

    init(_ item: CatalogItem) {
        let subtitle = [item.year.map(String.init), item.genre].compactMap { $0 }.joined(separator: " · ")
        self.init(playlistID: item.playlistID, key: item.key, kind: item.libraryKind, title: item.title,
                  subtitle: subtitle.isEmpty ? nil : subtitle, artworkURL: item.artworkURL)
    }

    init(_ channel: ChannelSummary) {
        self.init(playlistID: channel.playlistID, key: channel.key, kind: .channel, title: channel.name,
                  subtitle: channel.groupName.isEmpty ? nil : channel.groupName, artworkURL: channel.logoURL)
    }
}

/// Saved position of a movie or episode.
struct ProgressEntry: Identifiable, Hashable, Sendable {
    var id: String { "\(playlistID.uuidString)/\(key)" }
    let playlistID: UUID
    /// "m:<stream_id>" or "e:<episode_id>".
    let key: String
    let kind: LibraryItemKind
    let title: String
    let subtitle: String?
    let artworkURL: URL?
    let position: Double
    let duration: Double?
    let isFinished: Bool
    let updatedAt: Date
    let seriesKey: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    let containerExtension: String?

    var ref: ChannelRef { ChannelRef(playlistID: playlistID, key: key) }

    /// 0…1 when the duration is known.
    var fraction: Double? {
        guard let duration, duration > 0 else { return nil }
        return min(1, max(0, position / duration))
    }

    var remaining: Double? { duration.map { max(0, $0 - position) } }

    init(_ row: PlaybackProgress) {
        playlistID = row.playlistID
        key = row.contentKey
        kind = LibraryItemKind(rawValue: row.kindRaw) ?? (row.contentKey.hasPrefix("e:") ? .episode : .movie)
        title = row.title
        subtitle = row.subtitle
        artworkURL = ArtworkURL.validated(row.artworkURLString)
        position = row.positionSeconds
        duration = row.durationSeconds
        isFinished = row.isFinished
        updatedAt = row.updatedAt
        seriesKey = row.seriesKey
        seasonNumber = row.seasonNumber
        episodeNumber = row.episodeNumber
        containerExtension = row.containerExtension
    }
}

struct ProgressSnapshot: Sendable {
    var byID: [String: ProgressEntry] = [:]
    var seriesInProgress: Set<String> = []
    var seriesWatched: Set<String> = []
}

/// Thresholds of the resume system, in one place so they're easy to tune.
struct ProgressPolicy: Sendable, Equatable {
    /// Playback shorter than this (and positions before it) isn't saved as
    /// progress: an accidental click shouldn't land in Continue Watching.
    var minimumSeconds: Double = 30
    /// Past this fraction of the duration (credits) the item counts as watched.
    var completionFraction: Double = 0.95
    /// How often the position is written while playing.
    var saveInterval: Duration = .seconds(15)
    /// Periodic saves are skipped if the position moved less than this.
    var minimumChange: Double = 5
    var continueWatchingLimit = 60

    static let standard = ProgressPolicy()
}

/// A position report from the player.
struct ProgressUpdate: Sendable, Equatable {
    var playlistID: UUID
    var key: String
    var kind: LibraryItemKind
    var title: String
    var subtitle: String? = nil
    var artworkURL: URL? = nil
    var position: Double
    var duration: Double?
    /// Seconds actually played in this session (nil = unknown).
    var watchedSeconds: Double? = nil
    /// The engine reported the end of the media.
    var reachedEnd = false
    var seriesKey: String? = nil
    var seasonNumber: Int? = nil
    var episodeNumber: Int? = nil
    var containerExtension: String? = nil
}

extension PlaylistLibrary {
    // MARK: Favorites (all kinds)

    func isFavorite(key: String, playlistID: UUID) -> Bool { favoriteSet.contains(ChannelRef(playlistID: playlistID, key: key)) }

    /// Adds or removes a favorite of any kind.
    func toggleFavorite(_ entry: LibraryEntry) {
        let playlistID = entry.playlistID, key = entry.key
        if favoriteSet.contains(entry.ref) {
            try? context.delete(model: Favorite.self, where: #Predicate { $0.playlistID == playlistID && $0.channelKey == key })
            save()
            applyFavoriteRemoval(entry.ref)
        } else {
            let row = Favorite(playlistID: playlistID, channelKey: key, channelName: entry.title)
            row.kindRaw = entry.kind.rawValue
            row.artworkURLString = entry.artworkURL?.absoluteString
            row.subtitle = entry.subtitle
            context.insert(row)
            save()
            applyFavoriteInsertion(LibraryEntry(row))
        }
    }

    func removeFavorite(_ ref: ChannelRef) {
        let playlistID = ref.playlistID, key = ref.key
        try? context.delete(model: Favorite.self, where: #Predicate { $0.playlistID == playlistID && $0.channelKey == key })
        save()
        reloadFavorites()
    }

    // MARK: History (all kinds)

    /// Records that `entry` was opened for playback (newest first in Recently Watched).
    func recordPlayback(_ entry: LibraryEntry) {
        let playlistID = entry.playlistID, key = entry.key
        var descriptor = FetchDescriptor<PlaybackHistory>(predicate: #Predicate { $0.playlistID == playlistID && $0.channelKey == key })
        descriptor.fetchLimit = 1
        let row: PlaybackHistory
        if let existing = try? context.fetch(descriptor).first {
            existing.lastWatchedAt = .now
            existing.playCount += 1
            existing.channelName = entry.title
            row = existing
        } else {
            row = PlaybackHistory(playlistID: playlistID, channelKey: key, channelName: entry.title)
            context.insert(row)
        }
        row.kindRaw = entry.kind.rawValue
        row.subtitle = entry.subtitle
        row.artworkURLString = entry.artworkURL?.absoluteString
        row.seriesKey = entry.seriesKey
        save()
        trimHistory()
        reloadHistory()
    }

    func removeHistoryEntry(_ ref: ChannelRef) {
        let playlistID = ref.playlistID, key = ref.key
        try? context.delete(model: PlaybackHistory.self, where: #Predicate { $0.playlistID == playlistID && $0.channelKey == key })
        save()
        reloadHistory()
    }

    // MARK: Progress

    func reloadContinueWatching() {
        let minimum = progressPolicy.minimumSeconds
        var descriptor = FetchDescriptor<PlaybackProgress>(
            predicate: #Predicate { !$0.isFinished && $0.positionSeconds >= minimum },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = progressPolicy.continueWatchingLimit
        let enabled = Set(playlists.filter(\.isEnabled).map(\.id))
        continueWatching = ((try? context.fetch(descriptor)) ?? []).map(ProgressEntry.init).filter { enabled.contains($0.playlistID) }
    }

    /// Writes a position report. Returns whether anything was saved.
    @discardableResult
    func recordProgress(_ update: ProgressUpdate) -> Bool {
        guard update.position.isFinite, update.position >= 0 else { return false }
        let policy = progressPolicy
        let duration = update.duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let finished = update.reachedEnd || (duration.map { update.position / $0 >= policy.completionFraction } ?? false)
        let playlistID = update.playlistID, key = update.key
        var descriptor = FetchDescriptor<PlaybackProgress>(predicate: #Predicate { $0.playlistID == playlistID && $0.contentKey == key })
        descriptor.fetchLimit = 1
        let existing = try? context.fetch(descriptor).first

        if !finished {
            // Accidental playback: too short to be worth remembering.
            if existing == nil, update.position < policy.minimumSeconds { return false }
            if let watched = update.watchedSeconds, watched < policy.minimumSeconds, existing != nil,
               update.position < policy.minimumSeconds { return false }
        }

        let row: PlaybackProgress
        if let existing {
            row = existing
        } else {
            row = PlaybackProgress(playlistID: playlistID, contentKey: key, title: update.title,
                                   positionSeconds: update.position, durationSeconds: duration)
            context.insert(row)
        }
        row.title = update.title
        row.kindRaw = update.kind.rawValue
        if let duration { row.durationSeconds = duration }
        row.positionSeconds = finished ? (duration ?? update.position) : update.position
        row.isFinished = finished
        row.completedAt = finished ? .now : nil
        row.updatedAt = .now
        if let subtitle = update.subtitle { row.subtitle = subtitle }
        if let artwork = update.artworkURL { row.artworkURLString = artwork.absoluteString }
        if let seriesKey = update.seriesKey { row.seriesKey = seriesKey }
        if let season = update.seasonNumber { row.seasonNumber = season }
        if let episode = update.episodeNumber { row.episodeNumber = episode }
        if let ext = update.containerExtension { row.containerExtension = ext }
        save()
        progressRevision += 1
        reloadContinueWatching()
        return true
    }

    func progress(playlistID: UUID, key: String) -> ProgressEntry? {
        var descriptor = FetchDescriptor<PlaybackProgress>(predicate: #Predicate { $0.playlistID == playlistID && $0.contentKey == key })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor).first)?.map(ProgressEntry.init)
    }

    /// Progress of every episode of a series, by episode key.
    func episodeProgress(playlistID: UUID, seriesKey: String) -> [String: ProgressEntry] {
        let descriptor = FetchDescriptor<PlaybackProgress>(predicate: #Predicate { $0.playlistID == playlistID && $0.seriesKey == seriesKey })
        let rows = (try? context.fetch(descriptor)) ?? []
        return Dictionary(rows.map { ($0.contentKey, ProgressEntry($0)) }, uniquingKeysWith: { a, b in a.updatedAt > b.updatedAt ? a : b })
    }

    /// All saved positions, for grid badges: by "<playlist>/<key>", plus the
    /// series that have an unfinished episode.
    func progressSnapshot() -> ProgressSnapshot {
        let rows = (try? context.fetch(FetchDescriptor<PlaybackProgress>())) ?? []
        var snapshot = ProgressSnapshot()
        let minimum = progressPolicy.minimumSeconds
        for row in rows {
            let entry = ProgressEntry(row)
            snapshot.byID[entry.id] = entry
            if let seriesKey = row.seriesKey {
                let id = "\(row.playlistID.uuidString)/\(seriesKey)"
                if !row.isFinished, row.positionSeconds >= minimum { snapshot.seriesInProgress.insert(id) }
                snapshot.seriesWatched.insert(id)
            }
        }
        return snapshot
    }

    /// Removes an item from Continue Watching (forgets its position).
    func removeProgress(_ ref: ChannelRef) {
        let playlistID = ref.playlistID, key = ref.key
        try? context.delete(model: PlaybackProgress.self, where: #Predicate { $0.playlistID == playlistID && $0.contentKey == key })
        save()
        progressRevision += 1
        reloadContinueWatching()
    }

    /// Marks an item as watched (or not) without playing it.
    func setWatched(_ update: ProgressUpdate, watched: Bool) {
        if watched {
            var finished = update
            finished.reachedEnd = true
            recordProgress(finished)
        } else {
            removeProgress(ChannelRef(playlistID: update.playlistID, key: update.key))
        }
    }

    /// Where to resume, or nil to start from the beginning.
    func resumePosition(playlistID: UUID, contentKey: String) -> Double? {
        guard let entry = progress(playlistID: playlistID, key: contentKey), !entry.isFinished,
              entry.position >= progressPolicy.minimumSeconds else { return nil }
        return entry.position
    }

    // MARK: Phase 2 API (kept for compatibility)

    func saveProgress(playlistID: UUID, contentKey: String, title: String, position: Double, duration: Double?) {
        recordProgress(ProgressUpdate(playlistID: playlistID, key: contentKey, kind: contentKey.hasPrefix("e:") ? .episode : .movie,
                                      title: title, position: position, duration: duration))
    }

    func clearProgress(playlistID: UUID, contentKey: String) {
        removeProgress(ChannelRef(playlistID: playlistID, key: contentKey))
    }
}
