import Foundation
import SwiftData

/// Phase 0 schema, frozen. Never edit a shipped schema version: add a new
/// `StreamlySchemaVn` and a migration stage in `StreamlyMigrationPlan` instead.
enum StreamlySchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Playlist.self] }

    @Model
    final class Playlist {
        @Attribute(.unique) var id: UUID
        var name: String
        var sourceURL: URL
        var createdAt: Date

        init(id: UUID = UUID(), name: String, sourceURL: URL, createdAt: Date = .now) {
            self.id = id
            self.name = name
            self.sourceURL = sourceURL
            self.createdAt = createdAt
        }
    }
}
