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

/// Backdrop header shared by movie and series details.
struct DetailHeader<Info: View>: View {
    let backdropURL: URL?
    let posterURL: URL?
    let title: String
    var placeholderSymbol = "film"
    @ViewBuilder var info: Info

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ArtworkImage(url: backdropURL, maxPointSize: 1400, placeholderSymbol: placeholderSymbol)
                .frame(maxWidth: .infinity)
                .frame(height: 380)
                .clipped()
                .overlay {
                    LinearGradient(colors: [.clear, Color(nsColor: .windowBackgroundColor).opacity(0.85), Color(nsColor: .windowBackgroundColor)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .accessibilityHidden(true)
            HStack(alignment: .bottom, spacing: 24) {
                ArtworkImage(url: posterURL, maxPointSize: 300, placeholderSymbol: placeholderSymbol, title: title)
                    .frame(width: 180, height: 270)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.posterRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.posterRadius, style: .continuous).strokeBorder(.primary.opacity(0.1)))
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
                VStack(alignment: .leading, spacing: 10) { info }
                    .frame(maxWidth: 720, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.contentPadding + 8)
            .padding(.bottom, 8)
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
                Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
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
                ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unavailable:
                ContentUnavailableView("No Longer Available", systemImage: "film",
                                       description: Text("“\(viewModel.route.title)” isn't in this playlist anymore."))
            case .loaded:
                content
            }
        }
        .navigationTitle(viewModel.title)
        .task { await viewModel.load() }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                DetailHeader(backdropURL: viewModel.backdropURL, posterURL: viewModel.posterURL, title: viewModel.title) {
                    Text(viewModel.title)
                        .font(.largeTitle.weight(.bold))
                        .lineLimit(3)
                        .accessibilityIdentifier("detail.title")
                    if let original = viewModel.info?.originalName, original != viewModel.title {
                        Text(original).font(.title3).foregroundStyle(.secondary).lineLimit(1)
                    }
                    metadata
                    actions
                }
                VStack(alignment: .leading, spacing: 18) {
                    if let message = viewModel.detailsError {
                        Label(message, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                    }
                    if let plot = viewModel.info?.plot {
                        Text(plot)
                            .font(.body)
                            .textSelection(.enabled)
                            .frame(maxWidth: 760, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("detail.plot")
                    }
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                        CreditRow(label: "Genre", value: viewModel.info?.genre)
                        CreditRow(label: "Director", value: viewModel.info?.director)
                        CreditRow(label: "Cast", value: viewModel.info?.cast)
                        CreditRow(label: "Country", value: viewModel.info?.country)
                        CreditRow(label: "Released", value: viewModel.info?.releaseDate)
                    }
                    .font(.callout)
                    .frame(maxWidth: 760, alignment: .leading)
                }
                .padding(.horizontal, Theme.contentPadding + 8)
                .padding(.bottom, 32)
            }
        }
        .ignoresSafeArea(edges: .top)
    }

    private var metadata: some View {
        HStack(spacing: 8) {
            if let year = viewModel.year { MetadataBadge(text: String(year)) }
            if let duration = viewModel.duration, duration > 0 { MetadataBadge(text: Theme.duration(duration), systemImage: "clock") }
            if let rating = viewModel.rating { MetadataBadge(text: Theme.rating(rating), systemImage: "star.fill") }
            if let genre = viewModel.info?.genre { Text(genre).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
            if let progress = viewModel.progress, progress.isFinished {
                MetadataBadge(text: "Watched", systemImage: "checkmark")
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 10) {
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
            Button { viewModel.toggleFavorite() } label: {
                Label(viewModel.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                      systemImage: viewModel.isFavorite ? "star.fill" : "star")
            }
            .controlSize(.large)
            .accessibilityIdentifier("detail.favorite")
            Menu {
                Button(viewModel.progress?.isFinished == true ? "Mark as Unwatched" : "Mark as Watched") {
                    viewModel.markWatched(viewModel.progress?.isFinished != true)
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .controlSize(.large)
            .help("More")
        }
        if let progress = viewModel.progress, !progress.isFinished, let fraction = progress.fraction, viewModel.resumePosition != nil {
            HStack(spacing: 8) {
                WatchProgressBar(fraction: fraction).frame(width: 160)
                if let remaining = progress.remaining { Text("\(Theme.duration(remaining)) left").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private func playButton(_ title: String, systemImage: String, id: String, resume: Bool, prominent: Bool = false) -> some View {
        Button {
            guard let item = viewModel.vodItem() else { return }
            model.play(item, resume: resume)
        } label: {
            Label(title, systemImage: systemImage).frame(minWidth: prominent ? 110 : nil)
        }
        .controlSize(.large)
        .buttonStyle(ProminenceStyle(prominent: prominent))
        .keyboardShortcut(prominent ? .defaultAction : nil)
        .accessibilityIdentifier(id)
    }
}

/// `.borderedProminent` for the primary action, `.bordered` otherwise.
struct ProminenceStyle: PrimitiveButtonStyle {
    let prominent: Bool
    func makeBody(configuration: Configuration) -> some View {
        if prominent {
            Button(role: configuration.role, action: configuration.trigger) { configuration.label }.buttonStyle(.borderedProminent)
        } else {
            Button(role: configuration.role, action: configuration.trigger) { configuration.label }.buttonStyle(.bordered)
        }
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
                ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unavailable:
                ContentUnavailableView("No Longer Available", systemImage: "tv",
                                       description: Text("“\(viewModel.route.title)” isn't in this playlist anymore."))
            case .loaded:
                content
            }
        }
        .navigationTitle(viewModel.title)
        .task { await viewModel.load() }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                DetailHeader(backdropURL: viewModel.backdropURL, posterURL: viewModel.posterURL, title: viewModel.title,
                             placeholderSymbol: "tv") {
                    Text(viewModel.title)
                        .font(.largeTitle.weight(.bold))
                        .lineLimit(3)
                        .accessibilityIdentifier("detail.title")
                    HStack(spacing: 8) {
                        if let year = viewModel.item?.year { MetadataBadge(text: String(year)) }
                        if let rating = viewModel.item?.rating { MetadataBadge(text: Theme.rating(rating), systemImage: "star.fill") }
                        if !viewModel.seasons.isEmpty {
                            let regular = viewModel.seasons.filter { $0.number != 0 }.count
                            MetadataBadge(text: regular == 1 ? "1 Season" : "\(regular) Seasons")
                        }
                        if let genre = viewModel.genre { Text(genre).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    HStack(spacing: 10) {
                        if let target = viewModel.playTarget {
                            Button {
                                play(target.episode, from: target.position)
                            } label: {
                                Label(target.title, systemImage: "play.fill").frame(minWidth: 120)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .keyboardShortcut(.defaultAction)
                            .accessibilityIdentifier("detail.playSeries")
                        } else if viewModel.episodesPhase == .loading {
                            ProgressView().controlSize(.small)
                        }
                        Button { viewModel.toggleFavorite() } label: {
                            Label(viewModel.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                                  systemImage: viewModel.isFavorite ? "star.fill" : "star")
                        }
                        .controlSize(.large)
                        .accessibilityIdentifier("detail.favorite")
                    }
                }
                VStack(alignment: .leading, spacing: 16) {
                    if let plot = viewModel.plot {
                        Text(plot).textSelection(.enabled).frame(maxWidth: 760, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                        CreditRow(label: "Cast", value: viewModel.cast)
                        CreditRow(label: "Released", value: viewModel.item?.year.map(String.init))
                    }
                    .font(.callout)
                    episodes
                }
                .padding(.horizontal, Theme.contentPadding + 8)
                .padding(.bottom, 32)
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
            VStack(alignment: .leading, spacing: 12) {
                seasonPicker
                if let season = viewModel.currentSeason {
                    if let overview = season.overview {
                        Text(overview).font(.callout).foregroundStyle(.secondary).lineLimit(3).frame(maxWidth: 760, alignment: .leading)
                    }
                    let progress = viewModel.progress
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(season.episodes) { episode in
                            EpisodeRow(episode: episode, progress: progress[episode.key],
                                       minimumSeconds: model.library.progressPolicy.minimumSeconds,
                                       fallbackArtwork: viewModel.posterURL) { position in
                                play(episode, from: position)
                            }
                            .contextMenu { episodeMenu(episode, progress: progress[episode.key]) }
                            Divider().opacity(0.4)
                        }
                    }
                    .accessibilityIdentifier("detail.episodes")
                }
            }
        }
    }

    @ViewBuilder
    private var seasonPicker: some View {
        let seasons = viewModel.seasons
        HStack {
            Text("Episodes").font(.title3.weight(.semibold))
            Spacer()
            if seasons.count > 1 {
                Picker("Season", selection: Binding(get: { viewModel.currentSeason?.number ?? seasons[0].number },
                                                    set: { viewModel.selectedSeason = $0 })) {
                    ForEach(seasons) { season in
                        Text("\(season.title) (\(season.episodes.count))").tag(season.number)
                    }
                }
                .fixedSize()
                .accessibilityIdentifier("detail.seasonPicker")
            } else if let only = seasons.first {
                Text(only.title).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 900)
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

/// One episode: thumbnail, number, title, duration, plot, progress, watched.
struct EpisodeRow: View {
    let episode: EpisodeItem
    let progress: ProgressEntry?
    let minimumSeconds: Double
    let fallbackArtwork: URL?
    var onPlay: (Double?) -> Void
    @State private var hovering = false

    var body: some View {
        Button {
            onPlay(resumePosition)
        } label: {
            HStack(alignment: .top, spacing: 14) {
                ArtworkImage(url: ArtworkURL.validated(episode.episode.imageURL) ?? fallbackArtwork, maxPointSize: 220,
                             placeholderSymbol: "play.rectangle")
                    .frame(width: 176, height: 99)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(alignment: .bottom) {
                        if let fraction = progress?.fraction, progress?.isFinished == false, fraction > 0 {
                            WatchProgressBar(fraction: fraction).padding(6)
                        }
                    }
                    .overlay {
                        if hovering {
                            Image(systemName: "play.circle.fill").font(.system(size: 30))
                                .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.45))
                        }
                    }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("\(episode.displayNumber).").font(.headline).foregroundStyle(.secondary).monospacedDigit()
                        Text(episode.episode.title).font(.headline).lineLimit(2)
                        if progress?.isFinished == true {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                                .help("Watched").accessibilityLabel("Watched")
                        }
                    }
                    HStack(spacing: 8) {
                        if let seconds = episode.episode.durationSeconds, seconds > 0 {
                            Text(Theme.duration(Double(seconds)))
                        }
                        if let date = episode.episode.releaseDate, !date.isEmpty { Text(date) }
                        if let remaining = progress?.remaining, progress?.isFinished == false, resumePosition != nil {
                            Text("\(Theme.duration(remaining)) left").foregroundStyle(.tint)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if let plot = episode.episode.plot {
                        Text(plot).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 6)
            .background(hovering ? Color.primary.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("episode.row")
    }

    private var resumePosition: Double? {
        guard let progress, !progress.isFinished, progress.position >= minimumSeconds else { return nil }
        return progress.position
    }
}
