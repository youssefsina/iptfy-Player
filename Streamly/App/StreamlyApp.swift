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
    }

    var body: some Scene {
        WindowGroup("Streamly", id: "main") {
            RootView(model: model)
                .frame(minWidth: 980, minHeight: 600)
        }
        .modelContainer(model.environment.modelContainer)
        .defaultSize(width: 1280, height: 780)
        .commands { StreamlyCommands(model: model) }
    }
}

/// App-wide objects created once from the composition root.
@MainActor
@Observable
final class AppModel {
    let environment: AppEnvironment
    let library: PlaylistLibrary
    let player: PlayerViewModel
    let liveTV: LiveTVViewModel
    /// Requests from menus/onboarding for the views to act on.
    var editorRequest: EditorRequest?
    /// Shows the Xtream Codes login sheet (add, or edit credentials).
    var xtreamLoginRequest: XtreamLoginRequest?
    var focusSearchRequest = 0
    var fullscreenRequest = 0

    init() {
        environment = AppEnvironment.current()
        library = environment.makeLibrary()
        player = PlayerViewModel(engine: environment.makePlaybackEngine())
        liveTV = LiveTVViewModel(library: library, player: player)
    }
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
            Button("Find Channel") { model.focusSearchRequest += 1 }
                .keyboardShortcut("f")
        }
        CommandMenu("Playback") {
            Button(model.player.isPlaying ? "Pause" : "Play") { model.player.togglePlayPause() }
                .disabled(!model.player.canControl)
            Button("Stop") { model.player.stop() }
                .keyboardShortcut(".")
                .disabled(!model.player.canControl)
            Button("Retry") { model.player.retry() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!model.player.canControl)
            Divider()
            Button("Next Channel") { model.liveTV.playNext() }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .disabled(model.library.catalog.channels.isEmpty)
            Button("Previous Channel") { model.liveTV.playPrevious() }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(model.library.catalog.channels.isEmpty)
            Divider()
            Button(model.player.isMuted ? "Unmute" : "Mute") { model.player.toggleMute() }
                .keyboardShortcut("m", modifiers: [.command, .control])
            Button("Volume Up") { model.player.volume = min(100, model.player.volume + 10) }
                .keyboardShortcut("=", modifiers: [.command, .option])
            Button("Volume Down") { model.player.volume = max(0, model.player.volume - 10) }
                .keyboardShortcut("-", modifiers: [.command, .option])
            Divider()
            Button(model.liveTV.currentChannel.map { model.liveTV.isFavorite($0) } == true ? "Remove from Favorites" : "Add to Favorites") {
                model.liveTV.toggleFavoriteForCurrent()
            }
            .keyboardShortcut("d")
            .disabled(model.liveTV.currentChannel == nil)
            Button("Toggle Full Screen Player") { model.fullscreenRequest += 1 }
                .keyboardShortcut("f", modifiers: [.command, .shift])
        }
    }
}
