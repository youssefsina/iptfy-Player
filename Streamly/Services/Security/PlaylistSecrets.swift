import CryptoKit
import Foundation
import os

/// Everything sensitive about one playlist, stored as a single Keychain item
/// (`Playlist.credentialKey`). One item per playlist — never per channel.
struct PlaylistSecrets: Codable, Sendable, Equatable {
    /// Remote playlist URL (often embeds username/password). `nil` for local files.
    var sourceURL: String?
    /// XMLTV URLs from `x-tvg-url` / `url-tvg` (may carry credentials too).
    var epgURLs: [String] = []
    /// 256-bit key used to seal `Channel.encryptedStreamURL`.
    var encryptionKey: Data
    /// Xtream accounts: server, username and password (V3; absent for M3U).
    var xtream: XtreamLogin?

    static func make(sourceURL: URL?) -> PlaylistSecrets {
        PlaylistSecrets(
            sourceURL: sourceURL?.absoluteString,
            encryptionKey: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        )
    }

    static func make(xtream: XtreamLogin) -> PlaylistSecrets {
        var secrets = make(sourceURL: nil)
        secrets.xtream = xtream
        return secrets
    }

    var cipher: StreamURLCipher { StreamURLCipher(keyData: encryptionKey) }

    var resolvedSourceURL: URL? { sourceURL.flatMap(URL.init(string:)) }
}

// Keep secrets out of logs, `print`, `dump` and debugger descriptions.
extension PlaylistSecrets: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "PlaylistSecrets(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

enum StreamURLCipherError: Error {
    case invalidCiphertext
}

/// Seals stream URLs with AES-GCM so provider credentials embedded in them
/// (`http://host/user/pass/123.ts`) are not stored in plain text in SwiftData.
struct StreamURLCipher: Sendable {
    private let key: SymmetricKey

    init(keyData: Data) { key = SymmetricKey(data: keyData) }

    func seal(_ url: URL) throws -> Data {
        let sealed = try AES.GCM.seal(Data(url.absoluteString.utf8), using: key)
        guard let combined = sealed.combined else { throw StreamURLCipherError.invalidCiphertext }
        return combined
    }

    func open(_ data: Data) throws -> URL {
        let box = try AES.GCM.SealedBox(combined: data)
        let plain = try AES.GCM.open(box, using: key)
        guard let string = String(data: plain, encoding: .utf8), let url = URL(string: string) else {
            throw StreamURLCipherError.invalidCiphertext
        }
        return url
    }
}

/// Typed access to `PlaylistSecrets` on top of a `SecureStore`, with an
/// in-process cache so playback doesn't hit the Keychain for every channel.
final class PlaylistSecretsStore: Sendable {
    private let store: SecureStore
    private let cache = OSAllocatedUnfairLock(initialState: [UUID: PlaylistSecrets]())

    init(store: SecureStore) { self.store = store }

    static func key(for playlistID: UUID) -> String { "playlist.\(playlistID.uuidString)" }

    func secrets(for playlistID: UUID) throws -> PlaylistSecrets? {
        if let cached = cache.withLock({ $0[playlistID] }) { return cached }
        guard let json = try store.string(for: Self.key(for: playlistID)) else { return nil }
        let secrets = try JSONDecoder().decode(PlaylistSecrets.self, from: Data(json.utf8))
        cache.withLock { $0[playlistID] = secrets }
        return secrets
    }

    func save(_ secrets: PlaylistSecrets, for playlistID: UUID) throws {
        let data = try JSONEncoder().encode(secrets)
        try store.set(String(decoding: data, as: UTF8.self), for: Self.key(for: playlistID))
        cache.withLock { $0[playlistID] = secrets }
    }

    func remove(for playlistID: UUID) throws {
        cache.withLock { _ = $0.removeValue(forKey: playlistID) }
        try store.removeValue(for: Self.key(for: playlistID))
    }
}

/// `SecureStore` that never leaves memory. Used for UI tests and self-tests so
/// they don't touch the user's Keychain.
final class InMemorySecureStore: SecureStore {
    private let values = OSAllocatedUnfairLock(initialState: [String: String]())

    func set(_ value: String, for key: String) throws { values.withLock { $0[key] = value } }
    func string(for key: String) throws -> String? { values.withLock { $0[key] } }
    func removeValue(for key: String) throws { values.withLock { _ = $0.removeValue(forKey: key) } }
    var count: Int { values.withLock { $0.count } }
}

/// Removes credentials from URLs and free text before they are shown to the
/// user or written to a log.
enum Redactor {
    /// "https://example.com:8080/…" — scheme, host and port only.
    static func describe(_ url: URL) -> String {
        if url.isFileURL { return url.lastPathComponent }
        guard let host = url.host(percentEncoded: false), !host.isEmpty else { return "(invalid URL)" }
        var text = "\(url.scheme ?? "http")://\(host)"
        if let port = url.port { text += ":\(port)" }
        return text
    }

    /// Replaces anything URL-like in a message with its redacted form.
    static func scrub(_ message: String) -> String {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return message
        }
        var result = message
        let ns = message as NSString
        let matches = detector.matches(in: message, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            guard let url = match.url, let range = Range(match.range, in: result) else { continue }
            result.replaceSubrange(range, with: describe(url))
        }
        return result
    }
}
