import Foundation
import SwiftData

/// Composition root: the single place where concrete services are created.
/// Views and view models receive their dependencies from here, which keeps
/// them testable with mocks.
@MainActor
struct AppEnvironment {
    static let keychainService = "dev.streamly.Streamly"

    let makePlaybackEngine: () -> PlaybackEngine
    let secureStore: SecureStore
    let modelContainer: ModelContainer
    let downloader: PlaylistDownloading
    let connectionTester: ConnectionTesting

    /// The user's real library and Keychain.
    static func live() -> AppEnvironment {
        AppEnvironment(
            makePlaybackEngine: { VLCPlaybackEngine() },
            secureStore: KeychainService(service: keychainService),
            modelContainer: PersistenceController.makeContainer(),
            downloader: URLSessionPlaylistDownloader(),
            connectionTester: URLSessionConnectionTester()
        )
    }

    /// UI tests and self-tests: never touch the user's store or Keychain.
    static func isolated() -> AppEnvironment {
        let container: ModelContainer
        if let name = LaunchOptions.uiTestingStoreName {
            let directory = URL.applicationSupportDirectory.appending(path: "UITestStores", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appending(path: "\(name).store")
            if LaunchOptions.resetStore {
                for suffix in ["", "-shm", "-wal"] {
                    try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + suffix))
                }
            }
            container = PersistenceController.makeContainer(url: url)
        } else {
            container = PersistenceController.makeContainer(inMemory: true)
        }
        return AppEnvironment(
            makePlaybackEngine: { VLCPlaybackEngine() },
            secureStore: InMemorySecureStore(),
            modelContainer: container,
            downloader: URLSessionPlaylistDownloader(),
            connectionTester: URLSessionConnectionTester()
        )
    }

    static func current() -> AppEnvironment {
        LaunchOptions.isolatedEnvironment ? isolated() : live()
    }

    func makeLibrary() -> PlaylistLibrary {
        let database = PlaylistDatabase(container: modelContainer)
        return PlaylistLibrary(
            container: modelContainer,
            secrets: PlaylistSecretsStore(store: secureStore),
            importer: PlaylistImportService(downloader: downloader, database: database),
            xtreamAuthenticator: XtreamAuthenticationService(transport: downloader)
        )
    }
}
