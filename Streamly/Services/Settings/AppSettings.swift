import Foundation
import Observation
import SwiftUI

enum AppearancePreference: String, CaseIterable, Identifiable, Sendable {
    case system, dark, light
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "System"
        case .dark: "Dark"
        case .light: "Light"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}

enum StartupScreen: String, CaseIterable, Identifiable, Sendable {
    case home, liveTV, movies, series, lastUsed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "Home"
        case .liveTV: "Live TV"
        case .movies: "Movies"
        case .series: "Series"
        case .lastUsed: "Last Used Screen"
        }
    }
}

/// Poster grid density (Movies, Series, Favorites).
enum PosterSize: String, CaseIterable, Identifiable, Sendable {
    case small, medium, large
    var id: String { rawValue }
    var title: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }
    /// Minimum poster width in the adaptive grid (pt).
    var minimumWidth: CGFloat {
        switch self {
        case .small: 124
        case .medium: 150
        case .large: 184
        }
    }
    /// Poster width on Home shelves (pt).
    var shelfWidth: CGFloat {
        switch self {
        case .small: 124
        case .medium: 144
        case .large: 172
        }
    }
}

/// What the Play button does when a saved position exists.
enum ResumePreference: String, CaseIterable, Identifiable, Sendable {
    /// Show both Resume and Play from Beginning (the Play button resumes).
    case ask
    case alwaysResume
    case alwaysStartOver
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ask: "Offer Resume or Start Over"
        case .alwaysResume: "Always Resume"
        case .alwaysStartOver: "Always Start from the Beginning"
        }
    }
}

/// How much the player buffers network streams (libVLC `network-caching`).
enum BufferingPreference: String, CaseIterable, Identifiable, Sendable {
    case low, normal, high, maximum
    var id: String { rawValue }
    var milliseconds: Int {
        switch self {
        case .low: 600
        case .normal: 1500
        case .high: 3000
        case .maximum: 6000
        }
    }
    var title: String {
        switch self {
        case .low: "Low (0.6 s, faster switching)"
        case .normal: "Normal (1.5 s)"
        case .high: "High (3 s)"
        case .maximum: "Maximum (6 s, unstable connections)"
        }
    }
}

/// Preferred track language. `automatic` keeps the stream's default track.
struct TrackLanguagePreference: Equatable, Sendable {
    static let automatic = ""
    static let off = "off"
}

/// How often the TV guide is downloaded again (0 = only on request).
enum GuideRefreshInterval: Int, CaseIterable, Identifiable, Sendable {
    case manual = 0, sixHours = 6, twelveHours = 12, daily = 24
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .manual: "Manually"
        case .sixHours: "Every 6 Hours"
        case .twelveHours: "Every 12 Hours"
        case .daily: "Every Day"
        }
    }
}

