import SwiftUI

struct PlayerScreen: View {
    @Bindable var viewModel: PlayerViewModel
    var liveTV: LiveTVViewModel?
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

            PlayerControlsView(
                viewModel: viewModel, liveTV: liveTV,
                isFullscreen: isFullscreen, onToggleFullscreen: onToggleFullscreen
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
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
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                Text(viewModel.state == .opening ? "Connecting…" : "Buffering…")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(20)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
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
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 34))
                .foregroundStyle(.yellow)
            Text(title).font(.headline)
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
                .frame(maxWidth: 380)
            actions
        }
        .foregroundStyle(.white)
        .padding(24)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.error")
    }
}

struct PlayerControlsView: View {
    @Bindable var viewModel: PlayerViewModel
    var liveTV: LiveTVViewModel?
    var isFullscreen = false
    var onToggleFullscreen: () -> Void = {}

    private var canSwitchChannels: Bool { !(liveTV?.library.catalog.channels.isEmpty ?? true) }

    var body: some View {
        HStack(spacing: 14) {
            Button { liveTV?.playPrevious() } label: {
                Image(systemName: "backward.end.fill").frame(width: 18)
            }
            .disabled(!canSwitchChannels)
            .help("Previous channel (⌘↑)")
            .accessibilityIdentifier("player.previous")

            Button {
                viewModel.togglePlayPause()
            } label: {
                Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 20)
            }
            // Space is handled by PlayerKeyboardController (never while typing).
            .disabled(!viewModel.canControl)
            .help(viewModel.isPlaying ? "Pause (Space)" : "Play (Space)")
            .accessibilityIdentifier("player.playPause")

            Button {
                viewModel.stop()
            } label: {
                Image(systemName: "stop.fill").frame(width: 20)
            }
            .disabled(!viewModel.canControl)
            .help("Stop (⌘.)")
            .accessibilityIdentifier("player.stop")

            Button { liveTV?.playNext() } label: {
                Image(systemName: "forward.end.fill").frame(width: 18)
            }
            .disabled(!canSwitchChannels)
            .help("Next channel (⌘↓)")
            .accessibilityIdentifier("player.next")

            nowPlaying

            Spacer(minLength: 8)

            if let channel = liveTV?.currentChannel, let liveTV {
                Button { liveTV.toggleFavorite(channel) } label: {
                    Image(systemName: liveTV.isFavorite(channel) ? "star.fill" : "star")
                        .foregroundStyle(liveTV.isFavorite(channel) ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
                }
                .help(liveTV.isFavorite(channel) ? "Remove from Favorites (⌘D)" : "Add to Favorites (⌘D)")
                .accessibilityIdentifier("player.favorite")
            }

            trackMenus

            if viewModel.diagnostics.videoSize.width > 0 {
                Text("\(Int(viewModel.diagnostics.videoSize.width))×\(Int(viewModel.diagnostics.videoSize.height))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help("Video resolution")
            }

            Button { viewModel.toggleMute() } label: {
                Image(systemName: volumeSymbol).frame(width: 22)
            }
            .help(viewModel.isMuted ? "Unmute (⌃⌘M)" : "Mute (⌃⌘M)")
            .accessibilityIdentifier("player.mute")

            Slider(value: $viewModel.volume, in: 0...100)
                .frame(width: 100)
                .help("Volume")
                .accessibilityIdentifier("player.volume")

            Button(action: onToggleFullscreen) {
                Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .disabled(!viewModel.canControl && !isFullscreen)
            .help(isFullscreen ? "Exit full screen (Esc)" : "Full screen (⇧⌘F)")
            .accessibilityIdentifier("player.fullscreen")
        }
        .buttonStyle(.borderless)
        .controlSize(.regular)
    }

    private var volumeSymbol: String {
        if viewModel.isMuted || viewModel.volume == 0 { return "speaker.slash.fill" }
        if viewModel.volume < 34 { return "speaker.wave.1.fill" }
        if viewModel.volume < 67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private var nowPlaying: some View {
        HStack(spacing: 8) {
            if let item = viewModel.nowPlaying, liveTV?.currentChannel != nil {
                ChannelLogoView(url: item.logoURL, name: item.title, size: 26)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(viewModel.nowPlaying?.title ?? "Streamly")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(viewModel.statusText)
                    .font(.caption)
                    .foregroundStyle(viewModel.failureMessage == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                    .lineLimit(1)
                    .accessibilityIdentifier("player.status")
            }
        }
        .frame(minWidth: 80, alignment: .leading)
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
            .accessibilityIdentifier("player.subtitles")
        }
    }
}
