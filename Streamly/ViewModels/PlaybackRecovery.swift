import Foundation

/// Bounded automatic reconnection for streams that drop after they started.
/// A stream that never played isn't retried (an offline channel or a refused
/// account must not be hammered); the user can still press Retry.
struct ReconnectPolicy: Equatable, Sendable {
    /// Waits before each attempt; the number of entries is the attempt limit.
    var delays: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(15)]
    /// Playing this long without trouble resets the attempt count.
    var stableAfter: Duration = .seconds(30)
    /// A live stream whose decoding hasn't advanced for this long is stalled.
    var stallTimeout: Duration = .seconds(15)

    var maxAttempts: Int { delays.count }

    func delay(forAttempt attempt: Int) -> Duration? {
        attempt >= 1 && attempt <= delays.count ? delays[attempt - 1] : nil
    }
}

/// Picks audio/subtitle tracks matching a remembered language.
enum TrackLanguageMatcher {
    /// The language part of a libVLC track name: "English - [eng]" → "english",
    /// "Track 1 - [Français]" → "français", "Deutsch" → "deutsch".
    static func token(for name: String) -> String {
        var text = name
        if let open = text.lastIndex(of: "["), let close = text.lastIndex(of: "]"), open < close {
            let inner = text[text.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            let outer = text[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " -"))
            // Prefer a real language name over a bare "Track N".
            text = outer.isEmpty || outer.lowercased().hasPrefix("track ") ? inner : outer
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Best track for `preference` (a token), or nil to keep the default.
    /// Tracks with a negative id ("Disable") only match "off".
    static func match(_ tracks: [MediaTrack], preference: String) -> MediaTrack? {
        let wanted = preference.lowercased()
        guard !wanted.isEmpty else { return nil }
        if wanted == TrackLanguagePreference.off { return tracks.first { $0.id < 0 } }
        let real = tracks.filter { $0.id >= 0 }
        return real.first { token(for: $0.name) == wanted }
            ?? real.first { $0.name.lowercased().contains(wanted) }
    }
}

/// Playback settings read when a stream starts (see `PlayerViewModel.preferences`).
struct PlaybackPreferences: Equatable, Sendable {
    var networkCachingMilliseconds = 1500
    var autoReconnect = true
    var audioLanguage = ""
    var subtitleLanguage = ""
}
