#if DEBUG
import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

/// Renders the showcase library's artwork locally (abstract gradients,
/// titles set in the system font). Used instead of the network for
/// `showcase.invalid` URLs only.
struct ShowcaseArtworkFetcher: ArtworkFetching {
    func fetch(_ url: URL) async throws -> (Data, Int) {
        guard url.host == ShowcaseCatalog.host else { throw ArtworkError.httpStatus(404) }
        let parts = url.pathComponents  // ["/", "art", kind, "key.png"]
        guard parts.count == 4 else { throw ArtworkError.httpStatus(404) }
        let key = (parts[3] as NSString).deletingPathExtension
        guard let data = ShowcaseArtwork.png(kind: parts[2], key: key) else { throw ArtworkError.httpStatus(500) }
        return (data, 200)
    }
}

enum ShowcaseArtwork {
    static func png(kind: String, key: String) -> Data? {
        let title = ShowcaseCatalog.title(forArtworkKey: key)
        let seed = key.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        switch kind {
        case "poster": return render(width: 400, height: 600) { draw(scene: seed, in: $0, size: $1); drawTitle(title, in: $0, size: $1, poster: true) }
        case "backdrop": return render(width: 1280, height: 720) { draw(scene: seed, in: $0, size: $1) }
        case "still": return render(width: 640, height: 360) { draw(scene: seed &+ 7, in: $0, size: $1) }
        case "logo": return render(width: 256, height: 256) { drawLogo(title, seed: seed, in: $0, size: $1) }
        default: return nil
        }
    }

    /// The video frame shown by `ShowcasePlaybackEngine`.
    static func frame(seed key: String) -> NSImage {
        let seed = key.unicodeScalars.reduce(UInt64(7)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        let data = render(width: 1280, height: 720) { draw(scene: seed, in: $0, size: $1) }
        return data.flatMap(NSImage.init(data:)) ?? NSImage()
    }

    private static func render(width: Int, height: Int, _ body: (CGContext, CGSize) -> Void) -> Data? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        body(context, CGSize(width: width, height: height))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func color(_ hue: Double, _ saturation: Double, _ brightness: Double) -> CGColor {
        NSColor(calibratedHue: hue.truncatingRemainder(dividingBy: 1), saturation: saturation, brightness: brightness, alpha: 1).cgColor
    }

    /// A layered "landscape": sky gradient, a soft sun and three hills.
    private static func draw(scene seed: UInt64, in context: CGContext, size: CGSize) {
        let hue = Double(seed % 360) / 360
        let sky = [color(hue, 0.55, 0.32), color(hue + 0.08, 0.45, 0.72)] as CFArray
        if let gradient = CGGradient(colorsSpace: nil, colors: sky, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
        let sunX = size.width * (0.25 + Double((seed >> 8) % 50) / 100)
        let sunY = size.height * 0.62
        let radius = min(size.width, size.height) * 0.22
        let glow = [color(hue + 0.12, 0.25, 1).copy(alpha: 0.9)!, color(hue + 0.12, 0.25, 1).copy(alpha: 0)!] as CFArray
        if let gradient = CGGradient(colorsSpace: nil, colors: glow, locations: [0, 1]) {
            context.drawRadialGradient(gradient, startCenter: CGPoint(x: sunX, y: sunY), startRadius: radius * 0.45,
                                       endCenter: CGPoint(x: sunX, y: sunY), endRadius: radius * 1.8, options: [])
        }
        context.setFillColor(color(hue + 0.12, 0.2, 1))
        context.fillEllipse(in: CGRect(x: sunX - radius * 0.5, y: sunY - radius * 0.5, width: radius, height: radius))
        for layer in 0..<3 {
            let base = size.height * (0.42 - Double(layer) * 0.13)
            let amplitude = size.height * (0.05 + Double((seed >> (layer * 5)) % 5) / 100)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: 0, y: base))
            let steps = 24
            for step in 0...steps {
                let x = size.width * Double(step) / Double(steps)
                let phase = Double((seed >> (layer * 7)) % 100) / 15
                path.addLine(to: CGPoint(x: x, y: base + sin(Double(step) / 3.2 + phase) * amplitude))
            }
            path.addLine(to: CGPoint(x: size.width, y: 0))
            path.closeSubpath()
            context.addPath(path)
            context.setFillColor(color(hue - 0.05 * Double(layer), 0.5, 0.26 - Double(layer) * 0.07))
            context.fillPath()
        }
    }

