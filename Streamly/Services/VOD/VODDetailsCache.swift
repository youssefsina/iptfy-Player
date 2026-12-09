import Foundation

/// In-memory cache of on-demand movie and series details. Details are
/// fetched only when a details screen opens; a second visit within `ttl`
/// (or a concurrent request for the same item) doesn't hit the provider again.
actor VODDetailsCache {
    enum Value: Sendable {
        case movie(XtreamMovieInfo)
        case series(XtreamSeriesInfo)
    }

    private struct Entry {
        var value: Value
        var storedAt: Date
    }

    private var entries: [String: Entry] = [:]
    private var inFlight: [String: Task<Value, Error>] = [:]
    private var order: [String] = []
    private let ttl: TimeInterval
    private let capacity: Int
    private(set) var fetchCount = 0

    init(ttl: TimeInterval = 30 * 60, capacity: Int = 300) {
        self.ttl = ttl
        self.capacity = capacity
    }

    static func key(_ playlistID: UUID, _ contentKey: String) -> String { "\(playlistID.uuidString)/\(contentKey)" }

    func value(for key: String, fetch: @escaping @Sendable () async throws -> Value) async throws -> Value {
        if let entry = entries[key], Date().timeIntervalSince(entry.storedAt) < ttl { return entry.value }
        if let task = inFlight[key] { return try await task.value }
        fetchCount += 1
        let task = Task { try await fetch() }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        let value = try await task.value
        entries[key] = Entry(value: value, storedAt: Date())
        order.removeAll { $0 == key }
        order.append(key)
        if order.count > capacity, let oldest = order.first {
            order.removeFirst()
            entries[oldest] = nil
        }
        return value
    }

    func invalidate(playlistID: UUID) {
        let prefix = playlistID.uuidString + "/"
        for key in entries.keys where key.hasPrefix(prefix) { entries[key] = nil }
        order.removeAll { $0.hasPrefix(prefix) }
    }

    func removeAll() {
        entries.removeAll()
        order.removeAll()
    }
}
