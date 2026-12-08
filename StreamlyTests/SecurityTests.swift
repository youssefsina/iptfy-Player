import Foundation
import SwiftData
import Testing
@testable import Streamly

@MainActor
struct SecurityTests {
    @Test func cipherRoundTripsAndDetectsTampering() throws {
        let secrets = PlaylistSecrets.make(sourceURL: nil)
        let url = URL(string: "http://host.example.com:8080/user/pass/123.ts")!
        let sealed = try secrets.cipher.seal(url)
        #expect(try secrets.cipher.open(sealed) == url)

        var tampered = sealed
        tampered[tampered.count - 1] ^= 0xFF
        #expect(throws: (any Error).self) { _ = try secrets.cipher.open(tampered) }

        let other = PlaylistSecrets.make(sourceURL: nil)
        #expect(throws: (any Error).self) { _ = try other.cipher.open(sealed) }
    }

    @Test func secretsNeverAppearInDescriptions() {
        let secrets = PlaylistSecrets.make(sourceURL: URL(string: "https://x.example.com/get.php?username=bob&password=hunter2"))
        #expect(!String(describing: secrets).contains("hunter2"))
        #expect(!String(reflecting: secrets).contains("hunter2"))
        var dumped = ""
        dump(secrets, to: &dumped)
        #expect(!dumped.contains("hunter2"))
    }

    @Test func redactorStripsCredentials() {
        let url = URL(string: "https://bob:pw@iptv.example.com:8443/get.php?username=bob&password=hunter2")!
        #expect(Redactor.describe(url) == "https://iptv.example.com:8443")
        let scrubbed = Redactor.scrub("Failed to load http://iptv.example.com/live/bob/hunter2/1.ts today")
        #expect(scrubbed == "Failed to load http://iptv.example.com today")
        #expect(Redactor.describe(URL(fileURLWithPath: "/Users/me/secret/list.m3u")) == "list.m3u")
    }

    /// Imports into an on-disk store and greps the raw SQLite files for the
    /// credentials: nothing sensitive may be stored in plain text.
    @Test func credentialsAreNotStoredInPlainTextOnDisk() async throws {
        let dir = try TempDirectory.make()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appending(path: "secure-check.store")
        let h = LibraryHarness(container: try PersistenceController.makeContainerThrowing(url: storeURL))
        let id = try await h.addRemote(Fixtures.basic, url: "https://provider.example.com/get.php?username=user123&password=pass456")
        #expect(h.library.playlist(id)?.channelCount == 4)

        var bytes = Data()
        for file in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            bytes.append(try Data(contentsOf: file))
        }
        #expect(!bytes.isEmpty)
        for secret in ["pass456", "user123", "get.php", "epg.example.com"] {
            #expect(bytes.range(of: Data(secret.utf8)) == nil, "\(secret) leaked into the store")
        }
        // Non-secret metadata is stored normally.
        #expect(bytes.range(of: Data("News One HD".utf8)) != nil)
    }

    @Test func importErrorMessagesNeverContainURLs() {
        let errors: [PlaylistImportError] = [
            .invalidURL, .unsupportedScheme, .timedOut, .cannotConnect, .offline, .connectionLost, .dnsFailure,
            .tlsFailure, .insecureHTTPBlocked, .httpStatus(401), .httpStatus(403), .httpStatus(404), .httpStatus(500),
            .tooLarge, .emptyPlaylist, .notAPlaylist, .unreadableText, .fileAccessDenied, .fileNotFound,
            .unsupportedFileType, .noChannels(skipped: 3), .secureStorage, .persistence, .network(code: -1),
        ]
        for error in errors {
            let message = error.localizedDescription
            #expect(!message.isEmpty)
            // Static texts may mention "http://" as advice, but never a real address.
            #expect(Redactor.scrub(message) == message)
            #expect(!message.contains(".example."))
        }
        let generic = PlaylistLibrary.message(for: NSError(domain: "x", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "bad http://h.example.com/u/p/1.ts",
        ]))
        #expect(!generic.contains("/u/p/"))
        #expect(generic.contains("http://h.example.com"))
    }

    @Test func legacyPlaintextURLIsMovedToKeychain() throws {
        let container = PersistenceController.makeContainer(inMemory: true)
        let context = container.mainContext
        let playlist = Playlist(name: "Old", kind: .m3uURL, sourceHint: "")
        playlist.legacySourceURL = URL(string: "https://old.example.com/get.php?password=legacy")
        context.insert(playlist)
        try context.save()

        let store = InMemorySecureStore()
        let secrets = PlaylistSecretsStore(store: store)
        #expect(try LegacySecretsMigrator.run(context: context, secrets: secrets) == 1)
        #expect(playlist.legacySourceURL == nil)
        #expect(playlist.sourceHint == "https://old.example.com")
        #expect(try secrets.secrets(for: playlist.id)?.sourceURL?.contains("legacy") == true)
        #expect(try LegacySecretsMigrator.run(context: context, secrets: secrets) == 0, "idempotent")
    }
}

struct MigrationTests {
    /// A store written by the Phase 0 schema opens with the V2 schema and
    /// keeps its playlist (URL carried into `legacySourceURL`).
    @Test func v1StoreMigratesToV2() throws {
        let dir = try TempDirectory.make()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "v1.store")
        let id = UUID()
        do {
            let v1Schema = Schema(versionedSchema: StreamlySchemaV1.self)
            let v1 = try ModelContainer(for: v1Schema, configurations: [ModelConfiguration(schema: v1Schema, url: url)])
            let context = ModelContext(v1)
            context.insert(StreamlySchemaV1.Playlist(id: id, name: "Phase 0", sourceURL: URL(string: "https://p0.example.com/list.m3u")!))
            try context.save()
        }

        let v2 = try PersistenceController.makeContainerThrowing(url: url)
        let playlists = try ModelContext(v2).fetch(FetchDescriptor<Playlist>())
        #expect(playlists.count == 1)
        let migrated = try #require(playlists.first)
        #expect(migrated.id == id)
        #expect(migrated.name == "Phase 0")
        #expect(migrated.legacySourceURL?.absoluteString == "https://p0.example.com/list.m3u")
        #expect(migrated.isEnabled)
        #expect(migrated.status == .idle)
        #expect(migrated.currentGeneration == 0)
    }
}