    private static func drawTitle(_ title: String, in context: CGContext, size: CGSize, poster: Bool) {
        guard !title.isEmpty else { return }
        let shade = [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0.65)] as CFArray
        if let gradient = CGGradient(colorsSpace: nil, colors: shade, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height * 0.45), end: .zero, options: [])
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        // Shrink so the longest word fits on one line (no mid-word breaks).
        var fontSize = size.width * 0.105
        let longest = title.uppercased().split(separator: " ").map(String.init).max { $0.count < $1.count } ?? title
        while fontSize > 8,
              (longest as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: fontSize, weight: .heavy)]).width > size.width * 0.8 {
            fontSize -= 1
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .heavy),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
            .kern: -0.5,
        ]
        let text = NSAttributedString(string: title.uppercased(), attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let rect = CGRect(x: size.width * 0.08, y: size.height * 0.07, width: size.width * 0.84, height: size.height * 0.3)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), CGPath(rect: rect, transform: nil), nil)
        CTFrameDraw(frame, context)
    }

    private static func drawLogo(_ name: String, seed: UInt64, in context: CGContext, size: CGSize) {
        let hue = Double(seed % 360) / 360
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.06, dy: size.height * 0.06)
        let colors = [color(hue, 0.7, 0.85), color(hue + 0.06, 0.8, 0.55)] as CFArray
        context.saveGState()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: size.width * 0.22, cornerHeight: size.width * 0.22, transform: nil))
        context.clip()
        if let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: 0), options: [])
        }
        context.restoreGState()
        let words = name.split(separator: " ").filter { $0.first?.isLetter ?? false }
        let initials = String(words.prefix(2).compactMap(\.first)).uppercased()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let text = NSAttributedString(string: initials, attributes: [
            .font: NSFont.systemFont(ofSize: size.width * 0.36, weight: .bold),
            .foregroundColor: NSColor.white, .paragraphStyle: paragraph,
        ])
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        context.textPosition = CGPoint(x: (size.width - bounds.width) / 2 - bounds.minX, y: (size.height - bounds.height) / 2 - bounds.minY)
        CTLineDraw(line, context)
    }
}

final class StillFrameView: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
    }
    required init?(coder: NSCoder) { nil }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
    override func draw(_ dirtyRect: NSRect) {
        // cacheDisplay draws via draw(_:), not the layer: paint the frame too.
        NSColor.black.setFill()
        bounds.fill()
        guard let image, image.size.width > 0 else { return }
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
    }
}

/// Playback stand-in for screenshots: reports playing immediately and shows
/// a still frame. Never opens a connection.
@MainActor
final class ShowcasePlaybackEngine: PlaybackEngine {
    var state: PlaybackState = .idle
    var diagnostics = PlaybackDiagnostics()
    var tracks = MediaTracks()
    var volume = 80
    var isMuted = false
    var rate: Float = 1
    var aspect: VideoAspect = .automatic
    var networkCachingMilliseconds = 1500
    var onChange: (@MainActor () -> Void)?
    /// Plain layer-backed view (an NSImageView would report the image's
    /// intrinsic size and push the layout around).
    private let imageView: StillFrameView = StillFrameView()
    var videoView: NSView { imageView }
    /// Reports "decoded" frames like VLC's stats timer, so the player's stall
    /// watchdog doesn't reconnect a still frame after 15 s.
    private var frameTimer: Timer?

    private func tick() {
        frameTimer?.invalidate()
        frameTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .playing else { return }
                self.diagnostics.decodedVideoFrames += 25
                self.onChange?()
            }
        }
    }

    func play(url: URL, startAt: Double?) {
        let isVOD = url.path.contains("/movie/") || url.path.contains("/series/")
        imageView.image = ShowcaseArtwork.frame(seed: url.lastPathComponent)
        diagnostics = PlaybackDiagnostics(videoSize: CGSize(width: 1920, height: 1080), audioTrackCount: 2,
                                          positionSeconds: startAt ?? (isVOD ? 1_284 : 0),
                                          durationSeconds: isVOD ? (url.path.contains("/series/") ? 2_700 : 6_420) : 0,
                                          isSeekable: isVOD)
        tracks = MediaTracks(audio: [MediaTrack(id: 1, name: "English"), MediaTrack(id: 2, name: "Français")],
                             subtitles: [MediaTrack(id: -1, name: "Off"), MediaTrack(id: 3, name: "English"), MediaTrack(id: 4, name: "العربية")],
                             currentAudioID: 1, currentSubtitleID: -1)
        state = .playing
        tick()
        onChange?()
    }

    func pause() { state = .paused; onChange?() }
    func resume() { state = .playing; onChange?() }
    func stop() { state = .stopped; frameTimer?.invalidate(); imageView.image = nil; onChange?() }
    func seek(to seconds: Double) {
        guard diagnostics.isSeekable else { return }
        diagnostics.positionSeconds = min(max(0, seconds), diagnostics.durationSeconds)
        onChange?()
    }
    func selectAudioTrack(id: Int) { tracks.currentAudioID = id; onChange?() }
    func selectSubtitleTrack(id: Int) { tracks.currentSubtitleID = id; onChange?() }
}
#endif
