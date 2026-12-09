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
            categoryColumn
                .frame(width: 230)
            Divider()
            VStack(spacing: 0) {
                header
                Divider()
                content
            }
        }
        .task(id: browser.signature) { await browser.activate() }
        .task(id: library.progressRevision) { progress = library.progressSnapshot() }
        .onChange(of: model.navigation.searchFocusRequest) { _, _ in searchFocused = true }
    }

    // MARK: Categories

    private var categoryColumn: some View {
        List(selection: Binding(get: { browser.category.map(CategoryRow.category) ?? .all },
                                set: { browser.category = $0.flatMap(\.selection) })) {
            Label(browser.kind == .movie ? "All Movies" : "All Series", systemImage: browser.kind == .movie ? "film.stack" : "square.stack")
                .tag(CategoryRow?.some(.all))
                .accessibilityIdentifier("\(idPrefix).allCategories")
            ForEach(browser.categoryPlaylists) { playlist in
                let categories = browser.categories[playlist.id] ?? []
                if !categories.isEmpty {
                    Section(browser.categoryPlaylists.count > 1 ? playlist.name : "Categories") {
                        ForEach(categories) { category in
                            HStack {
                                Text(category.name).lineLimit(1)
                                Spacer(minLength: 4)
                                if category.itemCount > 0 {
                                    Text(category.itemCount, format: .number)
                                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                                }
                            }
                            .help(category.name)
                            .tag(CategoryRow?.some(.category(CategorySelection(playlistID: playlist.id, categoryID: category.categoryID))))
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityIdentifier("\(idPrefix).categories")
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(browser.selectedCategoryName ?? browser.title)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                Text(countText)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("\(idPrefix).count")
                Spacer()
            }
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(browser.kind == .movie ? "Search movies" : "Search series", text: $browser.searchText)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .accessibilityIdentifier("\(idPrefix).search")
                    if !browser.searchText.isEmpty {
                        Button { browser.searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear search")
                        .accessibilityIdentifier("\(idPrefix).clearSearch")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                .frame(maxWidth: 360)

                Spacer()

                if browser.playlists.count > 1 {
                    Picker("Playlist", selection: $browser.scope) {
                        Text("All Playlists").tag(CatalogBrowserViewModel.PlaylistScope.all)
                        ForEach(browser.playlists) { playlist in
                            Text(playlist.name).tag(CatalogBrowserViewModel.PlaylistScope.playlist(playlist.id))
                        }
                    }
                    .fixedSize()
                    .accessibilityIdentifier("\(idPrefix).playlistFilter")
                }

                Picker("Sort", selection: $browser.sort) {
                    ForEach(browser.sortOptions) { Text($0.title).tag($0) }
                }
                .fixedSize()
                .accessibilityIdentifier("\(idPrefix).sort")
            }
        }
        .padding(.horizontal, Theme.contentPadding)
        .padding(.vertical, 12)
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
            ProgressView(browser.kind == .movie ? "Loading movies…" : "Loading series…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loading where browser.items.isEmpty:
            ProgressView(browser.kind == .movie ? "Loading movies…" : "Loading series…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("\(idPrefix).loading")
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't Load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { browser.reload() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            if browser.items.isEmpty {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                grid
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !browser.searchText.isEmpty {
            ContentUnavailableView.search(text: browser.searchText)
        } else if browser.playlists.isEmpty {
            ContentUnavailableView {
                Label(browser.kind == .movie ? "No Movies" : "No Series", systemImage: browser.kind == .movie ? "film" : "tv")
            } description: {
                Text(library.jobs.values.contains(where: \.isRunning)
                     ? "Your playlists are being updated."
                     : "None of your playlists provide \(browser.kind == .movie ? "movies" : "series"). Xtream Codes accounts usually include them.")
            } actions: {
                Button("Manage Playlists") { model.navigation.go(.playlists) }
            }
            .accessibilityIdentifier("\(idPrefix).empty")
        } else {
            ContentUnavailableView("Nothing Here", systemImage: "square.dashed",
                                   description: Text("This category is empty."))
        }
    }

    private var grid: some View {
        GeometryReader { proxy in
            ScrollView {
                LazyVGrid(columns: PosterGrid.columns(for: proxy.size.width), alignment: .leading, spacing: 22) {
                    ForEach(browser.items) { item in
                        Button { model.open(item) } label: { card(item) }
                            .buttonStyle(.plain)
                            .contextMenu { CatalogItemMenu(model: model, item: item) }
                            .accessibilityIdentifier("\(idPrefix).item")
                            .onAppear { browser.loadMoreIfNeeded(after: item) }
                    }
                }
                .padding(Theme.contentPadding)
                if browser.isLoadingMore {
                    ProgressView().padding(.bottom, 20)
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
                Text("Watching")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
                    .padding(8)
            }
        }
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
