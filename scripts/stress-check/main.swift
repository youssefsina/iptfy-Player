// Headless stress check: the real PlayerViewModel (reconnect, stall monitor,
// opening watchdog) on the real VLCPlaybackEngine with dummy outputs (no
// window, no sound). Media: synthetic files on media_server.py (127.0.0.1)
// and a few public test streams. Prints STRESS lines and STRESS PASS/FAIL.
// Env: STRESS_BASE (server), STRESS_PHASES (formats,switch,long,network),
// STRESS_SWITCHES (default 120), STRESS_LONG_SECONDS (default 600).
import AppKit
import Darwin

let env = ProcessInfo.processInfo.environment
let base = env["STRESS_BASE"]!
let phases = Set((env["STRESS_PHASES"] ?? "formats,switch,long,network").split(separator: ",").map(String.init))
let switches = Int(env["STRESS_SWITCHES"] ?? "120") ?? 120
let longSeconds = Double(env["STRESS_LONG_SECONDS"] ?? "600") ?? 600
/// Control requests to the media server leave no cache or cookie files.
let control = URLSession(configuration: .ephemeral)
let publicHLS = URL(string: "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8")!
let publicFMP4 = URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8")!

// MARK: - Process resources

func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

func openFDs() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1 }

func threadCount() -> Int {
    var list: thread_act_array_t?
    var count: mach_msg_type_number_t = 0
    guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return -1 }
    for i in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[i]) }
    vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(count) * MemoryLayout<thread_act_t>.stride))
    return Int(count)
}

struct Resources: CustomStringConvertible {
    let mb = footprintMB(), fds = openFDs(), threads = threadCount()
    var description: String { String(format: "footprint=%.1fMB fds=%d threads=%d", mb, fds, threads) }
}

// MARK: - Harness

@MainActor
final class Stress {
    let engine = VLCPlaybackEngine(headless: true)
    lazy var player = PlayerViewModel(engine: engine)
    var failures: [String] = []
    var states: [String] = []
    var started = Date()

