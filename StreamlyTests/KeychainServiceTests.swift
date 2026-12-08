import Foundation
import Testing
@testable import Streamly

struct KeychainServiceTests {
    // Unique service per test run so tests never touch real app items.
    let store = KeychainService(service: "dev.streamly.tests.\(UUID().uuidString)")

    @Test func roundTripUpdateAndDelete() throws {
        let key = "playlist.test"
        defer { try? store.removeValue(for: key) }

        #expect(try store.string(for: key) == nil)

        try store.set("s3cret", for: key)
        #expect(try store.string(for: key) == "s3cret")

        try store.set("rotated", for: key)
        #expect(try store.string(for: key) == "rotated")

        try store.removeValue(for: key)
        #expect(try store.string(for: key) == nil)
    }

    @Test func removingMissingKeyDoesNotThrow() throws {
        try store.removeValue(for: "does-not-exist")
    }
}
