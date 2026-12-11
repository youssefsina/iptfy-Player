import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Bindable var model: AppModel
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var selfTest: PlaybackSelfTest?
    @State private var playlistSelfTest: PlaylistSelfTest?
    @State private var xtreamSelfTest: XtreamSelfTest?
    @State private var vodSelfTest: VODSelfTest?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var liveWidth: CGFloat = 1200
    /// In a compact Live TV (narrow window) the category column collapses by
    /// itself; the toolbar button can still show it for this session.
    @State private var compactCategoriesShown = false
    private var liveIsCompact: Bool { liveWidth < AppLayout.liveCompactWidth }
    private var liveCategoriesVisible: Bool {
        liveIsCompact ? compactCategoriesShown : !model.settings.liveCategoriesHidden
    }

    private var reduceMotion: Bool { systemReduceMotion || model.settings.reduceMotion }

    private var library: PlaylistLibrary { model.library }
    private var liveTV: LiveTVViewModel { model.liveTV }
    private var navigation: AppNavigation { model.navigation }

    var body: some View {
        ZStack {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                SidebarView(model: model, navigation: model.navigation)
                    .navigationSplitViewColumnWidth(min: AppLayout.sidebarWidth.min, ideal: AppLayout.sidebarWidth.ideal,
                                                    max: AppLayout.sidebarWidth.max)
            } detail: {
                detail
                    .frame(minWidth: 560)
                    .background(AppColors.background)
            }
            .navigationTitle(navigationTitle)
            .navigationSubtitle(navigationSubtitle)

            if model.vod.isActive {
                VODPlayerView(model: model, controller: model.vod, player: model.player)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .animation(AppMotion.animation(AppMotion.fade, reduceMotion: reduceMotion), value: model.vod.isActive)
        .environment(\.streamlyReduceMotion, reduceMotion)
        .tint(AppColors.accent)
        .toolbar(model.vod.isActive ? .hidden : .automatic, for: .windowToolbar)
        .preferredColorScheme(model.settings.appearance.colorScheme)
        .sheet(item: $model.editorRequest) { request in
            PlaylistEditorSheet(
                viewModel: PlaylistEditorViewModel(
                    library: library, mode: request.mode,
                    prefillURL: request.prefillURL, prefillFile: request.prefillFile,
                    connectionTester: model.environment.connectionTester
                )
            )
        }
        .sheet(item: $model.xtreamLoginRequest) { request in
            XtreamLoginSheet(viewModel: XtreamLoginViewModel(library: library, playlistID: request.playlistID))
        }
        .dropDestination(for: URL.self) { urls, _ in handleDrop(urls) }
        .onChange(of: model.fullscreenRequest) { _, _ in toggleFullscreen() }
        .onChange(of: navigation.section) { _, section in sectionChanged(section) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            if model.isLiveFullscreen {
                model.isLiveFullscreen = false
                withAnimation { columnVisibility = .all }
            }
        }
        .onExitCommand {
            if model.isLiveFullscreen { toggleFullscreen() }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { library.lastError != nil }, set: { if !$0 { library.lastError = nil } }),
            actions: { Button("OK") { library.lastError = nil } },
            message: { Text(library.lastError ?? "") }
        )
        .task { await startUp() }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        let section = navigation.section ?? .home
        if library.hasBootstrapped && library.isEmpty && [.home, .liveTV, .guide, .movies, .series].contains(section) {
            OnboardingView(model: model)
        } else {
            switch section {
            case .home:
                stack(.home) {
                    HomeView(model: model, home: model.home)
                        .toolbar { homeToolbar }
                }
            case .liveTV:
                liveTVScreen
            case .guide:
                TVGuideView(model: model, guide: model.guide)
            case .movies:
                stack(.movies) { CatalogBrowserView(model: model, browser: model.movies) }
            case .series:
                stack(.series) { CatalogBrowserView(model: model, browser: model.series) }
            case .search:
                stack(.search) { GlobalSearchView(model: model, search: model.search) }
            case .continueWatching:
                stack(.continueWatching) { ContinueWatchingView(model: model) }
            case .favorites:
                stack(.favorites) { FavoritesView(model: model) }
            case .recents:
                stack(.recents) { RecentlyWatchedView(model: model) }
            case .playlists:
                PlaylistsScreen(model: model)
                    .toolbar { playlistsToolbar }
            case .settings:
                SettingsView(model: model, isInline: true)
            case .sample:
                PlayerScreen(viewModel: model.player, liveTV: nil, showsDiagnosticsButton: model.settings.showsDiagnostics, isFullscreen: model.isLiveFullscreen,
                             showsSurface: !model.vod.isActive, onToggleFullscreen: { model.toggleFullscreen() })
            }
        }
    }

    private func stack<Content: View>(_ section: AppSection, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack(path: Binding(get: { navigation.path(section) }, set: { navigation.setPath($0, for: section) })) {
            content()
                .navigationDestination(for: ContentRoute.self) { route in
                    ContentDetailView(model: model, route: route)
                        .id(route.id)
                }
        }
    }

    @ViewBuilder
    private var liveTVScreen: some View {
        let settings = model.settings
        let narrow = liveWidth < 1000
            HStack(spacing: 0) {
                if !model.isLiveFullscreen {
                    if liveCategoriesVisible {
                        LiveCategoryColumn(liveTV: liveTV)
                            .frame(width: narrow ? AppLayout.categoryColumnWidth.min : AppLayout.categoryColumnWidth.ideal)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        Divider()
                    }
                    if !settings.liveChannelsHidden {
                        ChannelListView(liveTV: liveTV, guide: model.settings.showsProgramInfo ? model.guide : nil, onOpenFullscreen: {
                            if !model.isLiveFullscreen { model.toggleFullscreen() }
                        }, focusRequest: navigation.searchFocusRequest)
                        .frame(width: narrow ? AppLayout.channelColumnWidth.min + 20 : AppLayout.channelColumnWidth.ideal)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                        Divider()
                    }
                }
                PlayerScreen(viewModel: model.player, liveTV: liveTV, guide: model.settings.showsProgramInfo ? model.guide : nil, showsDiagnosticsButton: model.settings.showsDiagnostics, isFullscreen: model.isLiveFullscreen,
                             showsSurface: !model.vod.isActive, onToggleFullscreen: { model.toggleFullscreen() })
                    .frame(minWidth: 320)
            }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { liveWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in liveWidth = width }
            }
        }
        .animation(AppMotion.animation(AppMotion.standard, reduceMotion: reduceMotion), value: liveCategoriesVisible)
        .animation(AppMotion.animation(AppMotion.standard, reduceMotion: reduceMotion), value: settings.liveChannelsHidden)
        .toolbar { liveToolbar }
    }

    // MARK: Toolbars (contextual: each screen shows only what applies to it)

    @ToolbarContentBuilder
    private var homeToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                navigation.focusSearch()
            } label: {
                Label("Search", systemImage: "magnifyingglass")
            }
            .help("Search channels, movies and series (⌘F)")
            .accessibilityIdentifier("toolbar.search")
            addPlaylistMenu
        }
    }

    @ToolbarContentBuilder
    private var liveToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                if liveIsCompact { compactCategoriesShown.toggle() } else { model.settings.liveCategoriesHidden.toggle() }
            } label: {
                Label(liveCategoriesVisible ? "Hide Categories" : "Show Categories", systemImage: "sidebar.squares.left")
            }
            .help(liveCategoriesVisible ? "Hide categories" : "Show categories")
            .accessibilityIdentifier("toolbar.toggleCategories")
            Button {
                model.settings.liveChannelsHidden.toggle()
            } label: {
                Label(model.settings.liveChannelsHidden ? "Show Channels" : "Hide Channels", systemImage: "list.bullet.rectangle")
            }
            .help(model.settings.liveChannelsHidden ? "Show the channel list" : "Hide the channel list")
            .accessibilityIdentifier("toolbar.toggleChannels")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            refreshButton
        }
    }

    @ToolbarContentBuilder
    private var playlistsToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            refreshButton
            addPlaylistMenu
        }
    }

    private var addPlaylistMenu: some View {
        Menu {
            Button("Xtream Codes Account…") { model.xtreamLoginRequest = XtreamLoginRequest() }
            Button("M3U URL or File…") { model.editorRequest = EditorRequest(mode: .add) }
        } label: {
            Label("Add Playlist", systemImage: "plus")
        } primaryAction: {
            model.editorRequest = EditorRequest(mode: .add)
        }
        .help("Add a playlist (⌘N) or an Xtream Codes account (⇧⌘N)")
        .accessibilityIdentifier("toolbar.addPlaylist")
    }

    private var refreshButton: some View {
        Button {
            library.refreshAll()
        } label: {
            Label("Refresh All", systemImage: "arrow.clockwise")
        }
        .help("Refresh all enabled playlists (⌘R)")
        .disabled(library.playlists.isEmpty)
        .accessibilityIdentifier("toolbar.refresh")
    }

    private var navigationTitle: String {
        navigation.section?.title ?? "iptfy Player"
    }

    private var navigationSubtitle: String {
        switch navigation.section {
        case .liveTV?:
            if let nowPlaying = model.player.nowPlaying, !model.player.isOnDemand { return nowPlaying.title }
            let count = library.catalog.channels.count
            return count > 0 ? "\(count.formatted()) channels" : ""
        case .favorites?:
            return library.favoriteItems.isEmpty ? "" : "\(library.favoriteItems.count.formatted()) items"
        case .continueWatching?:
            return library.continueWatching.isEmpty ? "" : "\(library.continueWatching.count.formatted()) in progress"
        case .sample?:
            return model.player.nowPlaying?.title ?? ""
        default:
            return ""
        }
    }

    private var isLiveSection: Bool {
        switch navigation.section {
        case .liveTV?, .sample?: true
        default: false
        }
    }

    // MARK: Actions

    private func sectionChanged(_ section: AppSection?) {
        if case .sample(let id)? = section, let stream = TestStream.catalog.first(where: { $0.id == id }) {
            model.vod.close()
            liveTV.playSample(stream)
        }
        if model.isLiveFullscreen, !isLiveSection { toggleFullscreen() }
    }

    private func toggleFullscreen() {
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        if model.vod.isActive || (!isLiveSection && !model.isLiveFullscreen) {
            window?.toggleFullScreen(nil)
            return
        }
        model.isLiveFullscreen.toggle()
        withAnimation(.easeInOut(duration: 0.2)) {
            columnVisibility = model.isLiveFullscreen ? .detailOnly : .all
        }
        guard let window else { return }
        let windowIsFullscreen = window.styleMask.contains(.fullScreen)
        if windowIsFullscreen != model.isLiveFullscreen { window.toggleFullScreen(nil) }
    }

    /// `--window-size` / `--appearance` (isolated environments only: UI tests,
    /// screenshots).
    private func applyLaunchOverrides() {
        if let raw = LaunchOptions.appearance, let appearance = AppearancePreference(rawValue: raw) {
            model.settings.appearance = appearance
        }
        guard let size = LaunchOptions.windowSize,
              let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) ?? NSApp.mainWindow else { return }
        var frame = window.frame
        frame.origin.y += frame.height - size.height
        frame.size = size
        window.setFrame(frame, display: true)
    }

    private func handleDrop(_ urls: [URL]) -> Bool {
        guard let url = urls.first else { return false }
        if url.isFileURL {
            guard PlaylistImportService.playlistExtensions.contains(url.pathExtension.lowercased()) else { return false }
            model.editorRequest = EditorRequest(mode: .add, prefillFile: url)
            return true
        }
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            model.editorRequest = EditorRequest(mode: .add, prefillURL: url)
            return true
        }
        return false
    }

    private func startUp() async {
        await library.bootstrap()
        applyLaunchOverrides()

        #if DEBUG
        if LaunchOptions.showcaseTour != nil {
            await ShowcaseTour(model: model).run()
            return
        }
        if LaunchOptions.showcase, !LaunchOptions.showcaseEmpty, library.isEmpty {
            await ShowcaseSeeder.seed(model)
        }
        #endif

        if let seed = LaunchOptions.seedPlaylistText, library.isEmpty {
            let id = try? library.addTextPlaylist(name: "UI Test Playlist", text: seed)
            if let id { await library.job(for: id)?.wait() }
        }

        if let port = LaunchOptions.vodSelfTestPort, vodSelfTest == nil {
            let test = VODSelfTest(model: model, port: port)
            vodSelfTest = test
            await test.run()
        } else if let port = LaunchOptions.xtreamSelfTestPort, xtreamSelfTest == nil {
            let test = XtreamSelfTest(liveTV: liveTV, port: port)
            xtreamSelfTest = test
            await test.run()
        } else if LaunchOptions.playlistSelfTest, playlistSelfTest == nil {
            let test = PlaylistSelfTest(liveTV: liveTV)
            playlistSelfTest = test
            await test.run()
        } else if LaunchOptions.playbackSelfTest, selfTest == nil, let first = TestStream.catalog.first {
            let test = PlaybackSelfTest(viewModel: model.player)
            selfTest = test
            test.run(stream: first)
        }
    }
}
