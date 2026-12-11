import AppKit
import SwiftUI

/// Formatting helpers and Phase 3 metric names, now backed by the design
/// tokens (Tokens/). New code uses `AppSpacing`, `AppRadius`, `AppLayout`.
enum Theme {
    static let spacing = AppSpacing.md
    static let smallSpacing = AppSpacing.xs
    static let posterRadius = AppRadius.poster
    static let cardRadius = AppRadius.card
    static let posterAspect = AppLayout.posterAspect
    static let landscapeAspect = AppLayout.landscapeAspect
    static let posterMinWidth = PosterSize.medium.minimumWidth
    static let posterMaxWidth: CGFloat = 220
    static let shelfPosterWidth = AppLayout.shelfPosterWidth
    static let shelfLandscapeWidth = AppLayout.shelfLandscapeWidth
    static let contentPadding = AppSpacing.page
    static let hoverAnimation = AppMotion.hover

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
    @Environment(\.streamlyReduceMotion) private var reduceMotion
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
            Rectangle().fill(AppColors.placeholder)
            VStack(spacing: 6) {
                Image(systemName: placeholderSymbol)
                    .font(.system(size: min(36, maxPointSize * 0.18)))
                    .foregroundStyle(AppColors.textTertiary)
                if failed || url == nil, let title {
                    Text(title)
                        .font(AppTypography.metadata)
                        .foregroundStyle(AppColors.textSecondary)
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
        withAnimation(reduceMotion ? nil : AppMotion.fade) { image = loaded }
        failed = loaded == nil
    }
}

/// Thin progress bar shown on cards and episode rows.
struct WatchProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3))
                Capsule().fill(AppColors.accent).frame(width: max(3, proxy.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 3)
        .accessibilityElement()
        .accessibilityLabel("Watched \(Int(fraction * 100)) percent")
    }
}

/// A 2:3 poster card: artwork, title, year/rating, favorite and progress.
/// Borderless; hover lifts the artwork slightly (not with Reduce Motion).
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
    @Environment(\.streamlyReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            ArtworkImage(url: artworkURL, maxPointSize: (width ?? Theme.posterMaxWidth) * 1.5,
                         placeholderSymbol: placeholderSymbol, title: title)
                .aspectRatio(AppLayout.posterAspect, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay { if hovering { AppColors.hover } }
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.poster, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AppRadius.poster, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                }
                .overlay(alignment: .topTrailing) { CardBadges(isFavorite: isFavorite, isWatched: isWatched) }
                .overlay(alignment: .bottom) {
                    if let progress, progress > 0, !isWatched {
                        WatchProgressBar(fraction: progress).padding(.horizontal, AppSpacing.xs).padding(.bottom, AppSpacing.xs)
                    }
                }
                .scaleEffect(AppMotion.hoverScale(hovering, reduceMotion: reduceMotion))
                .shadow(color: .black.opacity(hovering ? 0.28 : 0.12), radius: hovering ? 10 : 3, y: hovering ? 6 : 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppTypography.mediaTitle)
                    .foregroundStyle(AppColors.textPrimary)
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
        .onHover { over in withAnimation(AppMotion.animation(AppMotion.hover, reduceMotion: reduceMotion)) { hovering = over } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var metadataLine: some View {
        let parts = [subtitle, rating.map { "★ \(Theme.rating($0))" }].compactMap { $0 }
        Text(parts.isEmpty ? " " : parts.joined(separator: "  ·  "))
            .font(AppTypography.metadata)
            .foregroundStyle(AppColors.textSecondary)
            .lineLimit(1)
            .accessibilityHidden(parts.isEmpty)
    }

    private var accessibilityText: String {
        var parts = [title]
        if let subtitle { parts.append(subtitle) }
        if let rating { parts.append("rated \(Theme.rating(rating))") }
        if isFavorite { parts.append("favorite") }
        if isWatched { parts.append("watched") }
        if let progress, progress > 0, !isWatched { parts.append("\(Int(progress * 100)) percent watched") }
        return parts.joined(separator: ", ")
    }
}

/// Favorite / watched markers in a dark capsule (readable on any artwork;
/// shapes, not only color, carry the meaning).
struct CardBadges: View {
    var isFavorite = false
    var isWatched = false

    var body: some View {
        if isFavorite || isWatched {
            HStack(spacing: 4) {
                if isWatched {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.white)
                }
                if isFavorite {
                    Image(systemName: "star.fill").foregroundStyle(AppColors.favorite)
                }
            }
            .font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(.black.opacity(0.6), in: Capsule())
            .padding(AppSpacing.xs)
            .accessibilityHidden(true)
        }
    }
}

