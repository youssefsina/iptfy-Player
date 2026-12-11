import SwiftUI

struct PlayerScreen: View {
    @Bindable var viewModel: PlayerViewModel
    var liveTV: LiveTVViewModel?
    /// Current programme of the live channel (nil: not shown).
    var guide: GuideViewModel?
    /// Settings ▸ Playback ▸ Show stream information button.
    var showsDiagnosticsButton = true
    var isFullscreen = false
    /// False while the movie player owns the video view (only one place
    /// may host it).
    var showsSurface = true
    var onToggleFullscreen: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if showsSurface {
                    VideoSurfaceView(videoView: viewModel.videoView)
                    overlay
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { if viewModel.canControl { onToggleFullscreen() } }
            .accessibilityIdentifier("player.surface")

            Divider()
            PlayerControlsView(
                guide: guide,
                showsDiagnosticsButton: showsDiagnosticsButton,
                viewModel: viewModel, liveTV: liveTV,
                isFullscreen: isFullscreen, onToggleFullscreen: onToggleFullscreen
            )
            .padding(.horizontal, AppSpacing.sm)
            .frame(height: 54)
            .background(AppColors.surface)
        }
    }

    @ViewBuilder
    private var overlay: some View {
        if let message = liveTV?.playbackError {
            PlayerMessageView(systemImage: "lock.trianglebadge.exclamationmark", title: "Can't Play Channel", message: message) {
                EmptyView()
            }
        } else if !viewModel.canControl || viewModel.isOnDemand {
            ContentUnavailableView(
                "No Stream Selected",
                systemImage: "play.tv",
                description: Text("Choose a channel to start watching.")
            )
            .foregroundStyle(.white)
        } else if let failure = viewModel.failureMessage {
            PlayerMessageView(systemImage: "exclamationmark.triangle", title: "Playback Failed", message: failure) {
                Button("Retry") { viewModel.retry() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("player.retry")
            }
        } else if viewModel.state == .ended {
            PlayerMessageView(systemImage: "antenna.radiowaves.left.and.right.slash", title: "Stream Ended", message: "The provider closed the stream.") {
                Button("Retry") { viewModel.retry() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("player.retry")
            }
        } else if viewModel.isLoading {
            VStack(spacing: AppSpacing.sm) {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                Text(viewModel.state == .opening ? "Connecting…" : "Buffering…")
                    .font(AppTypography.secondary.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(AppSpacing.lg)
            .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: AppRadius.dialog, style: .continuous))
            .transition(.opacity)
            .accessibilityIdentifier("player.loading")
        }
    }
}

private struct PlayerMessageView<Actions: View>: View {
    let systemImage: String
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            Image(systemName: systemImage)
                .font(.system(size: 30))
                .foregroundStyle(AppColors.warning)
                .accessibilityHidden(true)
            Text(title).font(AppTypography.panelTitle)
            Text(message)
                .font(AppTypography.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
                .frame(maxWidth: 380)
            actions
        }
        .foregroundStyle(.white)
        .padding(AppSpacing.xl)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: AppRadius.dialog, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.error")
    }
}

struct PlayerControlsView: View {
    var guide: GuideViewModel?
    var showsDiagnosticsButton = true
    @Bindable var viewModel: PlayerViewModel
    var liveTV: LiveTVViewModel?
    var isFullscreen = false
    var onToggleFullscreen: () -> Void = {}
    @State private var showsDiagnostics = false
    @State private var barWidth: CGFloat = 800

    /// The bar gives way in steps as it narrows: volume slider, then stop,
    /// then favorite and tracks move into a "More" menu. Mute, info and
    /// full screen always stay.
    private enum Density { case full, medium, compact }
    private var density: Density { barWidth >= 600 ? .full : barWidth >= 470 ? .medium : .compact }

