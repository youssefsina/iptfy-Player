import SwiftUI

/// Filter + sort + count bar shared by the library screens.
struct LibraryFilterBar<Trailing: View>: View {
    @Binding var filter: FavoritesFilter
    @Binding var sort: LibrarySort
    let filters: [FavoritesFilter]
    let count: String
    let identifier: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            if filters.count > 2 {
                Picker("Show", selection: $filter) {
                    ForEach(filters) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .labelsHidden()
                .accessibilityIdentifier("\(identifier).filter")
            }
            Text(count)
                .font(AppTypography.secondary)
                .foregroundStyle(AppColors.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
                .accessibilityIdentifier("\(identifier).count")
            Spacer(minLength: AppSpacing.xs)
            Picker("Sort", selection: $sort) {
                ForEach(LibrarySort.allCases) { Text($0.title).tag($0) }
            }
            .fixedSize()
            .labelsHidden()
            .help("Sort order")
            .accessibilityLabel("Sort order")
            .accessibilityIdentifier("\(identifier).sort")
            trailing
        }
        .padding(.horizontal, AppSpacing.page)
        .padding(.vertical, AppSpacing.sm)
    }
}

extension LibraryFilterBar where Trailing == EmptyView {
    init(filter: Binding<FavoritesFilter>, sort: Binding<LibrarySort>, filters: [FavoritesFilter], count: String, identifier: String) {
        self.init(filter: filter, sort: sort, filters: filters, count: count, identifier: identifier) { EmptyView() }
    }
}

/// Unfinished movies and episodes, most recent first.
struct ContinueWatchingView: View {
    let model: AppModel
    @State private var filter: FavoritesFilter = .all
    @State private var sort: LibrarySort = .recent

    var body: some View {
        let all = model.library.continueWatching
        let entries = LibraryListing.progress(all, filter: filter, sort: sort)
        VStack(spacing: 0) {
            if !all.isEmpty {
                LibraryFilterBar(filter: $filter, sort: $sort,
                                 filters: LibraryListing.availableFilters(for: all.map(\.kind), allowsLive: false),
                                 count: entries.count == 1 ? "1 title" : "\(entries.count) titles", identifier: "continueWatching")
            }
            if all.isEmpty {
                EmptyStateView(symbol: "play.circle", title: "Nothing to Continue",
                               message: "Movies and episodes you stop partway through appear here.")
            } else if entries.isEmpty {
                EmptyStateView(symbol: "line.3.horizontal.decrease.circle", title: "Nothing Here",
                               message: "No \(filter.title.lowercased()) to continue.")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 320), spacing: AppSpacing.lg, alignment: .top)],
                              alignment: .leading, spacing: AppSpacing.xl) {
                        ForEach(entries) { entry in
                            ContinueWatchingCard(model: model, entry: entry, width: 260)
                        }
                    }
                    .padding(.horizontal, AppSpacing.page)
                    .padding(.vertical, AppSpacing.md)
                }
            }
        }
        .background(AppColors.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("continueWatching")
    }
}

/// Favorites of every kind with a filter.
struct FavoritesView: View {
    let model: AppModel
    @State private var filter: FavoritesFilter = .all
    @State private var sort: LibrarySort = .recent

