#if DEBUG
import AppKit
import SwiftUI

/// Fills the isolated library with the synthetic showcase account and some
/// personal state (favorites, history, progress) so every screen has
/// content. Used by `--showcase`, the screenshot tour and UI tests.
@MainActor
enum ShowcaseSeeder {
    static func seed(_ model: AppModel) async {
        let library = model.library
        guard case .success(let parsed) = XtreamServer.parse(ShowcaseCatalog.serverURL) else { return }
        let login = XtreamLogin(server: parsed.server,
                                credentials: XtreamCredentials(username: ShowcaseCatalog.username, password: ShowcaseCatalog.password))
        guard let id = try? library.addXtreamPlaylist(name: "Showcase TV", login: login) else { return }
        await library.job(for: id)?.wait()

        let channels = library.catalog.channels.filter { $0.playlistID == id }
        for index in [0, 6, 12, 19, 29] where index < channels.count { library.toggleFavorite(channels[index]) }
        for index in [7, 1, 23] where index < channels.count { library.recordPlayback(channels[index]) }

        await model.movies.reloadNow()
        await model.series.reloadNow()
        let movies = model.movies.items
        let series = model.series.items
        func movie(_ title: String) -> CatalogItem? { movies.first { $0.title == title } }
        func show(_ title: String) -> CatalogItem? { series.first { $0.title == title } }

        for title in ["Salt & Cedar", "Orbit of Ash", "Deep Blue Silence", "Le Jardin d'Hiver"] {
            if let item = movie(title) { library.toggleFavorite(LibraryEntry(item)) }
        }
        for title in ["Harbor Lights", "Atlas of Birds", "Orbital"] {
            if let item = show(title) { library.toggleFavorite(LibraryEntry(item)) }
        }
        let progress: [(String, Double, Double)] = [("Midnight Cartography", 2_950, 7_320), ("Helios Drift", 5_100, 7_140),
                                                    ("The Lantern Keeper", 940, 7_080)]
        for (title, position, duration) in progress {
            guard let item = movie(title) else { continue }
            library.recordPlayback(LibraryEntry(playlistID: item.playlistID, key: item.key, kind: .movie, title: item.title,
                                                subtitle: item.year.map(String.init), artworkURL: item.artworkURL))
            library.recordProgress(ProgressUpdate(playlistID: item.playlistID, key: item.key, kind: .movie, title: item.title,
                                                  subtitle: item.year.map(String.init), artworkURL: item.artworkURL,
                                                  position: position, duration: duration, containerExtension: "mp4"))
        }
        if let harbor = show("Harbor Lights"),
           let info = try? await library.seriesInfo(playlistID: harbor.playlistID, seriesID: harbor.providerID) {
            let seasons = EpisodeNavigator.seasons(from: info)
            let first = seasons.first { $0.number == 1 }?.episodes ?? []
            // Season 1: two watched, the third in progress.
            for (offset, episode) in first.prefix(3).enumerated() {
                let item = VODItem.episode(episode, series: harbor)
                let duration = item.durationHint ?? 2_700
                library.recordPlayback(LibraryEntry(playlistID: item.playlistID, key: item.key, kind: .episode, title: item.title,
                                                    subtitle: item.subtitle, artworkURL: item.artworkURL, seriesKey: item.seriesKey))
                library.recordProgress(ProgressUpdate(playlistID: item.playlistID, key: item.key, kind: .episode, title: item.title,
                                                      subtitle: item.subtitle, artworkURL: item.artworkURL,
                                                      position: offset < 2 ? duration : duration * 0.42, duration: duration,
                                                      reachedEnd: offset < 2, seriesKey: item.seriesKey,
                                                      seasonNumber: item.seasonNumber, episodeNumber: item.episodeNumber,
                                                      containerExtension: "mp4"))
            }
        }
        await model.movies.reloadNow()
        await model.series.reloadNow()
    }
}

/// `--showcase-tour=<quick|full|WxH>`: visits every screen at each window
/// size in dark and light appearance and prints each capture as
/// `STREAMLY_TOUR_PNG <name> <base64>` (the app is sandboxed; stdout is the
/// simplest way out). Captures use `cacheDisplay`, so video layers and
/// window shadows aren't included; the still-frame engine is a regular view.
@MainActor
final class ShowcaseTour {
    private let model: AppModel

    init(model: AppModel) { self.model = model }

    static let allSizes: [CGSize] = [CGSize(width: 960, height: 600), CGSize(width: 1100, height: 700), CGSize(width: 1280, height: 780),
                                     CGSize(width: 1440, height: 900), CGSize(width: 1728, height: 1117), CGSize(width: 1920, height: 1080),
                                     CGSize(width: 2560, height: 1440)]

    private var sizes: [CGSize] {
        switch LaunchOptions.showcaseTour {
        case "full": Self.allSizes
        case "quick", nil: [CGSize(width: 1280, height: 780)]
        case let text?:
            text.split(separator: "-").compactMap { part -> CGSize? in
                let numbers = part.split(separator: "x").compactMap { Double($0) }
                return numbers.count == 2 ? CGSize(width: numbers[0], height: numbers[1]) : nil
            }
        }
    }

