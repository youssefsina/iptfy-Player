import SwiftData
import SwiftUI

struct RootView: View {
    @State private var player: PlayerViewModel
    @State private var selection: TestStream.ID?
    @State private var selfTest: PlaybackSelfTest?
    @Query(sort: \Playlist.createdAt) private var playlists: [Playlist]

    init(environment: AppEnvironment) {
        _player = State(initialValue: PlayerViewModel(engine: environment.makePlaybackEngine()))
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Test Streams") {
                    ForEach(TestStream.catalog) { stream in
                        Label(stream.name, systemImage: "dot.radiowaves.left.and.right")
                            .tag(stream.id)
                    }
                }
                Section("Playlists") {
                    if playlists.isEmpty {
                        Text("No playlists yet").foregroundStyle(.secondary)
                    }
                    ForEach(playlists) { playlist in
                        Label(playlist.name, systemImage: "list.bullet.rectangle")
                    }
                }
            }
            .accessibilityIdentifier("sidebar")
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            PlayerScreen(viewModel: player)
        }
        .navigationTitle("Streamly")
        .onChange(of: selection) { _, newValue in
            guard let stream = TestStream.catalog.first(where: { $0.id == newValue }) else { return }
            player.play(stream)
        }
        .task {
            guard LaunchOptions.playbackSelfTest, selfTest == nil, let first = TestStream.catalog.first else { return }
            let test = PlaybackSelfTest(viewModel: player)
            selfTest = test
            test.run(stream: first)
        }
    }
}