    private var canSwitchChannels: Bool { !(liveTV?.library.catalog.channels.isEmpty ?? true) }

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.xxs) {
                transport("backward.end.fill", help: "Previous channel (⌘↑)", id: "player.previous") { liveTV?.playPrevious() }
                    .disabled(!canSwitchChannels)
                Button {
                    viewModel.togglePlayPause()
                } label: {
                    Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                // Space is handled by PlayerKeyboardController (never while typing).
                .disabled(!viewModel.canControl)
                .help(viewModel.isPlaying ? "Pause (Space)" : "Play (Space)")
                .accessibilityLabel(viewModel.isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("player.playPause")
                transport("forward.end.fill", help: "Next channel (⌘↓)", id: "player.next") { liveTV?.playNext() }
                    .disabled(!canSwitchChannels)
                if density != .compact {
                    transport("stop.fill", help: "Stop (⌘.)", id: "player.stop") { viewModel.stop() }
                        .disabled(!viewModel.canControl)
                }
            }

            nowPlaying
                .layoutPriority(1)

            Spacer(minLength: AppSpacing.xxs)

            if density == .compact {
                moreMenu
            } else if let channel = liveTV?.currentChannel, let liveTV {
                Button { liveTV.toggleFavorite(channel) } label: {
                    Image(systemName: liveTV.isFavorite(channel) ? "star.fill" : "star")
                        .foregroundStyle(liveTV.isFavorite(channel) ? AnyShapeStyle(AppColors.favorite) : AnyShapeStyle(AppColors.textSecondary))
                        .frame(width: 26, height: 26)
                }
                .help(liveTV.isFavorite(channel) ? "Remove from Favorites (⌘D)" : "Add to Favorites (⌘D)")
                .accessibilityLabel(liveTV.isFavorite(channel) ? "Remove from favorites" : "Add to favorites")
                .accessibilityIdentifier("player.favorite")
            }

            if density != .compact { trackMenus }

            if viewModel.canControl, showsDiagnosticsButton {
                Button { showsDiagnostics.toggle() } label: {
                    Image(systemName: "info.circle").frame(width: 26, height: 26)
                }
                .help("Stream information")
                .accessibilityLabel("Stream information")
                .accessibilityIdentifier("player.diagnostics")
                .popover(isPresented: $showsDiagnostics, arrowEdge: .top) {
                    PlaybackDiagnosticsView(viewModel: viewModel)
                }
            }

            HStack(spacing: AppSpacing.xxs) {
                muteButton
                if density == .full { volumeSlider }
            }

            Button(action: onToggleFullscreen) {
                Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .frame(width: 26, height: 26)
            }
            .disabled(!viewModel.canControl && !isFullscreen)
            .help(isFullscreen ? "Exit full screen (Esc)" : "Full screen (⇧⌘F)")
            .accessibilityLabel(isFullscreen ? "Exit full screen" : "Full screen")
            .accessibilityIdentifier("player.fullscreen")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(AppColors.textPrimary)
        .controlSize(.regular)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { barWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in barWidth = width }
            }
        }
    }

    /// Favorite and tracks when the bar is too narrow to show them.
    @ViewBuilder
    private var moreMenu: some View {
        let channel = liveTV?.currentChannel
        if channel != nil || viewModel.tracks.audio.count > 1 || !viewModel.tracks.subtitles.isEmpty {
            Menu {
                if let channel, let liveTV {
                    Button(liveTV.isFavorite(channel) ? "Remove from Favorites" : "Add to Favorites") { liveTV.toggleFavorite(channel) }
                }
                if viewModel.tracks.audio.count > 1 {
                    Picker("Audio", selection: Binding(get: { viewModel.tracks.currentAudioID ?? -1 },
                                                       set: { viewModel.selectAudioTrack($0) })) {
                        ForEach(viewModel.tracks.audio) { Text($0.name).tag($0.id) }
                    }
                }
                if !viewModel.tracks.subtitles.isEmpty {
                    Picker("Subtitles", selection: Binding(get: { viewModel.tracks.currentSubtitleID ?? -1 },
                                                           set: { viewModel.selectSubtitleTrack($0) })) {
                        ForEach(viewModel.tracks.subtitles) { Text($0.name).tag($0.id) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More playback options")
            .accessibilityIdentifier("player.more")
        }
    }

    private func transport(_ symbol: String, help: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .help(help)
        .accessibilityLabel(help.components(separatedBy: " (").first ?? help)
        .accessibilityIdentifier(id)
    }

    private var muteButton: some View {
        Button { viewModel.toggleMute() } label: {
            Image(systemName: volumeSymbol).frame(width: 26, height: 26)
        }
        .help(viewModel.isMuted ? "Unmute (⌃⌘M)" : "Mute (⌃⌘M)")
        .accessibilityLabel(viewModel.isMuted ? "Unmute" : "Mute")
        .accessibilityIdentifier("player.mute")
    }

    private var volumeSlider: some View {
        Slider(value: $viewModel.volume, in: 0...100)
            .frame(width: 90)
            .controlSize(.small)
            .help("Volume")
            .accessibilityLabel("Volume")
            .accessibilityIdentifier("player.volume")
    }

    private var volumeSymbol: String {
        if viewModel.isMuted || viewModel.volume == 0 { return "speaker.slash.fill" }
        if viewModel.volume < 34 { return "speaker.wave.1.fill" }
        if viewModel.volume < 67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private var currentProgram: EPGProgram? {
        guard let guide, let channel = liveTV?.currentChannel else { return nil }
        _ = guide.revision
        return guide.nowNext(channel).now
    }

    private var nowPlaying: some View {
        HStack(spacing: AppSpacing.xs) {
            if let item = viewModel.nowPlaying, liveTV?.currentChannel != nil {
                ChannelLogoView(url: item.logoURL, name: item.title, size: 30)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.nowPlaying?.title ?? "iptfy Player")
                    .font(AppTypography.bodyEmphasized)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if liveTV?.currentChannel != nil, viewModel.isPlaying {
                        Text("LIVE")
                            .font(AppTypography.badge)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(AppColors.live, in: RoundedRectangle(cornerRadius: 3))
                    }
                    Text(viewModel.statusText)
                        .font(AppTypography.metadata)
                        .foregroundStyle(viewModel.failureMessage == nil ? AnyShapeStyle(AppColors.textSecondary) : AnyShapeStyle(AppColors.danger))
                        .lineLimit(1)
                        .accessibilityIdentifier("player.status")
                    if viewModel.isPlaying, let program = currentProgram {
                        Text("· \(program.title)")
                            .font(AppTypography.metadata)
                            .foregroundStyle(AppColors.textSecondary)
                            .lineLimit(1)
                            .help("\(program.title) · until \(program.end.formatted(date: .omitted, time: .shortened))")
                            .accessibilityIdentifier("player.program")
                    }
                }
            }
        }
        .frame(minWidth: 60, alignment: .leading)
        .help([viewModel.nowPlaying?.title, viewModel.nowPlaying?.subtitle, viewModel.statusText].compactMap { $0 }.joined(separator: "\n"))
    }

    @ViewBuilder
    private var trackMenus: some View {
        if viewModel.tracks.audio.count > 1 {
            Menu {
                Picker("Audio", selection: Binding(
                    get: { viewModel.tracks.currentAudioID ?? -1 },
                    set: { viewModel.selectAudioTrack($0) }
                )) {
                    ForEach(viewModel.tracks.audio) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "waveform")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Audio track")
            .accessibilityLabel("Audio track")
            .accessibilityIdentifier("player.audioTracks")
        }
        if !viewModel.tracks.subtitles.isEmpty {
            Menu {
                Picker("Subtitles", selection: Binding(
                    get: { viewModel.tracks.currentSubtitleID ?? -1 },
                    set: { viewModel.selectSubtitleTrack($0) }
                )) {
                    ForEach(viewModel.tracks.subtitles) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "captions.bubble")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Subtitles")
            .accessibilityLabel("Subtitles")
            .accessibilityIdentifier("player.subtitles")
        }
    }
}

/// Optional technical panel (stream information). Numbers only: never the
/// stream URL, which may carry credentials.
struct PlaybackDiagnosticsView: View {
    let viewModel: PlayerViewModel

    var body: some View {
        let d = viewModel.diagnostics
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Stream Information").font(AppTypography.bodyEmphasized)
            Grid(alignment: .leading, horizontalSpacing: AppSpacing.md, verticalSpacing: 4) {
                row("Status", viewModel.statusText)
                if d.videoSize.width > 0 { row("Resolution", "\(Int(d.videoSize.width)) × \(Int(d.videoSize.height))") }
                if let codec = d.videoCodec {
                    row("Video", [codec, d.frameRate > 0 ? String(format: "%.3g fps", d.frameRate) : nil].compactMap { $0 }.joined(separator: " · "))
                }
                if let codec = d.audioCodec {
                    row("Audio", [codec, d.audioChannels > 0 ? "\(d.audioChannels) ch" : nil,
                                  d.audioSampleRate > 0 ? "\(d.audioSampleRate / 1000) kHz" : nil].compactMap { $0 }.joined(separator: " · "))
                }
                if d.inputBitrateKbps > 0 {
                    row("Bitrate", d.inputBitrateKbps >= 1000 ? String(format: "%.1f Mbit/s", d.inputBitrateKbps / 1000)
                                                               : String(format: "%.0f kbit/s", d.inputBitrateKbps))
                }
                row("Audio tracks", "\(d.audioTrackCount)")
                row("Decoded frames", d.decodedVideoFrames.formatted())
                row("Displayed pictures", d.displayedPictures.formatted())
                row("Audio buffers", d.playedAudioBuffers.formatted())
                row("Dropped pictures", d.lostPictures.formatted())
                if viewModel.reconnectCount > 0 { row("Reconnections", "\(viewModel.reconnectCount)") }
                if d.durationSeconds > 0 {
                    row("Position", "\(Theme.timecode(d.positionSeconds)) / \(Theme.timecode(d.durationSeconds))")
                }
                row("Seekable", d.isSeekable ? "Yes" : "No (live)")
            }
            .font(AppTypography.secondary)
        }
        .padding(AppSpacing.md)
        .frame(minWidth: 240)
        .accessibilityIdentifier("player.diagnosticsPanel")
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(AppColors.textSecondary)
            Text(value).monospacedDigit().textSelection(.enabled)
        }
    }
}
