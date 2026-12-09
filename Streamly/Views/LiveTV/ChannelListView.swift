import SwiftUI

/// Middle column: searchable, lazily rendered channel list.
struct ChannelListView: View {
    @Bindable var liveTV: LiveTVViewModel
    var onOpenFullscreen: () -> Void
    var focusRequest: Int
    @FocusState private var searchFocused: Bool
    @State private var pendingPlay: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            list
        }
        .onChange(of: searchFocused) { _, focused in liveTV.isSearchFocused = focused }
        .onChange(of: focusRequest) { _, _ in searchFocused = true }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(liveTV.sectionTitle)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text(liveTV.visibleChannels.count, format: .number)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("channels.count")
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search channels, numbers, categories", text: $liveTV.searchText)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit {
                        if let first = liveTV.visibleChannels.first { liveTV.play(first) }
                    }
                    .accessibilityIdentifier("channels.search")
                if !liveTV.searchText.isEmpty {
                    Button {
                        liveTV.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                    .accessibilityIdentifier("channels.clearSearch")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var list: some View {
        if liveTV.visibleChannels.isEmpty {
            emptyState
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: $liveTV.channelListSelection) {
                ForEach(liveTV.visibleChannels) { channel in
                    ChannelRow(
                        channel: channel,
                        isFavorite: liveTV.isFavorite(channel),
                        isCurrent: liveTV.isCurrent(channel),
                        showsGroup: !isGroupSection,
                        onToggleFavorite: { liveTV.toggleFavorite(channel) }
                    )
                    .tag(channel.id)
                }
            }
            .listStyle(.inset)
            .accessibilityIdentifier("channels.list")
            .contextMenu(forSelectionType: ChannelSummary.ID.self) { ids in
                if let channel = channel(for: ids.first) {
                    Button("Play") { liveTV.play(channel) }
                    Button("Play Full Screen") {
                        liveTV.play(channel)
                        onOpenFullscreen()
                    }
                    Divider()
                    Button(liveTV.isFavorite(channel) ? "Remove from Favorites" : "Add to Favorites") {
                        liveTV.toggleFavorite(channel)
                    }
                    if !channel.groupName.isEmpty {
                        Button("Show “\(channel.groupName)”") {
                            liveTV.searchText = ""
                            liveTV.selection = .group(GroupKey(playlistID: channel.playlistID, name: channel.groupName))
                        }
                    }
                }
            } primaryAction: { ids in
                // Double-click / Return: play and go full screen.
                guard let channel = channel(for: ids.first) else { return }
                pendingPlay?.cancel()
                if !liveTV.isCurrent(channel) { liveTV.play(channel) }
                onOpenFullscreen()
            }
            .onChange(of: liveTV.channelListSelection) { _, newValue in
                scheduleSelectionPlay(newValue)
            }
        }
    }

    private var isGroupSection: Bool {
        if case .group = liveTV.channelSection { return true }
        return false
    }

    private func channel(for id: ChannelSummary.ID?) -> ChannelSummary? {
        guard let id, let index = liveTV.library.catalog.indexByID[id] else { return nil }
        return liveTV.library.catalog.channels[index]
    }

    /// Selecting a row plays it. A short delay coalesces fast arrow-key
    /// navigation so we don't open a stream for every row passed over.
    private func scheduleSelectionPlay(_ id: ChannelSummary.ID?) {
        pendingPlay?.cancel()
        guard let channel = channel(for: id), !liveTV.isCurrent(channel) else { return }
        pendingPlay = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            liveTV.play(channel)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !liveTV.searchText.isEmpty {
            ContentUnavailableView.search(text: liveTV.searchText)
        } else {
            switch liveTV.channelSection {
            case .favorites:
                ContentUnavailableView(
                    "No Favorites Yet", systemImage: "star",
                    description: Text("Click the star next to a channel to add it here.")
                )
            case .recents:
                ContentUnavailableView(
                    "Nothing Watched Yet", systemImage: "clock",
                    description: Text("Channels you play appear here.")
                )
            default:
                if liveTV.library.isLoadingCatalog {
                    ProgressView("Loading channels…")
                } else if liveTV.library.jobs.values.contains(where: \.isRunning) {
                    ProgressView("Importing playlist…")
                } else {
                    ContentUnavailableView(
                        "No Channels", systemImage: "tv",
                        description: Text("Enabled playlists have no channels. Check the Playlists screen.")
                    )
                }
            }
        }
    }
}

struct ChannelRow: View {
    let channel: ChannelSummary
    let isFavorite: Bool
    let isCurrent: Bool
    let showsGroup: Bool
    var onToggleFavorite: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ChannelLogoView(url: channel.logoURL, name: channel.name, size: 34)
            if let number = channel.number {
                Text(number, format: .number.grouping(.never))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 28, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(channel.name)
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .lineLimit(1)
                if showsGroup, !channel.groupName.isEmpty {
                    Text(channel.groupName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if isCurrent {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(.tint)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                    .help("Now playing")
                    .accessibilityLabel("Now playing")
            }
            Button(action: onToggleFavorite) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .foregroundStyle(isFavorite ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tertiary))
            }
            .buttonStyle(.plain)
            .help(isFavorite ? "Remove from Favorites" : "Add to Favorites")
            .accessibilityIdentifier("channel.favorite")
            .accessibilityLabel(isFavorite ? "Remove \(channel.name) from favorites" : "Add \(channel.name) to favorites")
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("channel.row")
    }
}

/// Channel logo with a lettered placeholder; loads lazily and is cancelled
/// when the row scrolls away.
struct ChannelLogoView: View {
    let url: URL?
    let name: String
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22)
                .fill(placeholderColor.gradient.opacity(image == nil ? 1 : 0.0))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(2)
            } else {
                Text(initials)
                    .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .background(.quaternary.opacity(image == nil ? 0 : 0.5), in: RoundedRectangle(cornerRadius: size * 0.22))
        .accessibilityHidden(true)
        .task(id: url) {
            guard let url else { image = nil; return }
            if let cached = ArtworkLoader.shared.cachedImage(for: url, maxPixelSize: 128) {
                image = cached
                return
            }
            image = nil
            let loaded = await ArtworkLoader.shared.image(for: url, maxPixelSize: 128)
            if !Task.isCancelled { image = loaded }
        }
    }

    private var initials: String {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first)
        return String(letters).uppercased()
    }

    private var placeholderColor: Color {
        let palette: [Color] = [.blue, .indigo, .purple, .pink, .orange, .teal, .green, .cyan]
        let hash = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
        return palette[hash % palette.count]
    }
}
