import Foundation
import Observation

/// Top-level destinations of the sidebar.
enum AppSection: Hashable, Sendable {
    case home
    case liveTV
    case guide
    case movies
    case series
    case search
    case continueWatching
    case favorites
    case recents
    case playlists
    case settings
    /// Developer test streams (Debug builds / `--developer`).
    case sample(String)

    var title: String {
        switch self {
        case .home: "Home"
        case .liveTV: "Live TV"
        case .guide: "TV Guide"
        case .movies: "Movies"
        case .series: "Series"
        case .search: "Search"
        case .continueWatching: "Continue Watching"
        case .favorites: "Favorites"
        case .recents: "Recently Watched"
        case .playlists: "Playlists"
        case .settings: "Settings"
        case .sample: "Test Stream"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .liveTV: "dot.radiowaves.left.and.right"
        case .guide: "calendar.day.timeline.left"
        case .movies: "film"
        case .series: "tv"
        case .search: "magnifyingglass"
        case .continueWatching: "play.circle"
        case .favorites: "star"
        case .recents: "clock.arrow.circlepath"
        case .playlists: "list.bullet.rectangle"
        case .settings: "gearshape"
        case .sample: "waveform"
        }
    }

    /// Stored for "open the last used screen".
    var storageKey: String? {
        switch self {
        case .home: "home"
        case .liveTV: "liveTV"
        case .guide: "guide"
        case .movies: "movies"
        case .series: "series"
        case .search: "search"
        case .continueWatching: "continueWatching"
        case .favorites: "favorites"
        case .recents: "recents"
        case .playlists: "playlists"
        case .settings, .sample: nil
        }
    }

    init?(storageKey: String) {
        let all: [AppSection] = [.home, .liveTV, .guide, .movies, .series, .search, .continueWatching, .favorites, .recents, .playlists]
        guard let match = all.first(where: { $0.storageKey == storageKey }) else { return nil }
        self = match
    }

    static func startup(_ screen: StartupScreen, last: String?) -> AppSection {
        switch screen {
        case .home: .home
        case .liveTV: .liveTV
        case .movies: .movies
        case .series: .series
        case .lastUsed: last.flatMap(AppSection.init(storageKey:)) ?? .home
        }
    }

    /// Whether ⌘F has a search field on this screen.
    var hasOwnSearch: Bool {
        switch self {
        case .liveTV, .guide, .movies, .series, .search: true
        default: false
        }
    }

    static var showsDeveloperStreams: Bool {
        #if DEBUG
        true
        #else
        ProcessInfo.processInfo.arguments.contains("--developer")
        #endif
    }
}

/// Sidebar selection and a navigation path per section (so going back to
/// Movies returns to the same details screen).
@MainActor
@Observable
final class AppNavigation {
    var section: AppSection? = .home {
        didSet {
            guard section != oldValue else { return }
            if let key = section?.storageKey { settings?.lastSection = key }
        }
    }
    var paths: [AppSection: [ContentRoute]] = [:]
    /// Incremented to focus the current screen's search field (⌘F).
    var searchFocusRequest = 0
    @ObservationIgnored weak var settings: AppSettings?

    func path(_ section: AppSection) -> [ContentRoute] { paths[section] ?? [] }

    func setPath(_ path: [ContentRoute], for section: AppSection) { paths[section] = path }

    /// Opens movie/series details on the current (or given) section's stack.
    func open(_ route: ContentRoute, in target: AppSection? = nil) {
        let section = target ?? self.section ?? .home
        if self.section != section { self.section = section }
        var path = paths[section] ?? []
        if path.last != route { path.append(route) }
        paths[section] = path
    }

    func go(_ section: AppSection) {
        self.section = section
    }

    /// ⌘F: focus this screen's search, or open global Search.
    func focusSearch() {
        if !(section?.hasOwnSearch ?? false) { section = .search }
        if let section, !(paths[section] ?? []).isEmpty, section != .search { paths[section] = [] }
        searchFocusRequest += 1
    }
}
