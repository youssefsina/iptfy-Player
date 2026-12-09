import AppKit
import SwiftUI

/// Shared metrics and styles. One place for spacing, radii and poster
/// geometry so every screen lines up.
enum Theme {
    static let spacing: CGFloat = 16
    static let smallSpacing: CGFloat = 8
    static let posterRadius: CGFloat = 8
    static let cardRadius: CGFloat = 10
    static let posterAspect: CGFloat = 2.0 / 3.0
    static let landscapeAspect: CGFloat = 16.0 / 9.0
    /// Poster widths used by grids (adaptive between these).
    static let posterMinWidth: CGFloat = 138
    static let posterMaxWidth: CGFloat = 190
    static let shelfPosterWidth: CGFloat = 140
    static let shelfLandscapeWidth: CGFloat = 250
    static let contentPadding: CGFloat = 24
    static let hoverAnimation = Animation.easeOut(duration: 0.15)

    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60
        if h > 0 { return m > 0 ? "\(h) h \(m) min" : "\(h) h" }
        return "\(max(1, m)) min"
    }

    static func timecode(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "--:--" }
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func rating(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(value.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1)))
    }
}

/// Lazily loaded, downsampled artwork with a placeholder. Loads are
/// cancelled when the view disappears (e.g. scrolled away).
struct ArtworkImage: View {
    let url: URL?
    /// Longest side in points; the request is sized for the screen scale.
    let maxPointSize: CGFloat
    var placeholderSymbol = "film"
    var title: String?
    var contentMode: ContentMode = .fill
    @Environment(\.displayScale) private var scale
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                placeholder
            }
        }
        .task(id: url) { await load() }
    }

    private var pixelSize: Int { Int(maxPointSize * max(scale, 1)) }

    private var placeholder: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            VStack(spacing: 6) {
                Image(systemName: placeholderSymbol)
                    .font(.system(size: min(36, maxPointSize * 0.18)))
                    .foregroundStyle(.tertiary)
                if failed || url == nil, let title {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .padding(.horizontal, 8)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func load() async {
        guard let url else {
            image = nil
            failed = true
            return
        }
        if let cached = ArtworkLoader.shared.cachedImage(for: url, maxPixelSize: pixelSize) {
            image = cached
            return
        }
        image = nil
        failed = false
        let loaded = await ArtworkLoader.shared.image(for: url, maxPixelSize: pixelSize)
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        failed = loaded == nil
    }
}

/// Thin progress bar shown on cards and episode rows.
struct WatchProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.35))
                Capsule().fill(Color.accentColor).frame(width: max(3, proxy.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityLabel("Watched \(Int(fraction * 100)) percent")
    }
}

/// A 2:3 poster card: artwork, title, year/rating, favorite and progress.
struct PosterCard: View {
    let title: String
    let artworkURL: URL?
    var subtitle: String?
    var rating: Double?
    var isFavorite = false
    var progress: Double?
    var isWatched = false
    var placeholderSymbol = "film"
    var width: CGFloat?
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtworkImage(url: artworkURL, maxPointSize: (width ?? Theme.posterMaxWidth) * 1.5,
                         placeholderSymbol: placeholderSymbol, title: title)
                .aspectRatio(Theme.posterAspect, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Theme.posterRadius, style: .continuous))
                .overlay(alignment: .topTrailing) { badges }
                .overlay(alignment: .bottom) {
                    if let progress, progress > 0 {
                        WatchProgressBar(fraction: progress).padding(.horizontal, 8).padding(.bottom, 8)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.posterRadius, style: .continuous)
                        .strokeBorder(hovering ? Color.accentColor.opacity(0.9) : Color.primary.opacity(0.08), lineWidth: hovering ? 2 : 1)
                }
                .scaleEffect(hovering ? 1.025 : 1)
                .shadow(color: .black.opacity(hovering ? 0.25 : 0.1), radius: hovering ? 8 : 3, y: hovering ? 4 : 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(title)
                metadataLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .onHover { over in withAnimation(Theme.hoverAnimation) { hovering = over } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var badges: some View {
        HStack(spacing: 4) {
            if isWatched {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
            }
            if isFavorite {
                Image(systemName: "star.fill").foregroundStyle(.yellow)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(6)
        .background(.black.opacity(isFavorite || isWatched ? 0.45 : 0), in: Capsule())
        .padding(6)
    }

    @ViewBuilder
    private var metadataLine: some View {
        let parts = [subtitle, rating.map { "★ \(Theme.rating($0))" }].compactMap { $0 }
        if !parts.isEmpty {
            Text(parts.joined(separator: "  ·  "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            // Keep rows aligned when metadata is missing.
            Text(" ").font(.caption).accessibilityHidden(true)
        }
    }

    private var accessibilityText: String {
        var parts = [title]
        if let subtitle { parts.append(subtitle) }
        if let rating { parts.append("rated \(Theme.rating(rating))") }
        if isFavorite { parts.append("favorite") }
        if isWatched { parts.append("watched") }
        return parts.joined(separator: ", ")
    }
}

/// A 16:9 card (continue watching, episodes, channels on Home).
struct LandscapeCard: View {
    let title: String
    var subtitle: String?
    let artworkURL: URL?
    var progress: Double?
    var caption: String?
    var placeholderSymbol = "play.rectangle"
    var width: CGFloat = Theme.shelfLandscapeWidth
    var artworkMode: ContentMode = .fill
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtworkImage(url: artworkURL, maxPointSize: width * 1.2, placeholderSymbol: placeholderSymbol, title: title,
                         contentMode: artworkMode)
                .frame(width: width, height: width / Theme.landscapeAspect)
                .background(.quaternary.opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Spacer()
                        if let caption {
                            Text(caption)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.black.opacity(0.55), in: Capsule())
                        }
                        if let progress { WatchProgressBar(fraction: progress) }
                    }
                    .padding(8)
                }
                .overlay {
                    ZStack {
                        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                            .strokeBorder(hovering ? Color.accentColor.opacity(0.9) : Color.primary.opacity(0.08), lineWidth: hovering ? 2 : 1)
                        if hovering {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 34))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.45))
                        }
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.medium)).lineLimit(1).help(title)
                Text(subtitle ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .onHover { over in withAnimation(Theme.hoverAnimation) { hovering = over } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// A titled horizontal row of cards.
struct Shelf<Content: View>: View {
    let title: String
    var count: Int?
    var action: (title: String, run: () -> Void)?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title3.weight(.semibold))
                if let count {
                    Text(count, format: .number).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                if let action {
                    Button(action.title, action: action.run).buttonStyle(.link)
                }
            }
            .padding(.horizontal, Theme.contentPadding)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) { content }
                    .padding(.horizontal, Theme.contentPadding)
                    .padding(.vertical, 4)
            }
            .scrollClipDisabled()
        }
    }
}

/// Columns for a poster grid that fit the available width.
enum PosterGrid {
    static func columns(for width: CGFloat) -> [GridItem] {
        let available = max(width - Theme.contentPadding * 2, Theme.posterMinWidth)
        let spacing = Theme.spacing
        let count = max(2, Int((available + spacing) / (Theme.posterMinWidth + spacing)))
        return Array(repeating: GridItem(.flexible(minimum: Theme.posterMinWidth * 0.8, maximum: Theme.posterMaxWidth * 1.4), spacing: spacing, alignment: .top),
                     count: count)
    }
}

/// Small rounded badge (e.g. "HD", "S1 · E3", rating).
struct MetadataBadge: View {
    let text: String
    var systemImage: String?

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}
