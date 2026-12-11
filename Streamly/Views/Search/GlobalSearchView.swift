import SwiftUI

/// One search field for everything: channels, movies, series and categories,
/// grouped by type, best matches first. Local only.
struct GlobalSearchView: View {
    @Bindable var model: AppModel
    @Bindable var search: GlobalSearchViewModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            SearchField(prompt: "Search channels, movies, series and categories", text: $search.query, focus: $focused,
                        identifier: "search.field", clearIdentifier: "search.clear", onSubmit: openFirst,
                        large: true, isBusy: search.isSearching, onClear: { search.clear() })
                .frame(maxWidth: AppSpacing.readableWidth)
                .padding(.horizontal, AppSpacing.page)
                .padding(.vertical, AppSpacing.md)
            results
        }
        .background(AppColors.background)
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
            EmptyStateView(symbol: "magnifyingglass", title: "Search Your Library",
                           message: "Find live channels, movies, series and categories across all your playlists. Arabic, French and English titles match with or without accents.")
        } else if search.isEmpty && !search.isSearching {
            EmptyStateView(symbol: "magnifyingglass", title: "No Results for “\(search.query)”",
                           message: "Check the spelling or try a shorter search.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.xxl) {
                    if !search.channels.isEmpty {
                        group("Live Channels", key: "channels", count: search.channels.count) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 340), spacing: AppSpacing.xs)], alignment: .leading, spacing: AppSpacing.xs) {
                                ForEach(search.channels.prefix(search.limit("channels"))) { channel in
                                    Button { model.playChannel(channel) } label: {
                                        ResultRow {
                                            ChannelLogoView(url: channel.logoURL, name: channel.name, size: 34)
                                        } title: {
                                            channel.name
                                        } subtitle: {
                                            channel.groupName.isEmpty ? "Live TV" : channel.groupName
                                        } trailing: {
                                            EmptyView()
                                        }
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
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: AppSpacing.xs)], alignment: .leading, spacing: AppSpacing.xs) {
                                ForEach(search.categories.prefix(search.limit("categories"))) { hit in
                                    Button { model.open(hit) } label: {
                                        ResultRow {
                                            Image(systemName: symbol(for: hit)).foregroundStyle(AppColors.accent).frame(width: 34)
                                        } title: {
                                            hit.name
                                        } subtitle: {
                                            "\(kindName(hit)) · \(hit.playlistName)"
                                        } trailing: {
                                            Text(hit.count, format: .number).font(AppTypography.metadata).foregroundStyle(AppColors.textTertiary).monospacedDigit()
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("search.category")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, AppSpacing.page)
                .padding(.vertical, AppSpacing.sm)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("search.results")
        }
    }

    @ViewBuilder
    private func posterGroup(_ title: String, key: String, items: [CatalogItem]) -> some View {
        if !items.isEmpty {
            group(title, key: key, count: items.count) {
                LazyVGrid(columns: PosterGrid.adaptive(size: model.settings.posterSize), alignment: .leading, spacing: AppSpacing.xl) {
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
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            SectionHeader(title: title, count: count)
            content()
            if count > search.limit(key) {
                Button("Show More") { search.showMore(key) }
                    .buttonStyle(SecondaryButtonStyle())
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

/// Compact search result row with hover feedback.
private struct ResultRow<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    var title: () -> String
    var subtitle: () -> String
    @ViewBuilder var trailing: Trailing
    @State private var hovering = false

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                Text(title()).font(AppTypography.bodyEmphasized).foregroundStyle(AppColors.textPrimary).lineLimit(1)
                Text(subtitle()).font(AppTypography.metadata).foregroundStyle(AppColors.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(AppSpacing.xs)
        .background(hovering ? AppColors.elevated : AppColors.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).strokeBorder(AppColors.border.opacity(0.5), lineWidth: 0.5) }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
