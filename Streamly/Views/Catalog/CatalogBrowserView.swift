import SwiftUI

/// Movies or Series: category column, search, sort, playlist filter and a
/// lazily paged, adaptive poster grid. Shared by both screens.
struct CatalogBrowserView: View {
    @Bindable var model: AppModel
    @Bindable var browser: CatalogBrowserViewModel
    @FocusState private var searchFocused: Bool
    @State private var progress = ProgressSnapshot()

    private var library: PlaylistLibrary { model.library }
    private var idPrefix: String { browser.kind == .movie ? "movies" : "series" }

    var body: some View {
        HStack(spacing: 0) {
            if !categoriesHidden {
                categoryColumn
                    .frame(width: AppLayout.categoryColumnWidth.ideal)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                Divider()
            }
            VStack(spacing: 0) {
                filterBar
                content
            }
            .background(AppColors.background)
        }
        .animation(AppMotion.animation(AppMotion.standard, reduceMotion: reduceMotion), value: categoriesHidden)
        .navigationSubtitle(countText)
        .toolbar { toolbar }
        .task(id: browser.signature) { await browser.activate() }
        .task(id: library.progressRevision) { progress = library.progressSnapshot() }
        .onChange(of: model.navigation.searchFocusRequest) { _, _ in searchFocused = true }
    }

