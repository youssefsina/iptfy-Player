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
    /// Preferences store (`AppSettings`).
    let defaults: UserDefaults

    /// The user's real library and Keychain.
    static func live() -> AppEnvironment {
        AppEnvironment(
            makePlaybackEngine: { VLCPlaybackEngine() },
            secureStore: KeychainService(service: keychainService),
            modelContainer: PersistenceController.makeContainer(),
            downloader: URLSessionPlaylistDownloader(),
            connectionTester: URLSessionConnectionTester(),
            defaults: .standard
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
        #if DEBUG
        if LaunchOptions.showcase {
            return AppEnvironment(
                makePlaybackEngine: { ShowcasePlaybackEngine() },
                secureStore: InMemorySecureStore(),
                modelContainer: container,
                downloader: ShowcasePanel(),
                connectionTester: URLSessionConnectionTester(),
                defaults: AppSettings.isolatedDefaults(name: LaunchOptions.uiTestingStoreName, reset: true)
            )
        }
        #endif
        return AppEnvironment(
            makePlaybackEngine: { VLCPlaybackEngine() },
            secureStore: InMemorySecureStore(),
            modelContainer: container,
            downloader: URLSessionPlaylistDownloader(),
            connectionTester: URLSessionConnectionTester(),
            defaults: AppSettings.isolatedDefaults(name: LaunchOptions.uiTestingStoreName, reset: LaunchOptions.resetStore)
        )
    }

    static func current() -> AppEnvironment {
        LaunchOptions.isolatedEnvironment ? isolated() : live()
    }

    func makeLibrary() -> PlaylistLibrary {
        let database = PlaylistDatabase(container: modelContainer)
        let library = PlaylistLibrary(
            container: modelContainer,
            secrets: PlaylistSecretsStore(store: secureStore),
            importer: PlaylistImportService(downloader: downloader, database: database),
            xtreamAuthenticator: XtreamAuthenticationService(transport: downloader)
        )
        let transport = downloader
        library.makeXtreamClient = { XtreamAPIClient(login: $0, transport: transport) }
        return library
    }
}
