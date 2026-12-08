import Foundation
import SwiftData

/// Moves Phase 0 plain-text playlist URLs (`legacySourceURL`, carried over by
/// the V1→V2 schema migration) into the Keychain and clears them from the
/// store. Idempotent: does nothing once every playlist has been migrated.
@MainActor
enum LegacySecretsMigrator {
    @discardableResult
    static func run(context: ModelContext, secrets: PlaylistSecretsStore) throws -> Int {
        let descriptor = FetchDescriptor<Playlist>(predicate: #Predicate { $0.legacySourceURL != nil })
        let legacy = try context.fetch(descriptor)
        guard !legacy.isEmpty else { return 0 }
        for playlist in legacy {
            guard let url = playlist.legacySourceURL else { continue }
            var stored = try secrets.secrets(for: playlist.id) ?? PlaylistSecrets.make(sourceURL: url)
            stored.sourceURL = url.absoluteString
            try secrets.save(stored, for: playlist.id)
            playlist.kind = url.isFileURL ? .m3uFile : .m3uURL
            playlist.sourceHint = Redactor.describe(url)
            playlist.legacySourceURL = nil
        }
        try context.save()
        return legacy.count
    }
}
