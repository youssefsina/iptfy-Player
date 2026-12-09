import SwiftUI

/// One search field for everything: channels, movies, series and categories,
/// grouped by type, best matches first. Local only.
struct GlobalSearchView: View {
    @Bindable var model: AppModel
    @Bindable var search: GlobalSearchViewModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.title3)
                TextField("Search channels, movies, series and categories", text: $search.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { openFirst() }
                    .accessibilityIdentifier("search.field")
                if search.isSearching { ProgressView().controlSize(.small) }
                if !search.query.isEmpty {
                    Button { search.clear() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                        .help("Clear search (Esc)")
                        .accessibilityIdentifier("search.clear")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, Theme.contentPadding)
            .padding(.vertical, 14)
            Divider()
            results
        }
        // Focus after the section switch has settled: setting it in the
        // same update as the navigation change is ignored.
        .task(id: model.navigation.searchFocusRequest) {
            try? await Task.sleep(for: .milliseconds(80))
            focused = true
        }
    }

    @ViewBuilder
    private var results: some View {
        if !search.hasQuery {
            ContentUnavailableView("Search Your Library", systemImage: "magnifyingglass",
                                   description: Text("Find live channels, movies, series and categories across all your playlists. Arabic, French and English titles match with or without accents."))
        } else if search.isEmpty && !search.isSearching {
            ContentUnavailableView.search(text: search.query)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if !search.channels.isEmpty {
                        group("Live Channels", key: "channels", count: search.channels.count) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 360), spacing: 10)], alignment: .leading, spacing: 8) {
                                ForEach(search.channels.prefix(search.limit("channels"))) { channel in
                                    Button { model.playChannel(channel) } label: {
                                        HStack(spacing: 10) {
                                            ChannelLogoView(url: channel.logoURL, name: channel.name, size: 34)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(channel.name).lineLimit(1)
                                                if !channel.groupName.isEmpty {
                                                    Text(channel.groupName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                                }
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .padding(8)
                                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("search.channel")
                                }
                            }
                        }
                    }
                    posterGroup("Movies", key: "movies", items: search.movies)
                    posterGroup("Series", key: "series", items: search.series)
                    if !search.categories.isEmpty {
                        group("Categories", key: "categories", count: search.categories.count) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 10)], alignment: .leading, spacing: 8) {
                                ForEach(search.categories.prefix(search.limit("categories"))) { hit in
                                    Button { model.open(hit) } label: {
                                        HStack {
                                            Image(systemName: symbol(for: hit)).foregroundStyle(.tint).frame(width: 20)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(hit.name).lineLimit(1)
                                                Text("\(kindName(hit)) · \(hit.playlistName)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                            Spacer(minLength: 0)
                                            Text(hit.count, format: .number).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                        }
                                        .padding(8)
                                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("search.category")
                                }
                            }
                        }
                    }
                }
                .padding(Theme.contentPadding)
            }
            .accessibilityIdentifier("search.results")
        }
    }

    @ViewBuilder
    private func posterGroup(_ title: String, key: String, items: [CatalogItem]) -> some View {
        if !items.isEmpty {
            group(title, key: key, count: items.count) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.posterMinWidth, maximum: Theme.posterMaxWidth), spacing: Theme.spacing, alignment: .top)],
                          alignment: .leading, spacing: 18) {
                    ForEach(items.prefix(search.limit(key))) { item in
                        Button { model.open(item) } label: {
                            PosterCard(title: item.title, artworkURL: item.artworkURL, subtitle: item.year.map(String.init),
                                       rating: item.rating, isFavorite: model.library.isFavorite(item.ref),
                                       placeholderSymbol: item.kind == .movie ? "film" : "tv")
                        }
                        .buttonStyle(.plain)
                        .contextMenu { CatalogItemMenu(model: model, item: item) }
                        .accessibilityIdentifier("search.\(item.kind == .movie ? "movie" : "series")")
                    }
                }
            }
        }
    }

    private func group<Content: View>(_ title: String, key: String, count: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title3.weight(.semibold))
                Text(count, format: .number).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
            }
            content()
            if count > search.limit(key) {
                Button("Show More") { search.showMore(key) }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("search.more.\(key)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search.group.\(key)")
    }

    private func openFirst() {
        if let channel = search.channels.first { model.playChannel(channel) }
        else if let movie = search.movies.first { model.open(movie) }
        else if let series = search.series.first { model.open(series) }
    }

    private func symbol(for hit: CategoryHit) -> String {
        switch hit.kind {
        case .live: "dot.radiowaves.left.and.right"
        case .content(let kind, _): kind == .movie ? "film" : "tv"
        }
    }

    private func kindName(_ hit: CategoryHit) -> String {
        switch hit.kind {
        case .live: "Live TV"
        case .content(let kind, _): kind == .movie ? "Movies" : "Series"
        }
    }
}
