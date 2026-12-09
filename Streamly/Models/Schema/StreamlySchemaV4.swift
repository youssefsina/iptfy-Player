import Foundation
import SwiftData

/// Phase 3 schema: Movies & Series library (favorites, history and resume
/// for every kind of content).
///
/// Changes from V3 (all additive, lightweight migration):
/// - `Favorite`, `PlaybackHistory`: `kindRaw` (`LibraryItemKind`, default
///   "channel" so existing rows stay Live TV entries), display artwork and
///   subtitle; history also gets `seriesKey` for episodes.
/// - `PlaybackProgress`: kind, series/season/episode identifiers, artwork,
///   container extension (to rebuild an episode URL from Continue Watching)
///   and `completedAt`.
/// - `Movie`: `encryptedStreamURL` for movies classified from M3U playlists
///   (sealed like channel URLs; nil for Xtream, whose URLs are built at play time).
///
/// Every new attribute has an inline default or is optional.
enum StreamlySchemaV4: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Playlist.self, ChannelGroup.self, Channel.self, Favorite.self, PlaybackHistory.self,
         ContentCategory.self, Movie.self, Series.self, PlaybackProgress.self]
    }

    @Model
    final class Playlist {
        @Attribute(.unique) var id: UUID
        var name: String
        var createdAt: Date
        /// `PlaylistKind.rawValue`.
        var kindRaw: String = PlaylistKind.m3uURL.rawValue
        /// Non-secret description of the source (host name or file name).
        var sourceHint: String = ""
        var isEnabled: Bool = true
        var sortOrder: Int = 0
        /// `PlaylistStatus.rawValue`.
        var statusRaw: String = PlaylistStatus.idle.rawValue
        /// User-facing, already sanitized (never contains URLs or credentials).
        var lastErrorMessage: String?
        var lastRefreshedAt: Date?
        var channelCount: Int = 0
        var groupCount: Int = 0
        var lastSkippedCount: Int = 0
        var lastDuplicateCount: Int = 0
        var hasEPGSource: Bool = false
        var currentGeneration: Int = 0
        /// Security-scoped bookmark for local playlists, used for refresh.
        var localFileBookmark: Data?
        @Attribute(originalName: "sourceURL") var legacySourceURL: URL?

        // MARK: V3 — Xtream account snapshot (as reported by the provider; nil = not supplied)
        var accountStatus: String?
        var accountExpiresAt: Date?
        var accountCreatedAt: Date?
        var accountIsTrial: Bool?
        var accountMaxConnections: Int?
        var accountActiveConnections: Int?
        /// Comma-separated, e.g. "m3u8,ts".
        var accountOutputFormats: String?
        var serverTimezone: String?
        /// When the account information above was last fetched.
        var accountCheckedAt: Date?
        /// Output used for live streams ("ts" or "m3u8").
        var liveOutputFormat: String = "ts"
        var movieCount: Int = 0
        var seriesCount: Int = 0
        var movieCategoryCount: Int = 0
        var seriesCategoryCount: Int = 0
        /// Catalogs the provider exposes, "live,movies,series" (`XtreamCapabilities.raw`).
        var xtreamCapabilities: String?

        init(
            id: UUID = UUID(),
            name: String,
            kind: PlaylistKind,
            sourceHint: String,
            createdAt: Date = .now
        ) {
            self.id = id
            self.name = name
            self.kindRaw = kind.rawValue
            self.sourceHint = sourceHint
            self.createdAt = createdAt
        }

        var credentialKey: String { "playlist.\(id.uuidString)" }

        var kind: PlaylistKind {
            get { PlaylistKind(rawValue: kindRaw) ?? .m3uURL }
            set { kindRaw = newValue.rawValue }
        }

        var status: PlaylistStatus {
            get { PlaylistStatus(rawValue: statusRaw) ?? .idle }
            set { statusRaw = newValue.rawValue }
        }
    }

    @Model
    final class ChannelGroup {
        var id: UUID = UUID()
        var playlistID: UUID
        var generation: Int
        var name: String
        var sortIndex: Int
        var channelCount: Int

        init(playlistID: UUID, generation: Int, name: String, sortIndex: Int, channelCount: Int) {
            self.playlistID = playlistID
            self.generation = generation
            self.name = name
            self.sortIndex = sortIndex
            self.channelCount = channelCount
        }
    }

    @Model
    final class Channel {
        var id: UUID = UUID()
        var playlistID: UUID
        var generation: Int
        /// Stable identity across refreshes (see `ChannelIdentity`); "x:<stream_id>" for Xtream.
        var stableKey: String
        var name: String
        /// Pre-folded text used for local search (name, number, group).
        var searchText: String
        var number: Int?
        /// Empty string means "Uncategorized".
        var groupName: String
        var logoURLString: String?
        var tvgID: String?
        var tvgName: String?
        var sortIndex: Int
        /// AES-GCM sealed stream URL (M3U); empty for Xtream channels.
        var encryptedStreamURL: Data
        /// V3: Xtream `stream_id`; the URL is built when the channel is played.
        var xtreamStreamID: Int?
        /// V3: container/extension override for this stream, if the provider gives one.
        var streamExtension: String?

        init(
            playlistID: UUID, generation: Int, stableKey: String, name: String, searchText: String,
            number: Int?, groupName: String, logoURLString: String?, tvgID: String?, tvgName: String?,
            sortIndex: Int, encryptedStreamURL: Data, xtreamStreamID: Int? = nil, streamExtension: String? = nil
        ) {
            self.playlistID = playlistID
            self.generation = generation
            self.stableKey = stableKey
            self.name = name
            self.searchText = searchText
            self.number = number
            self.groupName = groupName
            self.logoURLString = logoURLString
            self.tvgID = tvgID
            self.tvgName = tvgName
            self.sortIndex = sortIndex
            self.encryptedStreamURL = encryptedStreamURL
            self.xtreamStreamID = xtreamStreamID
            self.streamExtension = streamExtension
        }
    }

    @Model
    final class Favorite {
        @Attribute(.unique) var id: UUID
        var playlistID: UUID
        var channelKey: String
        var channelName: String
        var createdAt: Date
        /// V4: `LibraryItemKind.rawValue` ("channel", "movie", "series", "episode").
        var kindRaw: String = "channel"
        /// V4: artwork shown in Favorites/Home (provider URL, non-secret).
        var artworkURLString: String?
        /// V4: e.g. year or genre.
        var subtitle: String?

        init(playlistID: UUID, channelKey: String, channelName: String, createdAt: Date = .now) {
            self.id = UUID()
            self.playlistID = playlistID
            self.channelKey = channelKey
            self.channelName = channelName
            self.createdAt = createdAt
        }
    }

    @Model
    final class PlaybackHistory {
        @Attribute(.unique) var id: UUID
        var playlistID: UUID
        var channelKey: String
        var channelName: String
        var lastWatchedAt: Date
        var playCount: Int
        /// V4: `LibraryItemKind.rawValue`.
        var kindRaw: String = "channel"
        var artworkURLString: String?
        var subtitle: String?
        /// V4: "s:<series_id>" for episodes.
        var seriesKey: String?

        init(playlistID: UUID, channelKey: String, channelName: String, lastWatchedAt: Date = .now) {
            self.id = UUID()
            self.playlistID = playlistID
            self.channelKey = channelKey
            self.channelName = channelName
            self.lastWatchedAt = lastWatchedAt
            self.playCount = 1
        }
    }

    /// A movie or series category of an Xtream account.
    @Model
    final class ContentCategory {
        var id: UUID = UUID()
        var playlistID: UUID
        var generation: Int
        /// `ContentKind.rawValue`.
        var kindRaw: String
        /// Provider `category_id` (opaque string).
        var categoryID: String
        var name: String
        var sortIndex: Int
        var itemCount: Int = 0

        init(playlistID: UUID, generation: Int, kind: ContentKind, categoryID: String, name: String, sortIndex: Int, itemCount: Int) {
            self.playlistID = playlistID
            self.generation = generation
            self.kindRaw = kind.rawValue
            self.categoryID = categoryID
            self.name = name
            self.sortIndex = sortIndex
            self.itemCount = itemCount
        }
    }

    /// Catalog row of a movie (list metadata only; details are fetched on demand).
    @Model
    final class Movie {
        var id: UUID = UUID()
        var playlistID: UUID
        var generation: Int
        /// "m:<stream_id>" — stable across syncs.
        var stableKey: String
        var streamID: Int
        var name: String
        var searchText: String
        var categoryID: String?
        var posterURLString: String?
        var rating: Double?
        var year: Int?
        var addedAt: Date?
        var containerExtension: String?
        var sortIndex: Int
        /// V4: AES-GCM sealed URL of a movie classified from an M3U playlist;
        /// nil for Xtream movies (built at play time from the Keychain).
        var encryptedStreamURL: Data?

        init(playlistID: UUID, generation: Int, streamID: Int, name: String, searchText: String, categoryID: String?,
             posterURLString: String?, rating: Double?, year: Int?, addedAt: Date?, containerExtension: String?, sortIndex: Int) {
            self.playlistID = playlistID
            self.generation = generation
            self.stableKey = "m:\(streamID)"
            self.streamID = streamID
            self.name = name
            self.searchText = searchText
            self.categoryID = categoryID
            self.posterURLString = posterURLString
            self.rating = rating
            self.year = year
            self.addedAt = addedAt
            self.containerExtension = containerExtension
            self.sortIndex = sortIndex
        }
    }

    /// Catalog row of a series (seasons and episodes are fetched on demand).
    @Model
    final class Series {
        var id: UUID = UUID()
        var playlistID: UUID
        var generation: Int
        /// "s:<series_id>" — stable across syncs.
        var stableKey: String
        var seriesID: Int
        var name: String
        var searchText: String
        var categoryID: String?
        var coverURLString: String?
        var backdropURLString: String?
        var plot: String?
        var cast: String?
        var director: String?
        var genre: String?
        var releaseDate: String?
        var year: Int?
        var rating: Double?
        var lastModified: Date?
        var sortIndex: Int

        init(playlistID: UUID, generation: Int, seriesID: Int, name: String, searchText: String, categoryID: String?,
             coverURLString: String?, backdropURLString: String?, plot: String?, cast: String?, director: String?,
             genre: String?, releaseDate: String?, year: Int?, rating: Double?, lastModified: Date?, sortIndex: Int) {
            self.playlistID = playlistID
            self.generation = generation
            self.stableKey = "s:\(seriesID)"
            self.seriesID = seriesID
            self.name = name
            self.searchText = searchText
            self.categoryID = categoryID
            self.coverURLString = coverURLString
            self.backdropURLString = backdropURLString
            self.plot = plot
            self.cast = cast
            self.director = director
            self.genre = genre
            self.releaseDate = releaseDate
            self.year = year
            self.rating = rating
            self.lastModified = lastModified
            self.sortIndex = sortIndex
        }
    }

    /// Resume position of a movie or episode, keyed like favorites so it
    /// survives syncs ("m:<id>", "e:<episode_id>").
    @Model
    final class PlaybackProgress {
        @Attribute(.unique) var id: UUID
        var playlistID: UUID
        var contentKey: String
        var title: String
        var positionSeconds: Double
        var durationSeconds: Double?
        var isFinished: Bool = false
        var updatedAt: Date
        /// V4: `LibraryItemKind.rawValue` ("movie" or "episode").
        var kindRaw: String = "movie"
        /// V4: "s:<series_id>" for episodes.
        var seriesKey: String?
        var seasonNumber: Int?
        var episodeNumber: Int?
        var subtitle: String?
        var artworkURLString: String?
        /// V4: needed to rebuild an episode's URL from Continue Watching.
        var containerExtension: String?
        var completedAt: Date?

        init(playlistID: UUID, contentKey: String, title: String, positionSeconds: Double, durationSeconds: Double?, updatedAt: Date = .now) {
            self.id = UUID()
            self.playlistID = playlistID
            self.contentKey = contentKey
            self.title = title
            self.positionSeconds = positionSeconds
            self.durationSeconds = durationSeconds
            self.updatedAt = updatedAt
        }
    }
}
