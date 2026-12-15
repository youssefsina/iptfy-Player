import AppKit
import SwiftData
import SwiftUI

@main
struct StreamlyApp: App {
    @State private var model = AppModel()

    init() {
        // One main window: the playback engine owns a single video view.
        // "New Window" is replaced by "Add Playlist…" (see StreamlyCommands)
        // and tabbing is off, so no second window can be created. A
        // WindowGroup (not `Window`) is used because a `Window` scene restored
        // as closed would not reopen at launch.
        NSWindow.allowsAutomaticWindowTabbing = false
        if LaunchOptions.launchProbe {
            print("STREAMLY_LAUNCH_OK libvlc=\(VLCPlaybackEngine.libraryVersion)")
            exit(0)
        }
        if LaunchOptions.providerCheck {
            NSApplication.shared.setActivationPolicy(.prohibited)
            Task { @MainActor in await ProviderCheck.run() }
        }
        if LaunchOptions.runsHidden {
            // Unit-test host: no Dock icon, no activation, no visible window.
            NSApplication.shared.setActivationPolicy(.prohibited)
            NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    for window in NSApplication.shared.windows where window.isVisible { window.orderOut(nil) }
                }
            }
        }
    }

    var body: some Scene {
        WindowGroup("iptfy Player", id: "main") {
            RootView(model: model)
                .frame(minWidth: AppLayout.minimumWindow.width, minHeight: AppLayout.minimumWindow.height)
        }
        .modelContainer(model.environment.modelContainer)
        .defaultSize(width: 1360, height: 840)
        .commands { StreamlyCommands(model: model) }

        Settings {
            SettingsView(model: model)
                .frame(width: 560, height: 470)
                .preferredColorScheme(model.settings.appearance.colorScheme)
        }
    }
}

/// App-wide objects created once from the composition root.
@MainActor
@Observable
final class AppModel {
    let environment: AppEnvironment
    let settings: AppSettings
    let library: PlaylistLibrary
    let player: PlayerViewModel
    let liveTV: LiveTVViewModel
    let vod: VODPlaybackController
    let navigation: AppNavigation
    let movies: CatalogBrowserViewModel
    let series: CatalogBrowserViewModel
    let home: HomeViewModel
    let search: GlobalSearchViewModel
    let keyboard: PlayerKeyboardController
    let guide: GuideViewModel
    /// Requests from menus/onboarding for the views to act on.
    var editorRequest: EditorRequest?
    /// Shows the Xtream Codes login sheet (add, or edit credentials).
    var xtreamLoginRequest: XtreamLoginRequest?
    var focusSearchRequest = 0
    var fullscreenRequest = 0
    /// Live TV player is full screen (inner columns hidden).
    var isLiveFullscreen = false

    init() {
        environment = AppEnvironment.current()
        settings = AppSettings(defaults: environment.defaults)
        library = environment.makeLibrary()
        player = PlayerViewModel(engine: environment.makePlaybackEngine())
        player.volume = settings.defaultVolume
        player.accountNotice = { [library] id in library.accountNotice(for: id) }
        player.preferences = { [settings] in
            PlaybackPreferences(networkCachingMilliseconds: settings.buffering.milliseconds,
                                autoReconnect: settings.autoReconnect,
                                audioLanguage: settings.preferredAudioLanguage,
                                subtitleLanguage: settings.preferredSubtitleLanguage)
        }
        player.onTrackPreferenceChange = { [settings] isAudio, token in
            if isAudio { settings.preferredAudioLanguage = token } else { settings.preferredSubtitleLanguage = token }
        }
        liveTV = LiveTVViewModel(library: library, player: player)
        vod = VODPlaybackController(library: library, player: player, settings: settings)
        navigation = AppNavigation()
        navigation.settings = settings
        navigation.section = AppSection.startup(settings.startupScreen, last: settings.lastSection)
        movies = CatalogBrowserViewModel(kind: .movie, library: library)
        series = CatalogBrowserViewModel(kind: .series, library: library)
        home = HomeViewModel(library: library)
        search = GlobalSearchViewModel(library: library)
        keyboard = PlayerKeyboardController()
        guide = GuideViewModel(library: library, loader: EPGLoader(transport: environment.downloader),
                               cache: LaunchOptions.isolatedEnvironment ? nil : .standard)
        guide.refreshIntervalHours = { [settings] in settings.guideRefresh.rawValue }
        // Chain the catalog callbacks: Live TV first, then the guide.
        let liveCatalogChange = library.onCatalogChange
        library.onCatalogChange = { [guide] in liveCatalogChange?(); guide.catalogChanged() }
        let livePlaylistRemoved = library.onPlaylistRemoved
        library.onPlaylistRemoved = { [guide] id in livePlaylistRemoved?(id); guide.remove(id) }
        if !LaunchOptions.runsHidden { guide.start() }
        // System sleep/wake: free the provider connection, reopen live TV after.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [player] _ in
            MainActor.assumeIsolated { player.systemWillSleep() }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [player, guide] _ in
            MainActor.assumeIsolated {
                player.systemDidWake()
                guide.refreshStale()
            }
        }
        // Close the stream connection cleanly when the app quits.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [player] _ in
            MainActor.assumeIsolated { player.stop() }
        }
        vod.onStart = { [weak self] in self?.liveTV.releasePlayer() }
        keyboard.model = self
        keyboard.install()
        Task { [settings] in
            await ArtworkLoader.shared.setDiskLimit(Int64(settings.artworkCacheLimitMB) * 1024 * 1024)
        }
    }

    /// Plays a movie/episode honoring the resume preference.
    func play(_ item: VODItem, resume: Bool?, seasons: [SeasonItem] = [], series: CatalogItem? = nil) {
        let saved = library.resumePosition(playlistID: item.playlistID, contentKey: item.key)
        let position: Double?
        switch resume {
        case true?: position = saved
        case false?: position = nil
        case nil: position = settings.resumePreference == .alwaysStartOver ? nil : saved
        }
        vod.play(item, from: position, seasons: seasons, series: series)
    }

    /// Resumes a Continue Watching entry.
    func resume(_ entry: ProgressEntry, fromBeginning: Bool = false) {
        let item = VODItem(playlistID: entry.playlistID, key: entry.key, kind: entry.kind, title: entry.title,
                           subtitle: entry.subtitle, artworkURL: entry.artworkURL, containerExtension: entry.containerExtension,
                           streamID: entry.kind == .movie ? Int(entry.key.dropFirst(2)) : nil,
                           durationHint: entry.duration, seriesKey: entry.seriesKey, seasonNumber: entry.seasonNumber,
                           episodeNumber: entry.episodeNumber)
        Task {
            var playable = item
            var series: CatalogItem?
            var seasons: [SeasonItem] = []
            if entry.kind == .movie, let row = await library.catalogItem(playlistID: entry.playlistID, key: entry.key) {
                playable.containerExtension = row.containerExtension ?? playable.containerExtension
                playable.sealedURL = row.sealedURL
            }
            if entry.kind == .episode, let seriesKey = entry.seriesKey,
               let row = await library.catalogItem(playlistID: entry.playlistID, key: seriesKey) {
                series = row
                if let info = try? await library.seriesInfo(playlistID: row.playlistID, seriesID: row.providerID) {
                    seasons = EpisodeNavigator.seasons(from: info)
                }
            }
            let start = !fromBeginning && entry.position >= library.progressPolicy.minimumSeconds ? entry.position : nil
            vod.play(playable, from: start,
                     seasons: seasons, series: series)
        }
    }

    func toggleFullscreen() { fullscreenRequest += 1 }
}

