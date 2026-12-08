import Foundation
import SwiftData
import Testing
@testable import Streamly

@MainActor
struct PersistenceTests {
    @Test func insertAndFetchPlaylistInMemory() throws {
        let container = PersistenceController.makeContainer(inMemory: true)
        let context = container.mainContext
        let playlist = Playlist(name: "Sample", kind: .m3uURL, sourceHint: "https://example.com")
        context.insert(playlist)
        try context.save()

        let fetched = try context.fetch(FetchDescriptor<Playlist>())
        #expect(fetched.count == 1)
        #expect(fetched.first?.name == "Sample")
        #expect(fetched.first?.credentialKey == "playlist.\(playlist.id.uuidString)")
    }
}
