// Remuxes the synthetic movie with libVLC's stream output (no re-encode):
// remux <in> <out> <mux: ts|mkv>. Exits when the output is written.
import AppKit
import VLCKit

let args = CommandLine.arguments
let media = VLCMedia(url: URL(fileURLWithPath: args[1]))
media.addOption(":sout=#std{access=file,mux=\(args[3]),dst=\(args[2])}")
media.addOption(":sout-all")
let player = VLCMediaPlayer(options: ["--vout=dummy", "--aout=dummy", "--quiet"])
player.media = media
player.play()
Task { @MainActor in
    try? await Task.sleep(for: .seconds(1))
    while player.isPlaying || player.state == .opening || player.state == .buffering { try? await Task.sleep(for: .milliseconds(200)) }
    let size = (try? FileManager.default.attributesOfItem(atPath: args[2])[.size] as? Int) ?? 0
    print("REMUX \(args[3]) bytes=\(size) state=\(player.state.rawValue)")
    exit(size > 100_000 ? 0 : 1)
}
NSApplication.shared.setActivationPolicy(.prohibited)
NSApplication.shared.run()
