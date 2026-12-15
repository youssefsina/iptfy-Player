// Headless playback check: drives the real VLCPlaybackEngine with dummy audio
// and video outputs (no window, no sound) against the public VOD test stream.
// Reproduces the VOD self-test's seek → pause → resume sequence and logs every
// engine state change. Prints PLAYBACK_CHECK PASS/FAIL. No credentials, no
// private URLs.
import AppKit

let vodURL = URL(string: CommandLine.arguments.dropFirst().first ?? "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8")!
let rounds = Int(CommandLine.arguments.dropFirst(2).first ?? "3") ?? 3

@MainActor
final class Check {
    let engine = VLCPlaybackEngine(headless: true)
    var log: [String] = []
    var started = Date()
    var lastState: PlaybackState = .idle
    var reportedInfo = false

    init() {
        engine.onChange = { [weak self] in
            guard let self else { return }
            if self.engine.state != self.lastState {
                self.lastState = self.engine.state
                self.log.append(String(format: "%6.2fs %@", Date().timeIntervalSince(self.started), "\(self.engine.state)"))
            }
        }
    }

    func wait(_ timeout: Double, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    /// One round; returns nil on success or the failed step.
    func round() async -> String? {
        log = []; started = Date()
        engine.play(url: vodURL, startAt: nil)
        guard await wait(30, { engine.state == .playing }) else { return "play" }
        if !reportedInfo {
            _ = await wait(6, { engine.diagnostics.videoCodec != nil && engine.diagnostics.inputBitrateKbps > 0 })
            let d = engine.diagnostics
            print(String(format: "info: %@ %dx%d %.2f fps, %@ %d ch %d Hz, %.0f kbit/s",
                         d.videoCodec ?? "?", Int(d.videoSize.width), Int(d.videoSize.height), d.frameRate,
                         d.audioCodec ?? "?", d.audioChannels, d.audioSampleRate, d.inputBitrateKbps))
            reportedInfo = true
        }
        guard await wait(20, { engine.diagnostics.isSeekable && engine.diagnostics.durationSeconds > 500 }) else { return "seekable" }
        engine.seek(to: 120)
        guard await wait(20, { engine.diagnostics.positionSeconds >= 118 && engine.diagnostics.positionSeconds < 150 && engine.state == .playing }) else { return "seek" }
        log.append(String(format: "%6.2fs -- pause()", Date().timeIntervalSince(started)))
        engine.pause()
        guard await wait(10, { engine.state == .paused }) else { return "pause" }
        // Paused must stay paused (no spontaneous flip back to playing).
        let pausedAt = engine.diagnostics.positionSeconds
        guard !(await wait(4, { engine.state != .paused })) else { return "pause-held (became \(engine.state))" }
        guard abs(engine.diagnostics.positionSeconds - pausedAt) < 1 else { return "position moved while paused" }
        log.append(String(format: "%6.2fs -- resume()", Date().timeIntervalSince(started)))
        engine.resume()
        guard await wait(10, { engine.state == .playing }) else { return "resume" }
        engine.stop()
        return nil
    }
}

NSApplication.shared.setActivationPolicy(.prohibited)
Task { @MainActor in
    let check = Check()
    // `switch` mode: time from play() to playing when alternating between two
    // public streams, for each buffering preset (channel-switch latency).
    // `errors` mode: how the engine reports streams a refusing or broken
    // provider would send (failure_server.py on 127.0.0.1).
    if ProcessInfo.processInfo.environment["PLAYBACK_CHECK_MODE"] == "errors", let base = ProcessInfo.processInfo.environment["PLAYBACK_CHECK_BASE"] {
        var bad: [String] = []
        for path in ["401", "403", "404", "html", "empty", "noise", "hang"] {
            check.log = []
            check.started = Date()
            check.lastState = .idle
            check.engine.play(url: URL(string: "\(base)/\(path)/1.ts")!, startAt: nil)
            _ = await check.wait(20, { if case .failed = check.engine.state { return true }; return false })
            let d = check.engine.diagnostics
            print("ERRORS \(path): final=\(check.engine.state) pictures=\(d.displayedPictures) video=\(Int(d.videoSize.width))x\(Int(d.videoSize.height)) states=[\(check.log.joined(separator: ", "))]")
            // Never "playing" without media; everything but a hanging server fails
            // (a hang is the player's opening timeout's job).
            var failed = false
            if case .failed = check.engine.state { failed = true }
            if check.log.contains(where: { $0.hasSuffix(" playing") }) || (path != "hang" && !failed) { bad.append(path) }
            check.engine.stop()
            try? await Task.sleep(for: .milliseconds(500))
        }
        print(bad.isEmpty ? "PLAYBACK_ERRORS PASS" : "PLAYBACK_ERRORS FAIL \(bad.joined(separator: ","))")
        exit(bad.isEmpty ? 0 : 1)
    }
    if let mode = ProcessInfo.processInfo.environment["PLAYBACK_CHECK_MODE"], mode == "switch" {
        let urls = [URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8")!, vodURL]
        for caching in [1500, 600] {
            check.engine.networkCachingMilliseconds = caching
            var times: [Double] = []
            for index in 0..<(rounds * 2) {
                let start = Date()
                check.engine.play(url: urls[index % 2], startAt: nil)
                if await check.wait(20, { check.engine.state == .playing && check.engine.diagnostics.displayedPictures > 0 }) {
                    times.append(Date().timeIntervalSince(start))
                }
            }
            check.engine.stop()
            let sorted = times.sorted()
            let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
            print(String(format: "SWITCH caching=%dms switches=%d/%d median=%.2fs min=%.2fs max=%.2fs", caching, times.count, rounds * 2,
                         median, sorted.first ?? 0, sorted.last ?? 0))
        }
        exit(0)
    }
    var failures = 0
    for index in 1...rounds {
        let failure = await check.round()
        print("round \(index): \(failure.map { "FAIL(\($0))" } ?? "ok")")
        if failure != nil { failures += 1; check.log.forEach { print("   \($0)") }; check.engine.stop() }
        try? await Task.sleep(for: .seconds(1))
    }
    print(failures == 0 ? "PLAYBACK_CHECK PASS rounds=\(rounds)" : "PLAYBACK_CHECK FAIL \(failures)/\(rounds)")
    exit(failures == 0 ? 0 : 1)
}
NSApplication.shared.run()