    private var appearances: [AppearancePreference] {
        switch LaunchOptions.appearance {
        case "dark": [.dark]
        case "light": [.light]
        default: [.dark, .light]
        }
    }

    /// Screens selected with `--showcase-screens=home-movies` (all by default).
    private var screens: Set<String>? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--showcase-screens=") }
            .map { Set($0.dropFirst("--showcase-screens=".count).split(separator: "-").map(String.init)) }
    }

    private func wanted(_ name: String) -> Bool { screens?.contains(name) ?? true }

    func run() async {
        print("STREAMLY_TOUR START")
        await settle(1.0)
        if wanted("onboarding") {
            for appearance in appearances {
                for size in sizes {
                    apply(appearance, size)
                    await settle(0.6)
                    capture("onboarding", appearance, size)
                }
            }
        }
        await ShowcaseSeeder.seed(model)
        if screens?.contains("fullscreen") == true {
            apply(.dark, sizes.first ?? CGSize(width: 1280, height: 780))
            await liveFullscreenCheck()
            print("STREAMLY_TOUR DONE")
            NSApp.terminate(nil)
            return
        }
        for appearance in appearances {
            for size in sizes {
                apply(appearance, size)
                await visitAll(appearance, size)
            }
        }
        print("STREAMLY_TOUR DONE")
        NSApp.terminate(nil)
    }

    private func visitAll(_ appearance: AppearancePreference, _ size: CGSize) async {
        let navigation = model.navigation
        func show(_ name: String, delay: Double = 0.8, _ action: () async -> Void) async {
            guard wanted(name) else { return }
            await action()
            await settle(delay)
            capture(name, appearance, size)
        }
        await show("home", delay: 1.2) { navigation.go(.home) }
        await show("liveidle") { navigation.go(.liveTV); model.liveTV.selection = .all }
        await show("live") {
            navigation.go(.liveTV)
            model.liveTV.selection = .all
            if let channel = model.library.catalog.channels.dropFirst(6).first { model.liveTV.play(channel) }
        }
        await show("guide", delay: 1.5) { navigation.go(.guide) }
        await show("movies", delay: 1.2) { navigation.paths[.movies] = []; navigation.go(.movies) }
        await show("movie") {
            if let item = model.movies.items.first(where: { $0.title == "Midnight Cartography" }) { navigation.open(ContentRoute(item), in: .movies) }
        }
        await show("series", delay: 1.2) { navigation.paths[.series] = []; navigation.go(.series) }
        await show("show", delay: 1.2) {
            if let item = model.series.items.first(where: { $0.title == "Harbor Lights" }) { navigation.open(ContentRoute(item), in: .series) }
        }
        await show("player", delay: 1.0) {
            if let item = model.movies.items.first(where: { $0.title == "Midnight Cartography" }) { model.play(.movie(item), resume: true) }
        }
        model.vod.close()
        await show("continue") { navigation.go(.continueWatching) }
        await show("favorites") { navigation.go(.favorites) }
        await show("recents") { navigation.go(.recents) }
        await show("search", delay: 1.0) {
            navigation.go(.search)
            model.search.query = "or"
            await model.search.runNow()
        }
        await show("playlists") { navigation.go(.playlists) }
        await show("settings") { navigation.go(.settings) }
        if wanted("addPlaylist") {
            model.editorRequest = EditorRequest(mode: .add)
            await settle(0.8)
            captureSheet("addPlaylist", appearance, size)
            model.editorRequest = nil
            await settle(0.5)
        }
        if wanted("xtreamLogin") {
            model.xtreamLoginRequest = XtreamLoginRequest()
            await settle(0.8)
            captureSheet("xtreamLogin", appearance, size)
            model.xtreamLoginRequest = nil
            await settle(0.5)
        }
        navigation.go(.home)
    }

    /// `--showcase-screens=fullscreen` (only when asked: it changes Spaces):
    /// enters and leaves Live TV full screen by every route and prints the
    /// window and split-view state after each step (`STREAMLY_FS …`).
    private func liveFullscreenCheck() async {
        let size = sizes.first ?? CGSize(width: 1280, height: 780)
        model.navigation.go(.liveTV)
        model.liveTV.selection = .all
        if let channel = model.library.catalog.channels.dropFirst(6).first { model.liveTV.play(channel) }
        await settle(1.5)
        func step(_ label: String, wait: Double = 2.0, _ action: () -> Void) async {
            action()
            await settle(wait)
            describe(label)
            capture("fs-\(label)", .dark, size)
        }
        describe("start")
        capture("fs-start", .dark, size)
        // A: player button / F / Esc / double-click (all go through toggleFullscreen).
        await step("A-in") { model.toggleFullscreen() }
        await step("A-out") { model.toggleFullscreen() }
        // B: green button, ⌃⌘F or View ▸ Exit Full Screen.
        await step("B-in") { model.toggleFullscreen() }
        await step("B-out") { mainWindow?.toggleFullScreen(nil) }
        // C: leaving Live TV while full screen, then coming back.
        await step("C-in") { model.toggleFullscreen() }
        await step("C-home") { model.navigation.go(.home) }
        await step("C-back") { model.navigation.go(.liveTV) }
        // D: a second toggle while the window is still animating.
        await step("D-fast") {
            model.toggleFullscreen()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [model] in model.toggleFullscreen() }
        }
        await step("D-settled", wait: 1.0) {}
        if mainWindow?.styleMask.contains(.fullScreen) == true || model.isLiveFullscreen {
            await step("D-recover") { model.toggleFullscreen() }
        }
        // E: the whole app already full screen.
        await step("E-app") { mainWindow?.toggleFullScreen(nil) }
        await step("E-in") { model.toggleFullscreen() }
        await step("E-out") { model.toggleFullscreen() }
        // F: app full screen, Live TV full screen, then the green button.
        await step("F-in") { model.toggleFullscreen() }
        await step("F-out") { mainWindow?.toggleFullScreen(nil) }
        if mainWindow?.styleMask.contains(.fullScreen) == true {
            await step("F-app-out") { mainWindow?.toggleFullScreen(nil) }
        }
    }

    private func describe(_ label: String) {
        guard let window = mainWindow else { return print("STREAMLY_FS \(label) no-window") }
        func splits(_ view: NSView) -> [NSSplitView] {
            (view as? NSSplitView).map { [$0] } ?? [] + view.subviews.flatMap(splits)
        }
        let root = window.contentView?.superview ?? window.contentView
        let columns = root.map(splits)?.map { split in
            split.arrangedSubviews.map { split.isSubviewCollapsed($0) || $0.isHidden ? "x" : "\(Int($0.frame.width))" }
                .joined(separator: "|")
        } ?? []
        let frame = window.frame, layout = window.contentLayoutRect
        print("STREAMLY_FS \(label) live=\(model.isLiveFullscreen) window=\(window.styleMask.contains(.fullScreen)) "
            + "frame=\(Int(frame.width))x\(Int(frame.height)) layout=\(Int(layout.width))x\(Int(layout.height)) "
            + "toolbar=\(window.toolbar?.isVisible ?? false) section=\(String(describing: model.navigation.section)) "
            + "columns=\(columns)")
        fflush(stdout)
    }

    private var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible }
            ?? NSApp.windows.first { $0.isVisible && !($0 is NSPanel) && $0.contentView != nil }
    }

    private func apply(_ appearance: AppearancePreference, _ size: CGSize) {
        model.settings.appearance = appearance
        guard let window = mainWindow else { return }
        if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        var frame = window.frame
        frame.origin.y += frame.height - size.height
        frame.size = size
        window.setFrame(frame, display: true)
    }

    private func settle(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    private func capture(_ name: String, _ appearance: AppearancePreference, _ size: CGSize) {
        guard let window = mainWindow, let view = window.contentView?.superview ?? window.contentView else {
            print("STREAMLY_TOUR MISSING-WINDOW \(name)")
            return
        }
        let label = "\(name)-\(appearance.rawValue)-\(Int(size.width))x\(Int(size.height))"
        if let image = WindowServerCapture.image(of: window) { return emit(image: image, name: label) }
        emit(view: view, name: label)
    }

    private func captureSheet(_ name: String, _ appearance: AppearancePreference, _ size: CGSize) {
        guard let sheet = mainWindow?.attachedSheet, let view = sheet.contentView?.superview ?? sheet.contentView else {
            print("STREAMLY_TOUR MISSING-SHEET \(name)")
            return
        }
        let label = "\(name)-\(appearance.rawValue)-\(Int(size.width))x\(Int(size.height))"
        if let image = WindowServerCapture.image(of: sheet) { return emit(image: image, name: label) }
        emit(view: view, name: label)
    }

    private func emit(image: CGImage, name: String) {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        print("STREAMLY_TOUR_PNG \(name) \(png.base64EncodedString())")
        fflush(stdout)
    }

    private func emit(view: NSView, name: String) {
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        print("STREAMLY_TOUR_PNG \(name) \(png.base64EncodedString())")
        fflush(stdout)
    }
}
#endif

#if DEBUG
/// Captures one of the app's own windows as the window server composites it
/// (vibrancy, video layers). Looked up at run time because the symbol is
/// hidden from the current SDK; returns nil when unavailable, when the
/// window doesn't fit on screen, or when the system refuses.
@MainActor
enum WindowServerCapture {
    private typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    static func image(of window: NSWindow) -> CGImage? {
        guard ProcessInfo.processInfo.arguments.contains("--showcase-windowserver"),
              let screen = window.screen, screen.visibleFrame.contains(window.frame) else { return nil }
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: Create.self)
        // .null rect = the window's bounds; option 1<<3 = including window;
        // image options: boundsIgnoreFraming (1) | bestResolution (8).
        let image = create(.null, 1 << 3, UInt32(window.windowNumber), (1 << 0) | (1 << 3))?.takeRetainedValue()
        guard let image, image.width > 10 else { return nil }
        return image
    }
}
#endif
