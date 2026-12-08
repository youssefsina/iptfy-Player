import SwiftUI

struct PlayerScreen: View {
    @Bindable var viewModel: PlayerViewModel

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                VideoSurfaceView(videoView: viewModel.videoView)
                if !viewModel.canControl {
                    ContentUnavailableView(
                        "No Stream Selected",
                        systemImage: "play.tv",
                        description: Text("Pick a test stream in the sidebar.")
                    )
                    .foregroundStyle(.white)
                }
            }
            .accessibilityIdentifier("player.surface")

            PlayerControlsView(viewModel: viewModel)
                .padding(12)
                .background(.bar)
        }
    }
}

struct PlayerControlsView: View {
    @Bindable var viewModel: PlayerViewModel

    var body: some View {
        HStack(spacing: 16) {
            Button {
                viewModel.togglePlayPause()
            } label: {
                Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 20)
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(!viewModel.canControl)
            .accessibilityIdentifier("player.playPause")

            Button {
                viewModel.stop()
            } label: {
                Image(systemName: "stop.fill").frame(width: 20)
            }
            .disabled(!viewModel.canControl)
            .accessibilityIdentifier("player.stop")

            Text(viewModel.statusText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("player.status")

            Spacer()

            if viewModel.diagnostics.videoSize.width > 0 {
                Text("\(Int(viewModel.diagnostics.videoSize.width))×\(Int(viewModel.diagnostics.videoSize.height))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Image(systemName: "speaker.wave.2.fill").foregroundStyle(.secondary)
            Slider(value: $viewModel.volume, in: 0...100)
                .frame(width: 120)
                .accessibilityIdentifier("player.volume")
        }
        .buttonStyle(.borderless)
    }
}