/// Non-sensitive preferences, stored in `UserDefaults`. Account details and
/// credentials never go here (they're in the Keychain).
@MainActor
@Observable
final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults

    var appearance: AppearancePreference { didSet { set(appearance.rawValue, "appearance") } }
    var startupScreen: StartupScreen { didSet { set(startupScreen.rawValue, "startupScreen") } }
    /// 0…100, applied when the app starts.
    var defaultVolume: Double { didSet { set(defaultVolume, "defaultVolume") } }
    var resumePreference: ResumePreference { didSet { set(resumePreference.rawValue, "resumePreference") } }
    var autoPlayNextEpisode: Bool { didSet { set(autoPlayNextEpisode, "autoPlayNextEpisode") } }
    /// Seconds before the next episode starts.
    var nextEpisodeCountdown: Int { didSet { set(nextEpisodeCountdown, "nextEpisodeCountdown") } }
    /// Seconds skipped by ←/→ and the skip buttons.
    var skipInterval: Int { didSet { set(skipInterval, "skipInterval") } }
    var artworkCacheLimitMB: Int { didSet { set(artworkCacheLimitMB, "artworkCacheLimitMB") } }
    var posterSize: PosterSize { didSet { set(posterSize.rawValue, "posterSize") } }
    /// Removes decorative motion even when the system setting is off.
    var reduceMotion: Bool { didSet { set(reduceMotion, "reduceMotion") } }
    /// Live TV columns hidden by the user (restored at launch).
    var liveCategoriesHidden: Bool { didSet { set(liveCategoriesHidden, "liveCategoriesHidden") } }
    var liveChannelsHidden: Bool { didSet { set(liveChannelsHidden, "liveChannelsHidden") } }
    var buffering: BufferingPreference { didSet { set(buffering.rawValue, "buffering") } }
    /// Reconnect a stream that drops after it started (bounded, with backoff).
    var autoReconnect: Bool { didSet { set(autoReconnect, "autoReconnect") } }
    /// Shows the stream-information button in the player.
    var showsDiagnostics: Bool { didSet { set(showsDiagnostics, "showsDiagnostics") } }
    /// Language token of the preferred audio track ("" = stream default).
    var preferredAudioLanguage: String { didSet { set(preferredAudioLanguage, "preferredAudioLanguage") } }
    /// Language token of the preferred subtitles ("" = stream default, "off").
    var preferredSubtitleLanguage: String { didSet { set(preferredSubtitleLanguage, "preferredSubtitleLanguage") } }
    var guideRefresh: GuideRefreshInterval { didSet { set(guideRefresh.rawValue, "guideRefresh") } }
    /// Current programme and progress under each Live TV channel.
    var showsProgramInfo: Bool { didSet { set(showsProgramInfo, "showsProgramInfo") } }
    /// Last sidebar section (for `StartupScreen.lastUsed`).
    var lastSection: String? { didSet { defaults.set(lastSection, forKey: "lastSection") } }

    static let countdownChoices = [5, 10, 15, 20, 30]
    static let skipChoices = [5, 10, 15, 30]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = AppearancePreference(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        startupScreen = StartupScreen(rawValue: defaults.string(forKey: "startupScreen") ?? "") ?? .home
        defaultVolume = defaults.object(forKey: "defaultVolume") as? Double ?? 80
        resumePreference = ResumePreference(rawValue: defaults.string(forKey: "resumePreference") ?? "") ?? .ask
        autoPlayNextEpisode = defaults.object(forKey: "autoPlayNextEpisode") as? Bool ?? true
        let countdown = defaults.object(forKey: "nextEpisodeCountdown") as? Int ?? 10
        nextEpisodeCountdown = Self.countdownChoices.contains(countdown) ? countdown : 10
        let skip = defaults.object(forKey: "skipInterval") as? Int ?? 10
        skipInterval = Self.skipChoices.contains(skip) ? skip : 10
        let cache = defaults.object(forKey: "artworkCacheLimitMB") as? Int ?? 300
        artworkCacheLimitMB = ArtworkCacheConfiguration.diskLimitChoicesMB.contains(cache) ? cache : 300
        lastSection = defaults.string(forKey: "lastSection")
        posterSize = PosterSize(rawValue: defaults.string(forKey: "posterSize") ?? "") ?? .medium
        reduceMotion = defaults.object(forKey: "reduceMotion") as? Bool ?? false
        liveCategoriesHidden = defaults.object(forKey: "liveCategoriesHidden") as? Bool ?? false
        liveChannelsHidden = defaults.object(forKey: "liveChannelsHidden") as? Bool ?? false
        buffering = BufferingPreference(rawValue: defaults.string(forKey: "buffering") ?? "") ?? .normal
        autoReconnect = defaults.object(forKey: "autoReconnect") as? Bool ?? true
        showsDiagnostics = defaults.object(forKey: "showsDiagnostics") as? Bool ?? true
        preferredAudioLanguage = defaults.string(forKey: "preferredAudioLanguage") ?? TrackLanguagePreference.automatic
        preferredSubtitleLanguage = defaults.string(forKey: "preferredSubtitleLanguage") ?? TrackLanguagePreference.automatic
        guideRefresh = GuideRefreshInterval(rawValue: defaults.object(forKey: "guideRefresh") as? Int ?? 12) ?? .twelveHours
        showsProgramInfo = defaults.object(forKey: "showsProgramInfo") as? Bool ?? true
    }

    private func set(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }

    /// UI tests and self-tests use their own suite so they never read or
    /// change the user's preferences. `--reset-store` clears it.
    static func isolatedDefaults(name: String?, reset: Bool) -> UserDefaults {
        let suite = "dev.streamly.Streamly.tests.\(name ?? "memory")"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        if reset || name == nil { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }
}