    @Environment(\.streamlyReduceMotion) private var reduceMotion
    @SceneStorage("catalog.categoriesHidden") private var categoriesHidden = false

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                categoriesHidden.toggle()
            } label: {
                Label(categoriesHidden ? "Show Categories" : "Hide Categories", systemImage: "sidebar.squares.left")
            }
            .help(categoriesHidden ? "Show categories" : "Hide categories")
            .accessibilityIdentifier("\(idPrefix).toggleCategories")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            PosterSizeMenu(settings: model.settings)
            Button {
                library.refreshAll()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .help("Refresh all enabled playlists (⌘R)")
            .disabled(library.playlists.isEmpty)
        }
    }

    // MARK: Categories

    private var categoryColumn: some View {
        List(selection: Binding(get: { browser.category.map(CategoryRow.category) ?? .all },
                                set: { browser.category = $0.flatMap(\.selection) })) {
            CountedRow(title: browser.kind == .movie ? "All Movies" : "All Series",
                       symbol: browser.kind == .movie ? "film.stack" : "square.stack", count: libraryTotal)
                .tag(CategoryRow?.some(.all))
                .accessibilityIdentifier("\(idPrefix).allCategories")
            ForEach(browser.categoryPlaylists) { playlist in
                let categories = browser.categories[playlist.id] ?? []
                if !categories.isEmpty {
                    Section(browser.categoryPlaylists.count > 1 ? playlist.name : "Categories") {
                        ForEach(categories) { category in
                            CountedRow(title: category.name, symbol: nil, count: category.itemCount)
                                .help(category.name)
                                .tag(CategoryRow?.some(.category(CategorySelection(playlistID: playlist.id, categoryID: category.categoryID))))
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(AppColors.sidebar)
        .accessibilityIdentifier("\(idPrefix).categories")
    }

    // MARK: Filter bar

    private var filterBar: some View {
        HStack(spacing: AppSpacing.sm) {
            SearchField(prompt: browser.kind == .movie ? "Search movies" : "Search series", text: $browser.searchText,
                        focus: $searchFocused, identifier: "\(idPrefix).search", clearIdentifier: "\(idPrefix).clearSearch")
                .frame(maxWidth: 320)

            Text(browser.selectedCategoryName.map { "\($0) · \(countText)" } ?? countText)
                .font(AppTypography.secondary)
                .monospacedDigit()
                .foregroundStyle(AppColors.textSecondary)
                .lineLimit(1)
                .accessibilityIdentifier("\(idPrefix).count")

            Spacer(minLength: AppSpacing.xs)

            if browser.playlists.count > 1 {
                Picker("Playlist", selection: $browser.scope) {
                    Text("All Playlists").tag(CatalogBrowserViewModel.PlaylistScope.all)
                    ForEach(browser.playlists) { playlist in
                        Text(playlist.name).tag(CatalogBrowserViewModel.PlaylistScope.playlist(playlist.id))
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help("Show one playlist")
                .accessibilityIdentifier("\(idPrefix).playlistFilter")
            }

            Picker(selection: $browser.sort) {
                ForEach(browser.sortOptions) { Text($0.title).tag($0) }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .labelsHidden()
            .fixedSize()
            .help("Sort order")
            .accessibilityIdentifier("\(idPrefix).sort")
        }
        .padding(.horizontal, AppSpacing.page)
        .padding(.vertical, AppSpacing.sm)
    }

    private var libraryTotal: Int {
        library.playlists.filter(\.isEnabled).reduce(0) { $0 + (browser.kind == .movie ? $1.movieCount : $1.seriesCount) }
    }

    private var countText: String {
        let noun = browser.kind == .movie ? (browser.totalCount == 1 ? "movie" : "movies") : "series"
        return "\(browser.totalCount.formatted()) \(noun)"
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch browser.phase {
        case .idle:
            skeleton
        case .loading where browser.items.isEmpty:
            skeleton.accessibilityIdentifier("\(idPrefix).loading")
        case .failed(let message):
            ErrorStateView(title: "Couldn't Load \(browser.title)", message: message) {
                Button("Try Again") { browser.reload() }.buttonStyle(PrimaryButtonStyle())
                Button("Playlists") { model.navigation.go(.playlists) }.buttonStyle(SecondaryButtonStyle())
            }
        default:
            if browser.items.isEmpty {
                emptyState
            } else {
                grid
            }
        }
    }

    private var skeleton: some View {
        GeometryReader { proxy in
            SkeletonPosterGrid(columns: PosterGrid.columns(for: proxy.size.width, size: model.settings.posterSize))
                .padding(.horizontal, AppSpacing.page)
                .padding(.top, AppSpacing.xs)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !browser.searchText.isEmpty {
            EmptyStateView(symbol: "magnifyingglass", title: "No Results for “\(browser.searchText)”",
                           message: "Check the spelling or try another title.")
        } else if browser.playlists.isEmpty {
            EmptyStateView(symbol: browser.kind == .movie ? "film" : "tv", title: browser.kind == .movie ? "No Movies" : "No Series",
                           message: library.jobs.values.contains(where: \.isRunning)
                               ? "Your playlists are being updated."
                               : "None of your playlists provide \(browser.kind == .movie ? "movies" : "series"). Xtream Codes accounts usually include them.") {
                Button("Manage Playlists") { model.navigation.go(.playlists) }.buttonStyle(SecondaryButtonStyle())
            }
            .accessibilityIdentifier("\(idPrefix).empty")
        } else {
            EmptyStateView(symbol: "square.dashed", title: "Nothing Here", message: "This category is empty.")
        }
    }

    private var grid: some View {
        GeometryReader { proxy in
            ScrollView {
                LazyVGrid(columns: PosterGrid.columns(for: proxy.size.width, size: model.settings.posterSize),
                          alignment: .leading, spacing: AppSpacing.xl) {
                    ForEach(browser.items) { item in
                        Button { model.open(item) } label: { card(item) }
                            .buttonStyle(.plain)
                            .contextMenu { CatalogItemMenu(model: model, item: item) }
                            .accessibilityIdentifier("\(idPrefix).item")
                            .onAppear { browser.loadMoreIfNeeded(after: item) }
                    }
                }
                .padding(.horizontal, AppSpacing.page)
                .padding(.top, AppSpacing.xxs)
                .padding(.bottom, AppSpacing.xl)
                if browser.isLoadingMore {
                    ProgressView().controlSize(.small).padding(.bottom, AppSpacing.lg)
                }
            }
            .accessibilityIdentifier("\(idPrefix).grid")
        }
    }

    private func card(_ item: CatalogItem) -> some View {
        let entry = progress.byID[item.id]
        let inProgress = entry.flatMap { !$0.isFinished ? $0.fraction : nil }
        return PosterCard(
            title: item.title, artworkURL: item.artworkURL,
            subtitle: item.year.map(String.init), rating: item.rating,
            isFavorite: library.isFavorite(item.ref),
            progress: item.kind == .movie ? inProgress : nil,
            isWatched: item.kind == .movie && entry?.isFinished == true,
            placeholderSymbol: item.kind == .movie ? "film" : "tv"
        )
        .overlay(alignment: .topLeading) {
            if item.kind == .series, progress.seriesInProgress.contains(item.id) {
                Text("WATCHING")
                    .font(AppTypography.badge)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(AppColors.accent, in: Capsule())
                    .foregroundStyle(.white)
                    .padding(AppSpacing.xs)
            }
        }
    }
}

/// Sidebar-style row: optional symbol, title, trailing count.
struct CountedRow: View {
    let title: String
    let symbol: String?
    let count: Int

    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            if let symbol {
                Label(title, systemImage: symbol).lineLimit(1)
            } else {
                Text(title).lineLimit(1)
            }
            Spacer(minLength: AppSpacing.xxs)
            if count > 0 {
                Text(count, format: .number)
                    .font(AppTypography.metadata)
                    .monospacedDigit()
                    .foregroundStyle(AppColors.textTertiary)
            }
        }
    }
}

/// Toolbar menu for the poster grid density (also in Settings ▸ Appearance).
struct PosterSizeMenu: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Menu {
            Picker("Poster Size", selection: $settings.posterSize) {
                ForEach(PosterSize.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Poster Size", systemImage: "square.grid.3x2")
        }
        .help("Poster size")
        .accessibilityIdentifier("toolbar.posterSize")
    }
}

/// Selection model of the category column ("All" or one category).
enum CategoryRow: Hashable {
    case all
    case category(CategorySelection)

    var selection: CategorySelection? {
        if case .category(let selection) = self { return selection }
        return nil
    }
}