    var body: some View {
        let all = model.library.favoriteItems
        let entries = LibraryListing.entries(all, filter: filter, sort: sort)
        VStack(spacing: 0) {
            LibraryFilterBar(filter: $filter, sort: $sort, filters: FavoritesFilter.allCases,
                             count: entries.count == 1 ? "1 favorite" : "\(entries.count) favorites", identifier: "favorites")
            if entries.isEmpty {
                EmptyStateView(symbol: "star", title: all.isEmpty ? "No Favorites" : "No \(filter.title) Favorites",
                               message: "Add channels, movies and series to your favorites with the star button.")
            } else {
                ScrollView {
                    LazyVGrid(columns: PosterGrid.adaptive(size: model.settings.posterSize), alignment: .leading, spacing: AppSpacing.xl) {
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
                    .padding(.horizontal, AppSpacing.page)
                    .padding(.vertical, AppSpacing.md)
                }
            }
        }
        .background(AppColors.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("favorites")
    }
}

/// A channel shown in a poster grid (logo centered on a 2:3 card).
struct ChannelPosterCard: View {
    let entry: LibraryEntry
    let available: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xxs + 2) {
            ZStack {
                RoundedRectangle(cornerRadius: AppRadius.poster, style: .continuous).fill(AppColors.surface)
                RoundedRectangle(cornerRadius: AppRadius.poster, style: .continuous).strokeBorder(AppColors.border.opacity(0.6), lineWidth: 0.5)
                ChannelLogoView(url: entry.artworkURL, name: entry.title, size: 72)
            }
            .aspectRatio(AppLayout.posterAspect, contentMode: .fit)
            .overlay(alignment: .topLeading) {
                Text("LIVE").font(AppTypography.badge).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(AppColors.live, in: RoundedRectangle(cornerRadius: AppRadius.badge))
                    .padding(AppSpacing.xs)
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: "star.fill").foregroundStyle(AppColors.favorite).padding(AppSpacing.xs).accessibilityLabel("Favorite")
            }
            Text(entry.title).font(AppTypography.mediaTitle).foregroundStyle(AppColors.textPrimary).lineLimit(2)
            Text(available ? (entry.subtitle ?? "Live TV") : "Not in your playlists").font(AppTypography.metadata)
                .foregroundStyle(AppColors.textSecondary).lineLimit(1)
        }
        .opacity(available ? 1 : 0.6)
        .contentShape(Rectangle())
    }
}

/// History of channels, movies and episodes, newest first.
struct RecentlyWatchedView: View {
    let model: AppModel
    @State private var confirmClear = false
    @State private var filter: FavoritesFilter = .all
    @State private var sort: LibrarySort = .recent

    var body: some View {
        let all = model.library.historyItems
        let entries = LibraryListing.entries(all, filter: filter, sort: sort)
        VStack(spacing: 0) {
            LibraryFilterBar(filter: $filter, sort: $sort, filters: FavoritesFilter.allCases,
                             count: entries.count == 1 ? "1 item" : "\(entries.count) items", identifier: "recents") {
                Button("Clear History…", role: .destructive) { confirmClear = true }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(all.isEmpty)
                    .accessibilityIdentifier("recents.clear")
            }
            if entries.isEmpty {
                EmptyStateView(symbol: "clock", title: all.isEmpty ? "Nothing Watched Yet" : "Nothing Here",
                               message: all.isEmpty ? "Channels, movies and episodes you play appear here."
                                                    : "No \(filter.title.lowercased()) in your history.")
            } else {
                List {
                    ForEach(entries) { entry in
                        HistoryRow(model: model, entry: entry)
                            .contextMenu { LibraryEntryMenu(model: model, entry: entry, isHistory: true) }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .accessibilityIdentifier("recents.list")
            }
        }
        .confirmationDialog("Clear your viewing history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { model.library.clearHistory() }
                .accessibilityIdentifier("recents.confirmClear")
        } message: {
            Text("Recently watched channels, movies and episodes will be removed. Favorites and resume positions are kept.")
        }
        .background(AppColors.background)
        .accessibilityElement(children: .contain)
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
                Text(entry.title).font(AppTypography.bodyEmphasized).foregroundStyle(AppColors.textPrimary).lineLimit(1)
                Text([kindName, entry.subtitle].compactMap { $0 }.joined(separator: " · "))
                    .font(AppTypography.metadata).foregroundStyle(AppColors.textSecondary).lineLimit(1)
            }
            Spacer()
            Text(entry.date.formatted(.relative(presentation: .named)))
                .font(AppTypography.metadata).foregroundStyle(AppColors.textTertiary).lineLimit(1)
            if let progress = resumable {
                Button("Resume") { model.resume(progress) }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("recents.resume")
            } else {
                Button(entry.kind == .channel ? "Play" : "Open") { model.open(entry) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            Button { model.library.removeHistoryEntry(entry.ref) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Remove from History")
                .accessibilityIdentifier("recents.remove")
        }
        .padding(.vertical, AppSpacing.xxs)
        .listRowSeparator(.hidden)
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
