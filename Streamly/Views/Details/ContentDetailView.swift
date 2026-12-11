import SwiftUI

/// Movie or series details, pushed on a section's navigation stack.
struct ContentDetailView: View {
    let model: AppModel
    let route: ContentRoute

    var body: some View {
        switch route.kind {
        case .movie: MovieDetailView(model: model, viewModel: MovieDetailViewModel(route: route, library: model.library))
        case .series: SeriesDetailView(model: model, viewModel: SeriesDetailViewModel(route: route, library: model.library))
        }
    }
}

/// Cinematic header shared by movie and series details: full-bleed
/// backdrop fading into the page, poster, title block. Text sits on the
/// faded part, so it stays readable whatever the backdrop.
struct DetailHeader<Info: View>: View {
    let backdropURL: URL?
    let posterURL: URL?
    let title: String
    var placeholderSymbol = "film"
    @ViewBuilder var info: Info

    var body: some View {
        ViewThatFits(in: .horizontal) {
            layout(showsPoster: true).frame(minWidth: 700)
            layout(showsPoster: false)
        }
    }

    private func layout(showsPoster: Bool) -> some View {
        ZStack(alignment: .bottomLeading) {
            ArtworkImage(url: backdropURL, maxPointSize: 1600, placeholderSymbol: placeholderSymbol)
                .frame(maxWidth: .infinity)
                .frame(height: 440)
                .clipped()
                .overlay {
                    LinearGradient(stops: [.init(color: AppColors.background.opacity(0.1), location: 0),
                                           .init(color: AppColors.background.opacity(0.55), location: 0.45),
                                           .init(color: AppColors.background.opacity(0.94), location: 0.78),
                                           .init(color: AppColors.background, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay {
                    LinearGradient(colors: [AppColors.background.opacity(0.7), .clear], startPoint: .leading, endPoint: .center)
                }
                .accessibilityHidden(true)
            HStack(alignment: .bottom, spacing: AppSpacing.xl) {
                if showsPoster {
                    ArtworkImage(url: posterURL, maxPointSize: 300, placeholderSymbol: placeholderSymbol, title: title)
                        .frame(width: 168, height: 252)
                        .clipShape(RoundedRectangle(cornerRadius: AppRadius.poster, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: AppRadius.poster, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: AppSpacing.sm) { info }
                    .frame(maxWidth: AppSpacing.readableWidth, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AppSpacing.page + AppSpacing.xs)
            .padding(.bottom, AppSpacing.xs)
        }
    }
}

/// Labeled credit (Director, Cast…) that tolerates missing values.
struct CreditRow: View {
    let label: String
    let value: String?

    var body: some View {
        if let value, !value.isEmpty {
            GridRow(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(AppColors.textSecondary).gridColumnAlignment(.trailing)
                Text(value).textSelection(.enabled).lineLimit(4).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Movie

struct MovieDetailView: View {
    let model: AppModel
    @State var viewModel: MovieDetailViewModel

    private var preference: ResumePreference { model.settings.resumePreference }

    var body: some View {
        Group {
            switch viewModel.phase {
            case .loading:
                LoadingStateView()
            case .unavailable:
                EmptyStateView(symbol: "film", title: "No Longer Available",
                               message: "“\(viewModel.route.title)” isn't in this playlist anymore.")
            case .loaded:
                content
            }
        }
        .navigationTitle(viewModel.title)
        .background(AppColors.background)
        .task { await viewModel.load() }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.xl) {
                DetailHeader(backdropURL: viewModel.backdropURL, posterURL: viewModel.posterURL, title: viewModel.title) {
                    Text(viewModel.title)
                        .font(AppTypography.hero)
                        .foregroundStyle(AppColors.textPrimary)
                        .lineLimit(3)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("detail.title")
                    if let original = viewModel.info?.originalName, original != viewModel.title {
                        Text(original).font(AppTypography.panelTitle.weight(.regular)).foregroundStyle(AppColors.textSecondary).lineLimit(1)
                    }
                    metadata
                    actions
                }
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    if let message = viewModel.detailsError {
                        Label(message, systemImage: "info.circle").font(AppTypography.body).foregroundStyle(AppColors.textSecondary)
                    }
                    if let plot = viewModel.info?.plot {
                        Text(plot)
                            .font(AppTypography.synopsis)
                            .lineSpacing(3)
                            .foregroundStyle(AppColors.textPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: AppSpacing.readableWidth, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("detail.plot")
                    }
                    Grid(alignment: .leading, horizontalSpacing: AppSpacing.md, verticalSpacing: AppSpacing.xs) {
                        CreditRow(label: "Director", value: viewModel.info?.director)
                        CreditRow(label: "Cast", value: viewModel.info?.cast)
                        CreditRow(label: "Country", value: viewModel.info?.country)
                        CreditRow(label: "Released", value: releaseDate)
                    }
                    .font(AppTypography.body)
                    .frame(maxWidth: AppSpacing.readableWidth, alignment: .leading)
                }
                .padding(.horizontal, AppSpacing.page + AppSpacing.xs)
                .padding(.bottom, AppSpacing.xxl)
            }
        }
        .ignoresSafeArea(edges: .top)
    }

    /// Full release date, only when it says more than the year badge.
    private var releaseDate: String? {
        guard let date = viewModel.info?.releaseDate, !date.isEmpty else { return nil }
        return viewModel.year.map(String.init) == date ? nil : date
    }

    private var metadata: some View {
        HStack(spacing: AppSpacing.xs) {
            if let year = viewModel.year { MetadataBadge(text: String(year)) }
            if let duration = viewModel.duration, duration > 0 { MetadataBadge(text: Theme.duration(duration), systemImage: "clock") }
            if let rating = viewModel.rating { MetadataBadge(text: Theme.rating(rating), systemImage: "star.fill") }
            if let genre = viewModel.info?.genre { Text(genre).font(AppTypography.body).foregroundStyle(AppColors.textSecondary).lineLimit(1) }
            if let progress = viewModel.progress, progress.isFinished {
                MetadataBadge(text: "Watched", systemImage: "checkmark")
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: AppSpacing.xs) {
            if let resume = viewModel.resumePosition {
                if preference == .alwaysStartOver {
                    playButton("Play", systemImage: "play.fill", id: "detail.play", resume: false, prominent: true)
                    playButton("Resume from \(Theme.timecode(resume))", systemImage: "gobackward", id: "detail.resume", resume: true)
                } else {
                    playButton("Resume from \(Theme.timecode(resume))", systemImage: "play.fill", id: "detail.resume", resume: true, prominent: true)
                    playButton("Play from Beginning", systemImage: "backward.end.fill", id: "detail.playFromBeginning", resume: false)
                }
            } else {
                playButton("Play", systemImage: "play.fill", id: "detail.play", resume: false, prominent: true)
            }
            FavoriteButton(isFavorite: viewModel.isFavorite) { viewModel.toggleFavorite() }
            Menu {
                Button(viewModel.progress?.isFinished == true ? "Mark as Unwatched" : "Mark as Watched") {
                    viewModel.markWatched(viewModel.progress?.isFinished != true)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(AppColors.textPrimary.opacity(0.09), in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More")
        }
        if let progress = viewModel.progress, !progress.isFinished, let fraction = progress.fraction, viewModel.resumePosition != nil {
            HStack(spacing: 8) {
                WatchProgressBar(fraction: fraction).frame(width: 160)
                if let remaining = progress.remaining { Text("\(Theme.duration(remaining)) left").font(AppTypography.metadata).foregroundStyle(AppColors.textSecondary) }
            }
        }
    }

    private func playButton(_ title: String, systemImage: String, id: String, resume: Bool, prominent: Bool = false) -> some View {
        Button {
            guard let item = viewModel.vodItem() else { return }
            model.play(item, resume: resume)
        } label: {
            Label(title, systemImage: systemImage).frame(minWidth: prominent ? 96 : nil)
        }
        .buttonStyle(ProminenceStyle(prominent: prominent))
        .keyboardShortcut(prominent ? .defaultAction : nil)
        .accessibilityIdentifier(id)
    }
}

/// Accent button for the primary action, tinted otherwise.
struct ProminenceStyle: PrimitiveButtonStyle {
    let prominent: Bool
    func makeBody(configuration: Configuration) -> some View {
        if prominent {
            Button(role: configuration.role, action: configuration.trigger) { configuration.label }.buttonStyle(PrimaryButtonStyle(large: true))
        } else {
            Button(role: configuration.role, action: configuration.trigger) { configuration.label }.buttonStyle(SecondaryButtonStyle(large: true))
        }
    }
}

/// Add/Remove favorite with an animated star (no animation with Reduce Motion).
struct FavoriteButton: View {
    let isFavorite: Bool
    let action: () -> Void
    @Environment(\.streamlyReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Label {
                Text(isFavorite ? "Favorite" : "Add to Favorites")
            } icon: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .foregroundStyle(isFavorite ? AppColors.favorite : AppColors.textPrimary)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
        }
        .buttonStyle(SecondaryButtonStyle(large: true))
        .help(isFavorite ? "Remove from Favorites" : "Add to Favorites")
        .accessibilityLabel(isFavorite ? "Remove from Favorites" : "Add to Favorites")
        .accessibilityIdentifier("detail.favorite")
    }
}

// MARK: - Series

struct SeriesDetailView: View {
    let model: AppModel
    @State var viewModel: SeriesDetailViewModel

    var body: some View {
        Group {
            switch viewModel.phase {
            case .loading:
                LoadingStateView()
            case .unavailable:
                EmptyStateView(symbol: "tv", title: "No Longer Available",
                               message: "“\(viewModel.route.title)” isn't in this playlist anymore.")
            case .loaded:
                content
            }
        }
        .navigationTitle(viewModel.title)
        .background(AppColors.background)
        .task { await viewModel.load() }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.xl) {
                DetailHeader(backdropURL: viewModel.backdropURL, posterURL: viewModel.posterURL, title: viewModel.title,
                             placeholderSymbol: "tv") {
                    Text(viewModel.title)
                        .font(AppTypography.hero)
                        .foregroundStyle(AppColors.textPrimary)
                        .lineLimit(3)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("detail.title")
                    HStack(spacing: AppSpacing.xs) {
                        if let year = viewModel.item?.year { MetadataBadge(text: String(year)) }
                        if let rating = viewModel.item?.rating { MetadataBadge(text: Theme.rating(rating), systemImage: "star.fill") }
                        if !viewModel.seasons.isEmpty {
                            let regular = viewModel.seasons.filter { $0.number != 0 }.count
                            MetadataBadge(text: regular == 1 ? "1 Season" : "\(regular) Seasons")
                        }
                        if let genre = viewModel.genre { Text(genre).font(AppTypography.body).foregroundStyle(AppColors.textSecondary).lineLimit(1) }
                    }
                    HStack(spacing: AppSpacing.xs) {
                        if let target = viewModel.playTarget {
                            Button {
                                play(target.episode, from: target.position)
                            } label: {
                                Label(target.title, systemImage: "play.fill").frame(minWidth: 96)
                            }
                            .buttonStyle(PrimaryButtonStyle(large: true))
                            .keyboardShortcut(.defaultAction)
                            .accessibilityIdentifier("detail.playSeries")
                        } else if viewModel.episodesPhase == .loading {
                            ProgressView().controlSize(.small)
                        }
                        FavoriteButton(isFavorite: viewModel.isFavorite) { viewModel.toggleFavorite() }
                    }
                }
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    if let plot = viewModel.plot {
                        Text(plot)
                            .font(AppTypography.synopsis)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .frame(maxWidth: AppSpacing.readableWidth, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Grid(alignment: .leading, horizontalSpacing: AppSpacing.md, verticalSpacing: AppSpacing.xs) {
                        CreditRow(label: "Cast", value: viewModel.cast)
                    }
                    .font(AppTypography.body)
                    episodes
                        .padding(.top, AppSpacing.xs)
                }
                .padding(.horizontal, AppSpacing.page + AppSpacing.xs)
                .padding(.bottom, AppSpacing.xxl)
            }
        }
        .ignoresSafeArea(edges: .top)
    }

    @ViewBuilder
    private var episodes: some View {
        switch viewModel.episodesPhase {
        case .loading:
            HStack { ProgressView().controlSize(.small); Text("Loading episodes…").foregroundStyle(.secondary) }
                .padding(.top, 8)
        case .empty:
            Label("The provider hasn't listed any episodes for this series.", systemImage: "info.circle")
                .foregroundStyle(.secondary)
        case .failed(let message):
            HStack {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                Button("Try Again") { Task { await viewModel.retryEpisodes() } }
            }
        case .loaded:
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                seasonPicker
                if let season = viewModel.currentSeason {
                    if let overview = season.overview {
                        Text(overview).font(AppTypography.body).foregroundStyle(AppColors.textSecondary).lineLimit(3)
                            .frame(maxWidth: AppSpacing.readableWidth, alignment: .leading)
                    }
                    let progress = viewModel.progress
                    let upNext = viewModel.playTarget?.episode.key
                    LazyVStack(alignment: .leading, spacing: AppSpacing.xxs) {
                        ForEach(season.episodes) { episode in
                            EpisodeRow(episode: episode, progress: progress[episode.key],
                                       minimumSeconds: model.library.progressPolicy.minimumSeconds,
                                       fallbackArtwork: viewModel.posterURL, isUpNext: episode.key == upNext,
                                       seriesPlot: viewModel.plot) { position in
                                play(episode, from: position)
                            }
                            .contextMenu { episodeMenu(episode, progress: progress[episode.key]) }
                        }
                    }
                    .frame(maxWidth: 980, alignment: .leading)
                    .accessibilityIdentifier("detail.episodes")
                }
            }
        }
    }

    /// Season chips (scroll horizontally when there are many). Specials
    /// come last, as EpisodeNavigator orders them.
    @ViewBuilder
    private var seasonPicker: some View {
        let seasons = viewModel.seasons
        let current = viewModel.currentSeason?.number ?? seasons.first?.number
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Episodes").font(AppTypography.sectionTitle).accessibilityAddTraits(.isHeader)
                if let season = viewModel.currentSeason {
                    Text("\(season.episodes.count)").font(AppTypography.metadata).foregroundStyle(AppColors.textTertiary)
                }
            }
            if seasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: AppSpacing.xs) {
                        ForEach(seasons) { season in
                            SeasonChip(title: season.title, isSelected: season.number == current) {
                                viewModel.selectedSeason = season.number
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Seasons")
                .accessibilityIdentifier("detail.seasonPicker")
            }
        }
    }

    @ViewBuilder
    private func episodeMenu(_ episode: EpisodeItem, progress: ProgressEntry?) -> some View {
        Button("Play") { play(episode, from: resumable(progress)) }
        if resumable(progress) != nil {
            Button("Play from Beginning") { play(episode, from: nil) }
        }
        Divider()
        Button(progress?.isFinished == true ? "Mark as Unwatched" : "Mark as Watched") {
            viewModel.markWatched(episode, progress?.isFinished != true)
        }
    }

    private func resumable(_ progress: ProgressEntry?) -> Double? {
        guard let progress, !progress.isFinished, progress.position >= model.library.progressPolicy.minimumSeconds else { return nil }
        return model.settings.resumePreference == .alwaysStartOver ? nil : progress.position
    }

    private func play(_ episode: EpisodeItem, from position: Double?) {
        guard let item = viewModel.vodItem(episode) else { return }
        model.vod.play(item, from: position, seasons: viewModel.seasons, series: viewModel.item)
    }
}

/// Season selector chip. Selection is shown by fill and weight, not only color.
struct SeasonChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(isSelected ? AppTypography.bodyEmphasized : AppTypography.body)
                .foregroundStyle(isSelected ? AppColors.background : AppColors.textPrimary)
                .padding(.horizontal, AppSpacing.md)
                .frame(height: 30)
                .background(Capsule().fill(isSelected ? AppColors.textPrimary : AppColors.textPrimary.opacity(hovering ? 0.12 : 0.07)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One episode: thumbnail, number, title, duration, plot, progress, watched.
/// The episode to resume next is highlighted ("Up Next").
struct EpisodeRow: View {
    let episode: EpisodeItem
    let progress: ProgressEntry?
    let minimumSeconds: Double
    let fallbackArtwork: URL?
    var isUpNext = false
    var seriesPlot: String?
    var onPlay: (Double?) -> Void
    @State private var hovering = false

    var body: some View {
        Button {
            onPlay(resumePosition)
        } label: {
            HStack(alignment: .top, spacing: AppSpacing.md) {
                ArtworkImage(url: ArtworkURL.validated(episode.episode.imageURL) ?? fallbackArtwork, maxPointSize: 220,
                             placeholderSymbol: "play.rectangle")
                    .frame(width: 168, height: 94.5)
                    .clipShape(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                    .overlay(alignment: .bottom) {
                        if let fraction = progress?.fraction, progress?.isFinished == false, fraction > 0 {
                            WatchProgressBar(fraction: fraction).padding(6)
                        }
                    }
                    .overlay {
                        if hovering {
                            Image(systemName: "play.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.black.opacity(0.5), in: Circle())
                        }
                    }
                VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                    if isUpNext {
                        Text(resumePosition == nil ? "UP NEXT" : "CONTINUE")
                            .font(AppTypography.badge)
                            .tracking(0.8)
                            .foregroundStyle(AppColors.accent)
                    }
                    HStack(spacing: 6) {
                        Text("\(episode.displayNumber)").font(AppTypography.bodyEmphasized).foregroundStyle(AppColors.textTertiary).monospacedDigit()
                        Text(episode.episode.title).font(AppTypography.bodyEmphasized).foregroundStyle(AppColors.textPrimary).lineLimit(2)
                        if progress?.isFinished == true {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(AppColors.textSecondary)
                                .help("Watched").accessibilityLabel("Watched")
                        }
                    }
                    HStack(spacing: AppSpacing.xs) {
                        if let seconds = episode.episode.durationSeconds, seconds > 0 {
                            Text(Theme.duration(Double(seconds)))
                        }
                        if let date = episode.episode.releaseDate, !date.isEmpty { Text(date) }
                        if let remaining = progress?.remaining, progress?.isFinished == false, resumePosition != nil {
                            Text("\(Theme.duration(remaining)) left").foregroundStyle(AppColors.accent)
                        }
                    }
                    .font(AppTypography.metadata)
                    .foregroundStyle(AppColors.textSecondary)
                    if let plot = episodePlot {
                        Text(plot).font(AppTypography.secondary).foregroundStyle(AppColors.textSecondary).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(AppSpacing.xs)
            .background {
                RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                    .fill(isUpNext ? AppColors.selection : hovering ? AppColors.hover : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("episode.row")
    }

    /// Providers often repeat the series synopsis on every episode: hide it then.
    private var episodePlot: String? {
        guard let plot = episode.episode.plot, !plot.isEmpty else { return nil }
        if let seriesPlot, plot.trimmingCharacters(in: .whitespacesAndNewlines) == seriesPlot.trimmingCharacters(in: .whitespacesAndNewlines) { return nil }
        return plot
    }

    private var resumePosition: Double? {
        guard let progress, !progress.isFinished, progress.position >= minimumSeconds else { return nil }
        return progress.position
    }
}
