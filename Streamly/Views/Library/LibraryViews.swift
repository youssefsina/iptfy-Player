import SwiftUI

/// Unfinished movies and episodes, most recent first.
struct ContinueWatchingView: View {
    let model: AppModel

    var body: some View {
        let entries = model.library.continueWatching
        Group {
            if entries.isEmpty {
                ContentUnavailableView("Nothing to Continue", systemImage: "play.circle",
                                       description: Text("Movies and episodes you stop partway through appear here."))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 320), spacing: 18, alignment: .top)],
                              alignment: .leading, spacing: 22) {
                        ForEach(entries) { entry in
                            ContinueWatchingCard(model: model, entry: entry, width: 260)
                        }
                    }
                    .padding(Theme.contentPadding)
                }
            }
        }
        .accessibilityIdentifier("continueWatching")
    }
}

enum FavoritesFilter: String, CaseIterable, Identifiable {
    case all, live, movies, series
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .live: "Live TV"
        case .movies: "Movies"
        case .series: "Series"
        }
    }
    func includes(_ kind: LibraryItemKind) -> Bool {
        switch self {
        case .all: true
        case .live: kind == .channel
        case .movies: kind == .movie
        case .series: kind == .series || kind == .episode
        }
    }
}

/// Favorites of every kind with a filter.
struct FavoritesView: View {
    let model: AppModel
    @State private var filter: FavoritesFilter = .all

    var body: some View {
        let entries = model.library.favoriteItems.filter { filter.includes($0.kind) }
        VStack(spacing: 0) {
            HStack {
                Picker("Show", selection: $filter) {
                    ForEach(FavoritesFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .labelsHidden()
                .accessibilityIdentifier("favorites.filter")
                Spacer()
                Text("\(entries.count) favorites").foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, Theme.contentPadding)
            .padding(.vertical, 12)
            Divider()
            if entries.isEmpty {
                ContentUnavailableView("No Favorites", systemImage: "star",
                                       description: Text("Add channels, movies and series to your favorites with the star button."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.posterMinWidth, maximum: Theme.posterMaxWidth), spacing: Theme.spacing, alignment: .top)],
                              alignment: .leading, spacing: 22) {
                        ForEach(entries) { entry in
                            Button { model.open(entry) } label: {
                                if entry.kind == .channel {
                                    ChannelPosterCard(entry: entry, available: model.library.catalog.channel(for: entry.ref) != nil)
                                } else {
                                    PosterCard(title: entry.title, artworkURL: entry.artworkURL, subtitle: entry.subtitle, isFavorite: true,
                                               placeholderSymbol: entry.kind == .movie ? "film" : "tv")
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu { LibraryEntryMenu(model: model, entry: entry, isHistory: false) }
                            .accessibilityIdentifier("favorites.item")
                        }
                    }
                    .padding(Theme.contentPadding)
                }
            }
        }
        .accessibilityIdentifier("favorites")
    }
}

/// A channel shown in a poster grid (logo centered on a 2:3 card).
struct ChannelPosterCard: View {
    let entry: LibraryEntry
    let available: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.posterRadius, style: .continuous).fill(.quaternary.opacity(0.6))
                ChannelLogoView(url: entry.artworkURL, name: entry.title, size: 72)
            }
            .aspectRatio(Theme.posterAspect, contentMode: .fit)
            .overlay(alignment: .topTrailing) {
                Image(systemName: "star.fill").foregroundStyle(.yellow).padding(8)
            }
            Text(entry.title).font(.callout.weight(.medium)).lineLimit(2)
            Text(available ? (entry.subtitle ?? "Live TV") : "Not in your playlists").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .opacity(available ? 1 : 0.6)
        .contentShape(Rectangle())
    }
}

/// History of channels, movies and episodes, newest first.
struct RecentlyWatchedView: View {
    let model: AppModel
    @State private var confirmClear = false

    var body: some View {
        let entries = model.library.historyItems
        VStack(spacing: 0) {
            HStack {
                Text("\(entries.count) items").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Clear History…", role: .destructive) { confirmClear = true }
                    .disabled(entries.isEmpty)
                    .accessibilityIdentifier("recents.clear")
            }
            .padding(.horizontal, Theme.contentPadding)
            .padding(.vertical, 12)
            Divider()
            if entries.isEmpty {
                ContentUnavailableView("Nothing Watched Yet", systemImage: "clock",
                                       description: Text("Channels, movies and episodes you play appear here."))
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(entries) { entry in
                        HistoryRow(model: model, entry: entry)
                            .contextMenu { LibraryEntryMenu(model: model, entry: entry, isHistory: true) }
                    }
                }
                .listStyle(.inset)
                .accessibilityIdentifier("recents.list")
            }
        }
        .confirmationDialog("Clear your viewing history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { model.library.clearHistory() }
                .accessibilityIdentifier("recents.confirmClear")
        } message: {
            Text("Recently watched channels, movies and episodes will be removed. Favorites and resume positions are kept.")
        }
        .accessibilityIdentifier("recents")
    }
}

struct HistoryRow: View {
    let model: AppModel
    let entry: LibraryEntry

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if entry.kind == .channel {
                    ChannelLogoView(url: entry.artworkURL, name: entry.title, size: 44)
                } else {
                    ArtworkImage(url: entry.artworkURL, maxPointSize: 90, placeholderSymbol: entry.kind == .movie ? "film" : "tv")
                        .frame(width: 44, height: 66)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }
            .frame(width: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).lineLimit(1)
                Text([kindName, entry.subtitle].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(entry.date.formatted(.relative(presentation: .named)))
                .font(.caption).foregroundStyle(.secondary)
            if let progress = resumable {
                Button("Resume") { model.resume(progress) }
                    .accessibilityIdentifier("recents.resume")
            } else {
                Button(entry.kind == .channel ? "Play" : "Open") { model.open(entry) }
            }
            Button { model.library.removeHistoryEntry(entry.ref) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Remove from History")
                .accessibilityIdentifier("recents.remove")
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recents.row")
    }

    private var kindName: String {
        switch entry.kind {
        case .channel: "Live TV"
        case .movie: "Movie"
        case .series: "Series"
        case .episode: "Episode"
        }
    }

    private var resumable: ProgressEntry? {
        guard entry.kind == .movie || entry.kind == .episode,
              let progress = model.library.progress(playlistID: entry.playlistID, key: entry.key),
              !progress.isFinished, progress.position >= model.library.progressPolicy.minimumSeconds else { return nil }
        return progress
    }
}
