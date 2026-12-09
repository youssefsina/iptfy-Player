import AppKit

/// Single-key player shortcuts (Space, ←/→, ↑/↓, M, F, Esc) for the main
/// window. They're handled here rather than as menu key equivalents so they
/// never fire while the user types in a text field (search, login form) or
/// while a sheet is open, and so arrows keep navigating lists in Live TV.
@MainActor
final class PlayerKeyboardController {
    weak var model: AppModel?
    private var monitor: Any?

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return handled ? nil : event
        }
    }

    enum Key {
        case space, left, right, up, down, mute, fullscreen, escape
    }

    static func key(for event: NSEvent) -> Key? {
        switch event.keyCode {
        case 49: return .space
        case 123: return .left
        case 124: return .right
        case 125: return .down
        case 126: return .up
        case 53: return .escape
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "m": return .mute
            case "f": return .fullscreen
            default: return nil
            }
        }
    }

    /// Whether keyboard focus is in an editable text control.
    static func isEditingText(in window: NSWindow) -> Bool {
        guard let responder = window.firstResponder else { return false }
        if let textView = responder as? NSTextView { return textView.isEditable || textView.isFieldEditor }
        return responder is NSTextField
    }

    func handle(_ event: NSEvent) -> Bool {
        guard let model, let window = event.window, window.isKeyWindow, window.attachedSheet == nil,
              window.identifier?.rawValue.hasPrefix("main") ?? true, !(window is NSPanel),
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let key = Self.key(for: event), !Self.isEditingText(in: window) else { return false }
        let player = model.player
        let vodActive = model.vod.isActive
        let liveVisible = (model.navigation.section == .liveTV || { if case .sample = model.navigation.section { true } else { false } }())
        let playerActive = vodActive || (liveVisible && player.canControl)
        guard playerActive else { return false }
        let fullscreen = window.styleMask.contains(.fullScreen)

        switch key {
        case .space:
            if vodActive { model.vod.togglePlayPause() } else { player.togglePlayPause() }
        case .left, .right:
            guard vodActive, player.canSeek else { return false }
            let step = Double(model.settings.skipInterval)
            player.skip(by: key == .right ? step : -step)
        case .up, .down:
            // Live TV in a window: arrows move through the channel list.
            guard vodActive || model.isLiveFullscreen else { return false }
            player.changeVolume(by: key == .up ? 5 : -5)
        case .mute:
            player.toggleMute()
        case .fullscreen:
            model.toggleFullscreen()
        case .escape:
            // Leave fullscreen first; otherwise Esc closes the movie/episode player.
            if fullscreen || model.isLiveFullscreen {
                model.toggleFullscreen()
            } else if vodActive {
                model.vod.close()
            } else {
                return false
            }
        }
        return true
    }
}
