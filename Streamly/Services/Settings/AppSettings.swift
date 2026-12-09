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