/// A 16:9 card (Continue Watching, episodes, history).
struct LandscapeCard: View {
    let title: String
    var subtitle: String?
    let artworkURL: URL?
    var progress: Double?
    var caption: String?
    var placeholderSymbol = "play.rectangle"
    var width: CGFloat = AppLayout.shelfLandscapeWidth
    var artworkMode: ContentMode = .fill
    var showsPlayOnHover = true
    /// The artwork is a 2:3 poster: shown whole over a blurred copy instead
    /// of being cropped to 16:9.
    var artworkIsPoster = false
    @State private var hovering = false
    @Environment(\.streamlyReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            artwork
                .frame(width: width, height: width / AppLayout.landscapeAspect)
                .background(AppColors.placeholder)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 6) {
                        Spacer()
                        if let caption {
                            Text(caption)
                                .font(AppTypography.badge)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(.black.opacity(0.6), in: Capsule())
                        }
                        if let progress { WatchProgressBar(fraction: progress) }
                    }
                    .padding(AppSpacing.xs)
                }
                .overlay {
                    if hovering && showsPlayOnHover {
                        ZStack {
                            Color.black.opacity(0.25)
                            Image(systemName: "play.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(.ultraThinMaterial, in: Circle())
                                .environment(\.colorScheme, .dark)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                }
                .scaleEffect(AppMotion.hoverScale(hovering, reduceMotion: reduceMotion))
                .shadow(color: .black.opacity(hovering ? 0.28 : 0.12), radius: hovering ? 10 : 3, y: hovering ? 6 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(AppTypography.mediaTitle).foregroundStyle(AppColors.textPrimary).lineLimit(1).help(title)
                Text(subtitle ?? " ").font(AppTypography.metadata).foregroundStyle(AppColors.textSecondary).lineLimit(1)
            }
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .onHover { over in withAnimation(AppMotion.animation(AppMotion.hover, reduceMotion: reduceMotion)) { hovering = over } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var artwork: some View {
        if artworkIsPoster, artworkURL != nil {
            // Overlays take the card's size, so neither layer can grow it.
            Color.clear
                .overlay {
                    ArtworkImage(url: artworkURL, maxPointSize: 160, placeholderSymbol: placeholderSymbol, contentMode: .fill)
                        .blur(radius: 18)
                        .overlay(Color.black.opacity(0.3))
                }
                .overlay(alignment: .leading) {
                    ArtworkImage(url: artworkURL, maxPointSize: width * 0.9, placeholderSymbol: placeholderSymbol, title: title, contentMode: .fit)
                        .aspectRatio(AppLayout.posterAspect, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                        .padding(AppSpacing.xs)
                }
                .clipped()
        } else {
            ArtworkImage(url: artworkURL, maxPointSize: width * 1.2, placeholderSymbol: placeholderSymbol, title: title,
                         contentMode: artworkMode)
        }
    }
}

/// Compact channel tile (logo, name, group) for Home and Favorites.
struct ChannelTile: View {
    let channel: ChannelSummary
    var isPlaying = false
    var width: CGFloat = AppLayout.channelCardWidth
    @State private var hovering = false

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            ChannelLogoView(url: channel.logoURL, name: channel.name, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name).font(AppTypography.mediaTitle).foregroundStyle(AppColors.textPrimary).lineLimit(1)
                Text(channel.groupName.isEmpty ? "Live" : channel.groupName)
                    .font(AppTypography.metadata).foregroundStyle(AppColors.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(AppSpacing.sm)
        .frame(width: width, height: 64)
        .background(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).fill(hovering ? AppColors.elevated : AppColors.surface))
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .strokeBorder(isPlaying ? AppColors.accent : AppColors.border.opacity(0.6), lineWidth: isPlaying ? 1.5 : 0.5)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(channel.name)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// A titled horizontal row of cards.
struct Shelf<Content: View>: View {
    let title: String
    var count: Int?
    var action: (title: String, run: () -> Void)?
    var spacing: CGFloat = AppSpacing.md
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            SectionHeader(title: title, count: count, action: action)
                .padding(.horizontal, AppSpacing.page)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: spacing) { content }
                    .padding(.horizontal, AppSpacing.page)
                    .padding(.vertical, AppSpacing.xxs)
            }
            .scrollClipDisabled()
        }
    }
}

/// Shelf / section heading with an optional count and "See All" action.
struct SectionHeader: View {
    let title: String
    var count: Int?
    var action: (title: String, run: () -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.xs) {
            Text(title)
                .font(AppTypography.sectionTitle)
                .foregroundStyle(AppColors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let count {
                Text(count, format: .number)
                    .font(AppTypography.metadata)
                    .monospacedDigit()
                    .foregroundStyle(AppColors.textTertiary)
            }
            Spacer(minLength: AppSpacing.xs)
            if let action {
                Button(action: action.run) {
                    HStack(spacing: 2) {
                        Text(action.title)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    }
                    .font(AppTypography.secondary.weight(.medium))
                    .foregroundStyle(AppColors.textSecondary)
                }
                .buttonStyle(.plain)
                .hoverHighlight()
            }
        }
    }
}

/// Columns for a poster grid that fit the available width.
enum PosterGrid {
    static let spacing = AppSpacing.lg

    static func columns(for width: CGFloat, size: PosterSize = .medium, margin: CGFloat = AppSpacing.page) -> [GridItem] {
        [GridItem(.flexible(minimum: size.minimumWidth * 0.8, maximum: size.minimumWidth * 1.35), spacing: spacing, alignment: .top)]
            .repeated(count(for: width, size: size, margin: margin))
    }

    /// Adaptive 2:3 poster columns for grids that don't measure their width.
    static func adaptive(size: PosterSize = .medium) -> [GridItem] {
        [GridItem(.adaptive(minimum: size.minimumWidth, maximum: size.minimumWidth * 1.35), spacing: spacing, alignment: .top)]
    }

    /// Number of columns at `width` (tested in DesignSystemTests).
    static func count(for width: CGFloat, size: PosterSize = .medium, margin: CGFloat = AppSpacing.page) -> Int {
        let available = max(width - margin * 2, size.minimumWidth)
        return max(2, Int((available + spacing) / (size.minimumWidth + spacing)))
    }
}

private extension Array {
    func repeated(_ count: Int) -> [Element] { Array((0..<count).flatMap { _ in self }) }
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
        .font(AppTypography.metadata.weight(.semibold))
        .foregroundStyle(AppColors.textPrimary)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(AppColors.textPrimary.opacity(0.1), in: RoundedRectangle(cornerRadius: AppRadius.badge, style: .continuous))
    }
}