struct EditorRequest: Identifiable, Equatable {
    let id = UUID()
    var mode: PlaylistEditorViewModel.Mode
    var prefillURL: URL?
    var prefillFile: URL?
}

struct XtreamLoginRequest: Identifiable, Equatable {
    let id = UUID()
    /// nil = add a new account.
    var playlistID: UUID?
}

struct StreamlyCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Playlist…") { model.editorRequest = EditorRequest(mode: .add) }
                .keyboardShortcut("n")
            Button("Add Xtream Codes Account…") { model.xtreamLoginRequest = XtreamLoginRequest() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Refresh All Playlists") { model.library.refreshAll() }
                .keyboardShortcut("r")
                .disabled(model.library.playlists.isEmpty)
        }
        CommandGroup(after: .textEditing) {
            Button("Search") { model.navigation.focusSearch(); model.focusSearchRequest += 1 }
                .keyboardShortcut("f")
        }
        CommandGroup(after: .sidebar) {
            Divider()
            Button("Home") { model.navigation.go(.home) }.keyboardShortcut("1")
            Button("Live TV") { model.navigation.go(.liveTV) }.keyboardShortcut("2")
            Button("Movies") { model.navigation.go(.movies) }.keyboardShortcut("3")
            Button("Series") { model.navigation.go(.series) }.keyboardShortcut("4")
            Divider()
            Button("Continue Watching") { model.navigation.go(.continueWatching) }
            Button("Favorites") { model.navigation.go(.favorites) }
            Button("Recently Watched") { model.navigation.go(.recents) }
            Button("Playlists") { model.navigation.go(.playlists) }
        }
        CommandMenu("Playback") {
            Button(model.player.isPlaying ? "Pause" : "Play") { model.player.togglePlayPause() }
                .disabled(!model.player.canControl)
            Button("Stop") {
                if model.vod.isActive { model.vod.close() } else { model.player.stop() }
            }
            .keyboardShortcut(".")
            .disabled(!model.player.canControl)
            Button("Retry") { model.player.retry() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!model.player.canControl)
            Divider()
            Button("Skip Forward \(model.settings.skipInterval) Seconds") { model.player.skip(by: Double(model.settings.skipInterval)) }
                .disabled(!model.player.canSeek)
            Button("Skip Back \(model.settings.skipInterval) Seconds") { model.player.skip(by: -Double(model.settings.skipInterval)) }
                .disabled(!model.player.canSeek)
            Button("Next Episode") { model.vod.playNextEpisode() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
                .disabled(model.vod.nextEpisode == nil)
            Button("Previous Episode") { model.vod.playPreviousEpisode() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
                .disabled(model.vod.previousEpisode == nil)
            Divider()
            Button("Next Channel") { model.liveTV.playNext() }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .disabled(model.library.catalog.channels.isEmpty || model.vod.isActive)
            Button("Previous Channel") { model.liveTV.playPrevious() }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(model.library.catalog.channels.isEmpty || model.vod.isActive)
            Divider()
            Button(model.player.isMuted ? "Unmute" : "Mute") { model.player.toggleMute() }
                .keyboardShortcut("m", modifiers: [.command, .control])
            Button("Volume Up") { model.player.changeVolume(by: 10) }
                .keyboardShortcut("=", modifiers: [.command, .option])
            Button("Volume Down") { model.player.changeVolume(by: -10) }
                .keyboardShortcut("-", modifiers: [.command, .option])
            Divider()
            Button(model.liveTV.currentChannel.map { model.liveTV.isFavorite($0) } == true ? "Remove from Favorites" : "Add to Favorites") {
                model.liveTV.toggleFavoriteForCurrent()
            }
            .keyboardShortcut("d")
            .disabled(model.liveTV.currentChannel == nil || model.vod.isActive)
            Button("Toggle Full Screen Player") { model.toggleFullscreen() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
        }
    }
}
