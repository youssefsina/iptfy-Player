import Foundation
import SwiftData

// The current schema is V4. Never edit a shipped StreamlySchemaVn: copy it to
// Vn+1, move these typealiases, add a stage to StreamlyMigrationPlan and a
// migration test (MigrationTests).
typealias Playlist = StreamlySchemaV4.Playlist
typealias ChannelGroup = StreamlySchemaV4.ChannelGroup
typealias Channel = StreamlySchemaV4.Channel
typealias Favorite = StreamlySchemaV4.Favorite
typealias PlaybackHistory = StreamlySchemaV4.PlaybackHistory
typealias ContentCategory = StreamlySchemaV4.ContentCategory
typealias Movie = StreamlySchemaV4.Movie
typealias Series = StreamlySchemaV4.Series
typealias PlaybackProgress = StreamlySchemaV4.PlaybackProgress

enum PlaylistKind: String, Codable, Sendable, CaseIterable {
    case m3uURL
    case m3uFile
    /// A single direct stream (e.g. an HLS URL) added as one channel.
    case directStream
    /// An Xtream Codes–compatible account (server URL + username + password).
    case xtream

    var displayName: String {
        switch self {
        case .m3uURL: "M3U URL"
        case .m3uFile: "Local M3U file"
        case .directStream: "Direct stream"
        case .xtream: "Xtream Codes"
        }
    }

    /// Short badge text for lists.
    var badge: String {
        switch self {
        case .m3uURL: "M3U"
        case .m3uFile: "File"
        case .directStream: "Stream"
        case .xtream: "Xtream"
        }
    }

    var symbolName: String {
        switch self {
        case .m3uURL: "link"
        case .m3uFile: "doc.text"
        case .directStream: "dot.radiowaves.left.and.right"
        case .xtream: "person.badge.key"
        }
    }

    var isRemote: Bool { self != .m3uFile }
}

enum PlaylistStatus: String, Codable, Sendable {
    case idle, importing, ready, failed
}

/// Movies vs series (categories and catalog rows of Xtream accounts).
enum ContentKind: String, Codable, Sendable, CaseIterable {
    case movie, series
}

/// What a favorite, history entry or progress row refers to. Keys are
/// per playlist and never collide across kinds: M3U channels "tvg|name",
/// Xtream channels "x:<id>", movies "m:<id>", series "s:<id>", episodes "e:<id>".
enum LibraryItemKind: String, Codable, Sendable, CaseIterable {
    case channel, movie, series, episode
}

enum StreamlyMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [StreamlySchemaV1.self, StreamlySchemaV2.self, StreamlySchemaV3.self, StreamlySchemaV4.self]
    }

    /// Every stage so far only adds entities/attributes with defaults (and
    /// V1→V2 makes `sourceURL` optional), so lightweight stages suffice.
    /// Side effects such as Keychain writes (`LegacySecretsMigrator`) run
    /// after the container opens, not inside a stage.
    static var stages: [MigrationStage] { [migrateV1toV2, migrateV2toV3, migrateV3toV4] }

    static var migrateV1toV2: MigrationStage {
        .lightweight(fromVersion: StreamlySchemaV1.self, toVersion: StreamlySchemaV2.self)
    }

    static var migrateV2toV3: MigrationStage {
        .lightweight(fromVersion: StreamlySchemaV2.self, toVersion: StreamlySchemaV3.self)
    }

    static var migrateV3toV4: MigrationStage {
        .lightweight(fromVersion: StreamlySchemaV3.self, toVersion: StreamlySchemaV4.self)
    }
}
