import AppKit

enum PlaybackState: Equatable, Sendable {
    case idle
    case opening
    case buffering
    case playing
    case paused
    case stopped
    case ended
    case failed(String)
}

/// Live numbers reported by the engine, used by the UI and the self-test.
struct PlaybackDiagnostics: Equatable, Sendable {
    var videoSize: CGSize = .zero
    var audioTrackCount = 0
    var positionSeconds: Double = 0
    var decodedVideoFrames = 0
    var displayedPictures = 0
    var decodedAudioBlocks = 0
    var playedAudioBuffers = 0
    /// Length of the media in seconds (0 when unknown, e.g. live streams).
    var durationSeconds: Double = 0
    /// Whether the engine can seek in the current media.
    var isSeekable = false
    /// Codec names as reported by the media (e.g. "H.264", "AAC"); nil when unknown.
    var videoCodec: String?
    var audioCodec: String?
    /// Frames per second of the video track (0 when unknown).
    var frameRate: Double = 0
    var audioChannels = 0
    var audioSampleRate = 0
    /// Current input bitrate in kbit/s (0 when unknown).
    var inputBitrateKbps: Double = 0
    /// Pictures dropped by the decoder or display (late frames).
    var lostPictures = 0
}

/// Readable names for the four-character codec codes libVLC reports.
enum CodecName {
    static func describe(fourCC: UInt32) -> String? {
        guard fourCC != 0 else { return nil }
        let bytes = [UInt8(fourCC & 0xff), UInt8((fourCC >> 8) & 0xff), UInt8((fourCC >> 16) & 0xff), UInt8((fourCC >> 24) & 0xff)]
        let code = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        guard !code.isEmpty else { return nil }
        return known[code.lowercased()] ?? code.uppercased()
    }

    static let known: [String: String] = [
        "h264": "H.264", "avc1": "H.264", "hevc": "HEVC", "h265": "HEVC", "hvc1": "HEVC",
        "mpgv": "MPEG-2", "mp2v": "MPEG-2", "mp4v": "MPEG-4", "vp80": "VP8", "vp90": "VP9", "av01": "AV1",
        "mp4a": "AAC", "aac ": "AAC", "mpga": "MPEG Audio", "mp3 ": "MP3", "a52 ": "AC-3", "a52": "AC-3",
        "eac3": "E-AC-3", "dts ": "DTS", "dts": "DTS", "opus": "Opus", "vorb": "Vorbis", "flac": "FLAC",
        "subt": "Text", "tx3g": "Text", "dvbs": "DVB", "cc1": "Closed Captions",
    ]
}

/// Picture shape choices of the player.
enum VideoAspect: String, CaseIterable, Identifiable, Sendable {
    case automatic
    /// Fill the view, cropping the picture as needed.
    case fill
    case ratio16x9 = "16:9"
    case ratio4x3 = "4:3"
    case ratio21x9 = "2.35:1"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Original"
        case .fill: "Fill Window"
        case .ratio16x9: "16:9"
        case .ratio4x3: "4:3"
        case .ratio21x9: "2.35:1"
        }
    }
}

/// An audio or subtitle track exposed by the engine.
struct MediaTrack: Identifiable, Hashable, Sendable {
    /// Engine-specific track id (libVLC uses -1 for "disabled").
    let id: Int
    let name: String
}

struct MediaTracks: Equatable, Sendable {
    var audio: [MediaTrack] = []
    var subtitles: [MediaTrack] = []
    var currentAudioID: Int?
    var currentSubtitleID: Int?
}

/// Abstraction over a media engine. `VLCPlaybackEngine` is the primary
/// implementation; an AVPlayer-based engine can be added later behind the
/// same protocol without touching view models or views.
@MainActor
protocol PlaybackEngine: AnyObject {
    var state: PlaybackState { get }
    var diagnostics: PlaybackDiagnostics { get }
    var tracks: MediaTracks { get }
    /// Volume in the range 0...100.
    var volume: Int { get set }
    var isMuted: Bool { get set }
    /// Called on the main actor whenever `state` or `diagnostics` change.
    var onChange: (@MainActor () -> Void)? { get set }

    /// The view the engine renders video into.
    var videoView: NSView { get }

    /// Playback speed (1 = normal). Applies to seekable media.
    var rate: Float { get set }
    var aspect: VideoAspect { get set }
    /// Network buffer for the next `play` (libVLC `network-caching`, ms).
    var networkCachingMilliseconds: Int { get set }

    /// Starts `url` (at `startAt` seconds for on-demand media), first tearing
    /// down any current media so only one stream connection exists at a time.
    func play(url: URL, startAt: Double?)
    func pause()
    func resume()
    func stop()
    /// Seeks on-demand media; ignored when the media isn't seekable.
    func seek(to seconds: Double)
    func selectAudioTrack(id: Int)
    func selectSubtitleTrack(id: Int)
}

extension PlaybackEngine {
    func play(url: URL) { play(url: url, startAt: nil) }
}
