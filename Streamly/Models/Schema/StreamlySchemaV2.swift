import Foundation
import SwiftData

/// Phase 1 schema: playlists, channels, groups, favorites and history.
///
/// Design notes
/// - Channels and groups reference their playlist through `playlistID` (a
///   plain indexed-by-scan foreign key) instead of a SwiftData relationship.
///   With 100k channels this lets us use `ModelContext.delete(model:where:)`
///   batch deletes and generation swaps without faulting every object.
/// - `generation` makes refreshes atomic: a refresh writes channels with
///   `playlist.currentGeneration + 1` and only switches over (and deletes the
///   old generation) once the whole import succeeded.
/// - Favorites and history are keyed by `(playlistID, channelKey)` where
///   `channelKey` is a stable identity derived from provider metadata, so they
///   survive refreshes that recreate every `Channel` row.
/// - No secrets here. Source URLs, EPG URLs and the per-playlist key used to
///   encrypt `Channel.encryptedStreamURL` live in the Keychain
///   (`PlaylistSecretsStore`).
/// - All new attributes have inline defaults so future lightweight migrations
///   stay possible.
enum StreamlySchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Playlist.self, ChannelGroup.self, Channel.self, Favorite.self, PlaybackHistory.self]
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
        /// Phase 0 stored the source URL in plain text. It is carried over by
        /// the V1→V2 migration and then moved into the Keychain by
        /// `LegacySecretsMigrator`, which clears this field.
        @Attribute(originalName: "sourceURL") var legacySourceURL: URL?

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
        /// Stable identity across refreshes (see `ChannelIdentity`).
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
        /// AES-GCM sealed stream URL; the key is in the Keychain.
        var encryptedStreamURL: Data

        init(
            playlistID: UUID, generation: Int, stableKey: String, name: String, searchText: String,
            number: Int?, groupName: String, logoURLString: String?, tvgID: String?, tvgName: String?,
            sortIndex: Int, encryptedStreamURL: Data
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
        }
    }

    @Model
    final class Favorite {
        @Attribute(.unique) var id: UUID
        var playlistID: UUID
        var channelKey: String
        /// Snapshot for display if the channel disappears after a refresh.
        var channelName: String
        var createdAt: Date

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

        init(playlistID: UUID, channelKey: String, channelName: String, lastWatchedAt: Date = .now) {
            self.id = UUID()
            self.playlistID = playlistID
            self.channelKey = channelKey
            self.channelName = channelName
            self.lastWatchedAt = lastWatchedAt
            self.playCount = 1
        }
    }
}

typealias Playlist = StreamlySchemaV2.Playlist
typealias ChannelGroup = StreamlySchemaV2.ChannelGroup
typealias Channel = StreamlySchemaV2.Channel
typealias Favorite = StreamlySchemaV2.Favorite
typealias PlaybackHistory = StreamlySchemaV2.PlaybackHistory

enum PlaylistKind: String, Codable, Sendable, CaseIterable {
    case m3uURL
    case m3uFile
    /// A single direct stream (e.g. an HLS URL) added as one channel.
    case directStream
    // Reserved for Phase 3: case xtream

    var displayName: String {
        switch self {
        case .m3uURL: "M3U URL"
        case .m3uFile: "Local M3U file"
        case .directStream: "Direct stream"
        }
    }

    var symbolName: String {
        switch self {
        case .m3uURL: "link"
        case .m3uFile: "doc.text"
        case .directStream: "dot.radiowaves.left.and.right"
        }
    }
}

enum PlaylistStatus: String, Codable, Sendable {
    case idle, importing, ready, failed
}

enum StreamlyMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [StreamlySchemaV1.self, StreamlySchemaV2.self] }

    /// V1→V2 only adds entities/attributes with defaults and makes `sourceURL`
    /// optional (renamed `legacySourceURL`), so a lightweight stage suffices.
    /// Secrets are moved out of the store afterwards by `LegacySecretsMigrator`
    /// (side effects such as Keychain writes don't belong in a migration stage).
    static var stages: [MigrationStage] { [migrateV1toV2] }

    static var migrateV1toV2: MigrationStage {
        .lightweight(fromVersion: StreamlySchemaV1.self, toVersion: StreamlySchemaV2.self)
    }
}
