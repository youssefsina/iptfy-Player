#if DEBUG
import AppKit

/// Window snapshots during the VOD self-test (`--showcase-windowserver`):
/// shows what the real VLC video surface looks like inside the player overlay.
/// Printed as `STREAMLY_TOUR_PNG <name> <base64>` like the showcase tour.
@MainActor
enum SelfTestSnapshot {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("--showcase-windowserver") }

    private static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && !($0 is NSPanel) && $0.contentView != nil }
    }

    static func capture(_ name: String) {
        guard enabled, let window = mainWindow else { return }
        let size = window.frame.size
        let label = "\(name)-\(Int(size.width))x\(Int(size.height))"
        guard let image = WindowServerCapture.image(of: window),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            print("STREAMLY_TOUR MISSING \(label)")
            return
        }
        print("STREAMLY_TOUR_PNG \(label) \(png.base64EncodedString())")
        fflush(stdout)
    }

    /// Resizes the main window (top-left corner kept) and waits for layout.
    static func resize(to size: CGSize) async {
        guard enabled, let window = mainWindow else { return }
        var frame = window.frame
        frame.origin.y += frame.height - size.height
        frame.size = size
        window.setFrame(frame, display: true)
        try? await Task.sleep(for: .seconds(1.5))
    }
}
#endif