    init() {
        player.onEngineUpdate = { [weak self] in
            guard let self else { return }
            let text = "\(self.player.state)" + (self.player.reconnectAttempt.map { " (reconnect \($0))" } ?? "")
            if self.states.last?.hasSuffix(text) != true {
                self.states.append(String(format: "%.1fs %@", Date().timeIntervalSince(self.started), text))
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

    func sleep(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    var showsPicture: Bool { player.state == .playing && player.diagnostics.displayedPictures > 0 }

    func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        print("STRESS \(ok ? "ok  " : "FAIL") \(name)\(detail().isEmpty ? "" : " — \(detail())")")
        if !ok {
            failures.append(name)
            states.suffix(12).forEach { print("     \($0)") }
        }
    }

    func open(_ url: URL, _ kind: NowPlaying.Kind, startAt: Double? = nil) {
        states = []; started = Date()
        player.play(NowPlaying(id: url.absoluteString, title: url.lastPathComponent, url: url, kind: kind, startAt: startAt))
    }

    func local(_ path: String) -> URL { URL(string: "\(base)/\(path)")! }

    func server(_ path: String) async {
        _ = try? await control.data(from: local(path))
    }

    // MARK: Phases

    /// Each container: start, decoded picture, duration, seek, pause holds,
    /// resume, audio-track switch.
    func formats() async {
        let items: [(String, URL, Bool)] = [
            ("mp4", local("vod/movie.mp4"), true), ("mkv", local("vod/movie.mkv"), true),
            ("ts", local("vod/movie.ts"), true), ("hls", publicHLS, false), ("hls-fmp4", publicFMP4, false),
        ]
        for (name, url, isLocal) in items {
            open(url, .onDemand)
            let t0 = Date()
            guard await wait(25, { showsPicture }) else { check(false, "formats.\(name).start", "\(player.state)"); player.stop(); continue }
            let startTime = Date().timeIntervalSince(t0)
            _ = await wait(5, { player.canSeek && !player.tracks.audio.isEmpty })
            let d = player.diagnostics
            let audio = player.tracks.audio.filter { $0.id >= 0 }
            check(true, "formats.\(name).start", String(format: "%.2fs %@ %dx%d, %@, duration %.0fs, audio tracks %d",
                                                        startTime, d.videoCodec ?? "?", Int(d.videoSize.width), Int(d.videoSize.height),
                                                        d.audioCodec ?? "?", d.durationSeconds, audio.count))
            if isLocal, name != "ts" {
                check(abs(d.durationSeconds - 120) < 2, "formats.\(name).duration", String(format: "%.1fs", d.durationSeconds))
            }
            if player.canSeek {
                let target = isLocal ? 60.0 : 300.0
                player.seek(to: target)
                let seeked = await wait(15, { player.position >= target - 2 && player.position < target + 15 && showsPicture })
                check(seeked, "formats.\(name).seek", String(format: "position %.1fs", player.position))
            } else {
                // libVLC gives no length for MPEG-TS over HTTP (it would have to read the
                // file's end) and none for this live-style HLS: no timeline, as in VLC.
                print("STRESS note formats.\(name): no seekable timeline (duration \(d.durationSeconds)s, seekable \(d.isSeekable))")
                check(name == "ts" || name == "hls-fmp4", "formats.\(name).seekable", "not seekable")
            }
            player.togglePlayPause()
            let paused = await wait(8, { player.state == .paused })
            let at = player.position
            await sleep(3)
            check(paused && player.state == .paused && abs(player.position - at) < 1, "formats.\(name).pause-holds", "\(player.state)")
            player.togglePlayPause()
            check(await wait(10, { player.state == .playing }), "formats.\(name).resume", "\(player.state)")
            if isLocal {
                guard audio.count >= 2, let other = audio.first(where: { $0.id != player.tracks.currentAudioID }) else {
                    check(false, "formats.\(name).audio-tracks", "\(audio.count) tracks"); player.stop(); continue
                }
                player.selectAudioTrack(other.id)
                let blocks = player.diagnostics.decodedAudioBlocks
                let switched = await wait(5, { player.tracks.currentAudioID == other.id })
                let audible = await wait(5, { player.diagnostics.decodedAudioBlocks > blocks + 10 })
                check(switched && audible && player.state == .playing, "formats.\(name).audio-track", "now \(other.name)")
            }
            let subtitles = player.tracks.subtitles.filter { $0.id >= 0 }
            if name == "mkv" {
                if let french = subtitles.first(where: { $0.name.lowercased().contains("fr") }) {
                    player.selectSubtitleTrack(french.id)
                    let on = await wait(5, { player.tracks.currentSubtitleID == french.id })
                    player.selectSubtitleTrack(-1)
                    let off = await wait(5, { (player.tracks.currentSubtitleID ?? -1) < 0 })
                    check(on && off && player.state == .playing, "formats.mkv.subtitles", "\(subtitles.map(\.name)) on=\(on) off=\(off)")
                } else { check(false, "formats.mkv.subtitles", "tracks \(subtitles.map(\.name))") }
            }
            player.stop()
            await sleep(0.5)
        }
    }

    /// Many switches through local files, the local live channel and a few
    /// public streams, plus rapid-fire bursts; memory, threads and descriptors
    /// must come back after stop.
    func switching() async {
        let rotation: [(URL, NowPlaying.Kind)] = [
            (local("vod/movie.mp4"), .onDemand), (local("live.ts"), .live), (local("vod/movie.mkv"), .onDemand),
            (local("vod/movie.ts"), .onDemand),
        ]
        let before = Resources()
        var warm: Resources?
        var times: [Double] = []
        var misses = 0
        for index in 0..<switches {
            let (url, kind) = index % 15 == 14 ? (publicHLS, .onDemand) : rotation[index % rotation.count]
            open(url, kind, startAt: index % 3 == 0 && kind == .onDemand ? 30 : nil)
            let t0 = Date()
            if await wait(20, { showsPicture }) { times.append(Date().timeIntervalSince(t0)) } else {
                misses += 1; print("STRESS miss switch \(index) \(url.lastPathComponent): \(player.state)")
            }
            if index == 9 { warm = Resources() }
            // Burst: three opens 100 ms apart, the last must win.
            if index % 20 == 19 {
                for path in ["vod/movie.mkv", "vod/movie.ts", "vod/movie.mp4"] {
                    open(local(path), .onDemand); await sleep(0.1)
                }
                let ok = await wait(20, { showsPicture && player.nowPlaying?.url == local("vod/movie.mp4") })
                if !ok { misses += 1; print("STRESS miss burst after \(index): \(player.state)") }
            }
        }
        player.stop()
        await sleep(5)
        let after = Resources()
        let sorted = times.sorted()
        print(String(format: "STRESS switch n=%d ok=%d median=%.2fs p95=%.2fs max=%.2fs", switches, times.count,
                     sorted.isEmpty ? 0 : sorted[sorted.count / 2], sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, sorted.count * 95 / 100)],
                     sorted.last ?? 0))
        print("STRESS resources start: \(before)\nSTRESS resources after 10: \(warm.map { "\($0)" } ?? "-")\nSTRESS resources end (stopped): \(after)")
        check(misses == 0, "switch.all-started", "\(misses) misses")
        check(player.state == .stopped, "switch.final-stopped", "\(player.state)")
        if let warm {
            check(after.mb - warm.mb < 40, "switch.memory", String(format: "%+.1f MB after warm-up", after.mb - warm.mb))
            check(after.fds - before.fds <= 2, "switch.descriptors", "\(after.fds - before.fds) more")
            check(after.threads - warm.threads <= 4, "switch.threads", "\(after.threads - warm.threads) more")
        }
    }

    /// Prolonged live playback: keeps decoding, no reconnects, flat memory.
    func long() async {
        open(local("live.ts"), .live)
        guard await wait(20, { showsPicture }) else { check(false, "long.start", "\(player.state)"); return }
        await sleep(20)
        let start = Resources()
        var lastFrames = player.diagnostics.decodedVideoFrames
        var stalls = 0
        let t0 = Date()
        var samples: [Double] = []
        while Date().timeIntervalSince(t0) < longSeconds {
            await sleep(30)
            let frames = player.diagnostics.decodedVideoFrames
            if frames <= lastFrames || player.state != .playing { stalls += 1; print("STRESS long stall at \(Int(Date().timeIntervalSince(t0)))s: \(player.state)") }
            lastFrames = frames
            samples.append(footprintMB())
        }
        let end = Resources()
        let d = player.diagnostics
        print(String(format: "STRESS long %.0fs frames=%d lost=%d reconnects=%d footprint %@",
                     longSeconds, d.decodedVideoFrames, d.lostPictures, player.reconnectCount,
                     samples.map { String(format: "%.0f", $0) }.joined(separator: ",")))
        check(stalls == 0 && player.reconnectCount == 0, "long.continuous", "\(stalls) stalls, \(player.reconnectCount) reconnects")
        check(end.mb - start.mb < 25, "long.memory", String(format: "%+.1f MB over %.0fs", end.mb - start.mb, longSeconds))
        check(end.fds <= start.fds + 2 && end.threads <= start.threads + 4, "long.resources", "\(start) → \(end)")
        player.stop()
        await sleep(1)
    }

    /// Outages: short cut, hanging connection, outage longer than all
    /// attempts, file cut mid-movie.
    func network() async {
        // Short outage on a live channel: reconnects and plays again.
        open(local("live.ts"), .live)
        if await wait(20, { showsPicture }) {
            await sleep(3)
            await server("cut?s=4")
            let sawReconnect = await wait(15, { player.reconnectAttempt != nil })
            let back = await wait(40, { showsPicture && player.reconnectAttempt == nil })
            check(sawReconnect && back && player.reconnectCount >= 1, "network.short-outage", "reconnects \(player.reconnectCount), \(player.state)")
        } else { check(false, "network.short-outage", "didn't start: \(player.state)") }

        // Connection kept open but no data: the stall monitor reconnects.
        open(local("live.ts"), .live)
        if await wait(20, { showsPicture }) {
            await sleep(3)
            await server("stall?s=22")
            let detected = await wait(35, { player.reconnectAttempt != nil || player.reconnectCount > 0 })
            let back = await wait(45, { showsPicture && player.reconnectAttempt == nil })
            check(detected && back, "network.stall", "reconnects \(player.reconnectCount), \(player.state)")
        } else { check(false, "network.stall", "didn't start: \(player.state)") }

        // Outage longer than every attempt: bounded, ends in a clear failure.
        open(local("live.ts"), .live)
        if await wait(20, { showsPicture }) {
            await sleep(2)
            // Longer than all attempts (1+2+4+8+15 s plus each failed open).
            let outageEnds = Date().addingTimeInterval(45)
            await server("cut?s=45")
            let gaveUp = await wait(44, { if case .failed = player.state, player.reconnectAttempt == nil { return true }; return false })
            let attempts = player.reconnectCount
            await sleep(6)
            let stayed = player.reconnectCount == attempts
            check(gaveUp && stayed && attempts == player.reconnectPolicy.maxAttempts, "network.long-outage-bounded",
                  "attempts \(attempts), message: \(player.failureMessage ?? "none")")
            await sleep(max(0, outageEnds.timeIntervalSinceNow + 1))
            player.retry()
            check(await wait(25, { showsPicture }), "network.retry-after-outage", "\(player.state)")
        } else { check(false, "network.long-outage-bounded", "didn't start: \(player.state)") }

        // A movie whose connection is cut ~30% in: playback continues past it.
        open(local("flaky/movie.mp4"), .onDemand)
        if await wait(20, { showsPicture }) {
            let through = await wait(75, { player.position > 55 && player.state == .playing })
            check(through, "network.vod-cut", String(format: "position %.0fs, reconnects %d, %@", player.position, player.reconnectCount, "\(player.state)"))
        } else { check(false, "network.vod-cut", "didn't start: \(player.state)") }
        player.stop()
        await sleep(3)
        print("STRESS resources after network: \(Resources())")
    }
}

NSApplication.shared.setActivationPolicy(.prohibited)
Task { @MainActor in
    let stress = Stress()
    print("STRESS resources idle: \(Resources())")
    if phases.contains("formats") { await stress.formats() }
    if phases.contains("switch") { await stress.switching() }
    if phases.contains("network") { await stress.network() }
    if phases.contains("long") { await stress.long() }
    print("STRESS resources final: \(Resources())")
    if env["STRESS_LSOF"] != nil {
        let lsof = Process()
        lsof.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        lsof.arguments = ["-n", "-P", "-p", "\(getpid())"]
        try? lsof.run(); lsof.waitUntilExit()
    }
    print(stress.failures.isEmpty ? "STRESS PASS" : "STRESS FAIL \(stress.failures.joined(separator: ","))")
    exit(stress.failures.isEmpty ? 0 : 1)
}
NSApplication.shared.run()

/// Stand-in for the app's settings type (AppSettings.swift needs the whole app).
struct TrackLanguagePreference { static let off = "off" }
