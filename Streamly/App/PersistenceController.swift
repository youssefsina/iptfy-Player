import Foundation
import SwiftData

enum PersistenceController {
    /// Current schema. To change models: copy the latest `StreamlySchemaVn`
    /// to a new version, update the typealiases, and append a stage to
    /// `StreamlyMigrationPlan` (see CLAUDE.md).
    static var schema: Schema { Schema(versionedSchema: StreamlySchemaV2.self) }

    /// - Parameters:
    ///   - inMemory: ephemeral store (tests, UI tests, self-tests).
    ///   - url: explicit on-disk location; `nil` uses SwiftData's default store.
    static func makeContainer(inMemory: Bool = false, url: URL? = nil) -> ModelContainer {
        do {
            return try makeContainerThrowing(inMemory: inMemory, url: url)
        } catch {
            fatalError("Failed to create SwiftData ModelContainer: \(error)")
        }
    }

    static func makeContainerThrowing(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let configuration: ModelConfiguration
        if let url, !inMemory {
            configuration = ModelConfiguration(schema: schema, url: url)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        }
        return try ModelContainer(
            for: schema,
            migrationPlan: StreamlyMigrationPlan.self,
            configurations: [configuration]
        )
    }
}
