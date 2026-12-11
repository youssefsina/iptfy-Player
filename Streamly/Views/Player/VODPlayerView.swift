import AppKit
import SwiftUI

/// Full-window movie/episode player: the video first, with overlay controls
/// that hide while playing and come back when the pointer moves. The engine
/// and its video view are reused; showing or hiding controls never touches
/// playback.
struct VODPlayerView: View {
    let model: AppModel
    @Bindable var controller: VODPlaybackController
    @Bindable var player: PlayerViewModel
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var menuTracking = false
    @State private var hoveringControls = false
    @State private var scrubPosition: Double?
    @State private var isFullscreen = false

    private var settings: AppSettings { model.settings }
    private var showsControls: Bool { controlsVisible || !player.isPlaying || scrubPosition != nil || menuTracking }

    var body: some View {
        ZStack {
            Color.black
            VideoSurfaceView(videoView: player.videoView)
                .accessibilityIdentifier("vod.surface")
            centerState
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if controller.upNext != nil || (controller.didFinish && controller.item?.kind == .episode) {
                    upNextCard
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, 28)
                        .padding(.bottom, 12)
                }
                bottomBar
            }
            .opacity(showsControls ? 1 : 0)
            .animation(.easeInOut(duration: 0.2), value: showsControls)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active = phase { reveal() }
        }
        .onTapGesture(count: 2) { model.toggleFullscreen() }
        .onTapGesture { controller.togglePlayPause(); reveal() }
        .onAppear { reveal(); isFullscreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) ?? false }
        .onDisappear { hideTask?.cancel(); NSCursor.setHiddenUntilMouseMoves(false) }
        .onChange(of: player.state) { _, _ in reveal() }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in menuTracking = true }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
            menuTracking = false
            reveal()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in isFullscreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in isFullscreen = false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vod.player")
    }

    // MARK: Auto-hide

    private func reveal() {
        controlsVisible = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, player.isPlaying, !menuTracking, !hoveringControls, scrubPosition == nil else { return }
            controlsVisible = false
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    // MARK: Center

    @ViewBuilder
    private var centerState: some View {
        if let message = controller.errorMessage ?? player.failureMessage {
            messageCard(symbol: "exclamationmark.triangle", title: "Playback Failed", message: message) {
                Button("Back") { controller.close() }
                    .buttonStyle(SecondaryButtonStyle(onMedia: true))
                Button("Retry") { player.retry() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("vod.retry")
            }
        } else if controller.didFinish && controller.upNext == nil {
            messageCard(symbol: "checkmark.circle", title: "Finished",
                        message: controller.item?.kind == .episode ? "That was the last available episode." : "You've reached the end.") {
                Button("Back") { controller.close() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("vod.finishedBack")
                Button("Watch Again") {
                    if let item = controller.item { controller.play(item, from: nil) }
                }
                .buttonStyle(SecondaryButtonStyle(onMedia: true))
            }
        } else if player.isLoading {
            VStack(spacing: AppSpacing.sm) {
                ProgressView().controlSize(.large).tint(.white)
                Text(player.state == .opening ? "Opening…" : "Buffering…")
                    .font(AppTypography.secondary.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(AppSpacing.lg)
            .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: AppRadius.dialog, style: .continuous))
            .accessibilityIdentifier("vod.loading")
        }
    }

    private func messageCard<Actions: View>(symbol: String, title: String, message: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: AppSpacing.sm) {
            Image(systemName: symbol).font(.system(size: 30)).foregroundStyle(AppColors.warning).accessibilityHidden(true)
            Text(title).font(AppTypography.panelTitle)
            Text(message).font(AppTypography.body).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.8)).frame(maxWidth: 420)
            HStack(spacing: AppSpacing.xs) { actions() }.padding(.top, AppSpacing.xxs)
        }
        .foregroundStyle(.white)
        .padding(AppSpacing.xl)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: AppRadius.dialog, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vod.message")
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(alignment: .center, spacing: 14) {
            Button { controller.close() } label: {
                Label("Back", systemImage: "chevron.left").labelStyle(.titleAndIcon)
            }
            .buttonStyle(OverlayButtonStyle())
            .keyboardShortcut(.cancelAction)
            .help("Back (Esc)")
            .accessibilityIdentifier("vod.back")
            VStack(alignment: .leading, spacing: 2) {
                Text(controller.item?.title ?? "")
                    .font(AppTypography.playerTitle)
                    .lineLimit(1)
                    .accessibilityIdentifier("vod.title")
                if let subtitle = controller.item?.subtitle {
                    Text(subtitle).font(AppTypography.secondary).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
            }
            Spacer()
            Button { model.toggleFullscreen() } label: {
                Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(OverlayButtonStyle())
            .help(isFullscreen ? "Exit Full Screen (F)" : "Full Screen (F)")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.top, isFullscreen ? 16 : 36)
        .padding(.bottom, 28)
        .background(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom))
        .onHover { hoveringControls = $0 }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 10) {
            timeline
            HStack(spacing: 18) {
                if controller.item?.kind == .episode {
                    Button { controller.playPreviousEpisode() } label: { Image(systemName: "backward.end.fill") }
                        .disabled(controller.previousEpisode == nil)
                        .help("Previous Episode (⇧⌘←)")
                        .accessibilityIdentifier("vod.previousEpisode")
                }
                Button { player.skip(by: -Double(settings.skipInterval)); reveal() } label: {
                    Image(systemName: skipSymbol(back: true))
                }
                .disabled(!player.canSeek)
                .help("Back \(settings.skipInterval) seconds (←)")
                .accessibilityIdentifier("vod.skipBack")

                Button { controller.togglePlayPause(); reveal() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 26)).frame(width: 30)
                }
                .help(player.isPlaying ? "Pause (Space)" : "Play (Space)")
                .accessibilityIdentifier("vod.playPause")

                Button { player.skip(by: Double(settings.skipInterval)); reveal() } label: {
                    Image(systemName: skipSymbol(back: false))
                }
                .disabled(!player.canSeek)
                .help("Forward \(settings.skipInterval) seconds (→)")
                .accessibilityIdentifier("vod.skipForward")

                if controller.item?.kind == .episode {
                    Button { controller.playNextEpisode() } label: { Image(systemName: "forward.end.fill") }
                        .disabled(controller.nextEpisode == nil)
                        .help("Next Episode (⇧⌘→)")
                        .accessibilityIdentifier("vod.nextEpisode")
                }

                Spacer(minLength: 12)

                Button { player.toggleMute() } label: { Image(systemName: volumeSymbol).frame(width: 22) }
                    .help(player.isMuted ? "Unmute (M)" : "Mute (M)")
                    .accessibilityIdentifier("vod.mute")
                Slider(value: $player.volume, in: 0...100)
                    .frame(width: 100)
                    .controlSize(.small)
                    .tint(.white)
                    .help("Volume (↑/↓)")
                    .accessibilityIdentifier("vod.volume")

                trackMenus
                speedMenu
                aspectMenu

                Button { model.toggleFullscreen() } label: {
                    Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                .help(isFullscreen ? "Exit Full Screen (F / Esc)" : "Full Screen (F)")
                .accessibilityIdentifier("vod.fullscreen")
            }
            .font(.system(size: 17, weight: .semibold))
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.top, 36)
        .padding(.bottom, 20)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
        .onHover { hoveringControls = $0 }
    }

    private var timeline: some View {
        let duration = player.duration ?? controller.item?.durationHint ?? 0
        let position = scrubPosition ?? player.position
        return HStack(spacing: 12) {
            Text(Theme.timecode(position))
                .font(.caption.monospacedDigit())
                .frame(minWidth: 52, alignment: .leading)
                .accessibilityIdentifier("vod.elapsed")
            Slider(value: Binding(get: { min(position, max(duration, 1)) },
                                  set: { scrubPosition = $0 }),
                   in: 0...max(duration, 1)) { editing in
                if !editing, let target = scrubPosition {
                    player.seek(to: target)
                    scrubPosition = nil
                    reveal()
                }
            }
            .controlSize(.small)
            .tint(.accentColor)
            .disabled(!player.canSeek)
            .accessibilityLabel("Timeline")
            .accessibilityValue("\(Theme.timecode(position)) of \(Theme.timecode(duration))")
            .accessibilityIdentifier("vod.timeline")
            Text(duration > 0 ? "-" + Theme.timecode(max(0, duration - position)) : "--:--")
                .font(.caption.monospacedDigit())
                .frame(minWidth: 58, alignment: .trailing)
                .help(duration > 0 ? "Duration \(Theme.timecode(duration))" : "Duration unknown")
                .accessibilityIdentifier("vod.remaining")
        }
    }

    private func skipSymbol(back: Bool) -> String {
        let seconds = [5, 10, 15, 30].contains(settings.skipInterval) ? settings.skipInterval : 10
        return back ? "gobackward.\(seconds)" : "goforward.\(seconds)"
    }

    private var volumeSymbol: String {
        if player.isMuted || player.volume == 0 { return "speaker.slash.fill" }
        if player.volume < 34 { return "speaker.wave.1.fill" }
        if player.volume < 67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    @ViewBuilder
    private var trackMenus: some View {
        Menu {
            if player.tracks.audio.isEmpty {
                Text("No alternative audio tracks")
            } else {
                Picker("Audio", selection: Binding(get: { player.tracks.currentAudioID ?? -1 }, set: { player.selectAudioTrack($0) })) {
                    ForEach(player.tracks.audio) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
            }
        } label: {
            Image(systemName: "waveform")
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Audio Track")
        .accessibilityIdentifier("vod.audio")

        Menu {
            if player.tracks.subtitles.isEmpty {
                Text("No subtitles in this stream")
            } else {
                Picker("Subtitles", selection: Binding(get: { player.tracks.currentSubtitleID ?? -1 }, set: { player.selectSubtitleTrack($0) })) {
                    ForEach(player.tracks.subtitles) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
            }
        } label: {
            Image(systemName: "captions.bubble")
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Subtitles")
        .accessibilityIdentifier("vod.subtitles")
    }

    private var speedMenu: some View {
        Menu {
            Picker("Speed", selection: $player.rate) {
                ForEach(PlayerViewModel.rateChoices, id: \.self) { rate in
                    Text(rate == 1 ? "Normal" : "\(rate.formatted())×").tag(rate)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Text(player.rate == 1 ? "1×" : "\(player.rate.formatted())×")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(!player.canSeek)
        .help("Playback Speed")
        .accessibilityIdentifier("vod.speed")
    }

    private var aspectMenu: some View {
        Menu {
            Picker("Aspect Ratio", selection: $player.aspect) {
                ForEach(VideoAspect.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "aspectratio")
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Aspect Ratio")
        .accessibilityIdentifier("vod.aspect")
    }

    // MARK: Up next

    @ViewBuilder
    private var upNextCard: some View {
        if let next = controller.upNext {
            HStack(spacing: 14) {
                ArtworkImage(url: ArtworkURL.validated(next.episode.imageURL) ?? controller.item?.artworkURL, maxPointSize: 200,
                             placeholderSymbol: "play.rectangle")
                    .frame(width: 144, height: 81)
                    .clipShape(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                    Text("UP NEXT").font(AppTypography.badge).tracking(0.8).foregroundStyle(.white.opacity(0.7))
                    Text("\(next.code) — \(next.episode.title)").font(AppTypography.bodyEmphasized).lineLimit(2)
                    if let countdown = controller.countdown {
                        Text("Playing in \(countdown) s")
                            .font(AppTypography.secondary.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                            .accessibilityIdentifier("vod.countdown")
                    }
                    HStack {
                        Button(controller.countdown == nil ? "Play" : "Play Now") { controller.playNextEpisode() }
                            .buttonStyle(PrimaryButtonStyle())
                            .keyboardShortcut(.defaultAction)
                            .accessibilityIdentifier("vod.playNext")
                        if controller.countdown != nil {
                            Button("Cancel") { controller.cancelCountdown() }
                                .buttonStyle(SecondaryButtonStyle(onMedia: true))
                                .accessibilityIdentifier("vod.cancelCountdown")
                        }
                    }
                }
                .frame(width: 260, alignment: .leading)
            }
            .foregroundStyle(.white)
            .padding(AppSpacing.md)
            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: AppRadius.panel, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("vod.upNext")
        }
    }
}

/// Rounded translucent button used on top of video.
struct OverlayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppTypography.button)
            .padding(.horizontal, AppSpacing.sm)
            .padding(.vertical, 7)
            .background(.black.opacity(configuration.isPressed ? 0.6 : 0.4), in: Capsule())
            .contentShape(Capsule())
    }
}
