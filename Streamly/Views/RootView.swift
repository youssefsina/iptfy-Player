import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Bindable var model: AppModel
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var isPlayerFullscreen = false
    @State private var selfTest: PlaybackSelfTest?
    @State private var playlistSelfTest: PlaylistSelfTest?
    @State private var xtreamSelfTest: XtreamSelfTest?

    private var library: PlaylistLibrary { model.library }
    private var liveTV: LiveTVViewModel { model.liveTV }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(liveTV: liveTV, onAddPlaylist: { model.editorRequest = EditorRequest(mode: .add) })
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } content: {
            content
                .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 520)
        } detail: {
            PlayerScreen(
                viewModel: model.player,
                liveTV: liveTV,
                isFullscreen: isPlayerFullscreen,
                onToggleFullscreen: toggleFullscreen
            )
            .navigationSplitViewColumnWidth(min: 420, ideal: 760)
        }
        .navigationTitle("Streamly")
        .navigationSubtitle(navigationSubtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.editorRequest = EditorRequest(mode: .add)
                } label: {
                    Label("Add Playlist", systemImage: "plus")
                }
                .help("Add an M3U playlist (⌘N)")
                .accessibilityIdentifier("toolbar.addPlaylist")

                Button {
                    library.refreshAll()
                } label: {
                    Label("Refresh All", systemImage: "arrow.clockwise")
                }
                .help("Refresh all enabled playlists (⌘R)")
                .disabled(library.playlists.isEmpty)
            }
        }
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
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            if isPlayerFullscreen {
                isPlayerFullscreen = false
                withAnimation { columnVisibility = .all }
            }
        }
        .onExitCommand {
            if isPlayerFullscreen { toggleFullscreen() }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { library.lastError != nil }, set: { if !$0 { library.lastError = nil } }),
            actions: { Button("OK") { library.lastError = nil } },
            message: { Text(library.lastError ?? "") }
        )
        .task { await startUp() }
    }

    @ViewBuilder
    private var content: some View {
        if liveTV.selection == .playlists {
            PlaylistsScreen(model: model)
        } else if library.hasBootstrapped && library.isEmpty {
            OnboardingView(model: model)
        } else {
            ChannelListView(liveTV: liveTV, onOpenFullscreen: {
                if !isPlayerFullscreen { toggleFullscreen() }
            }, focusRequest: model.focusSearchRequest)
        }
    }

    private var navigationSubtitle: String {
        if let nowPlaying = model.player.nowPlaying { return nowPlaying.title }
        let count = library.catalog.channels.count
        return count > 0 ? "\(count.formatted()) channels" : ""
    }

    private func toggleFullscreen() {
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        isPlayerFullscreen.toggle()
        withAnimation(.easeInOut(duration: 0.2)) {
            columnVisibility = isPlayerFullscreen ? .detailOnly : .all
        }
        guard let window else { return }
        let windowIsFullscreen = window.styleMask.contains(.fullScreen)
        if windowIsFullscreen != isPlayerFullscreen { window.toggleFullScreen(nil) }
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

        if let seed = LaunchOptions.seedPlaylistText, library.isEmpty {
            let id = try? library.addTextPlaylist(name: "UI Test Playlist", text: seed)
            if let id { await library.job(for: id)?.wait() }
        }

        if let port = LaunchOptions.xtreamSelfTestPort, xtreamSelfTest == nil {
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
