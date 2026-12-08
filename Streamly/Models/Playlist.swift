import Foundation
import SwiftData

/// A user-added IPTV source (M3U URL or Xtream server).
///
/// Secrets (passwords, tokens) are never stored here: they live in the
/// Keychain via `SecureStore`, keyed by `credentialKey`.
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

    var credentialKey: String { "playlist.\(id.uuidString)" }
}
