import AppKit
import CryptoKit
import Foundation
import ImageIO
import os

/// Provider-supplied image URLs are untrusted: only plain http(s) URLs with
/// a host and no embedded user/password are ever requested.
enum ArtworkURL {
    nonisolated static func validated(_ text: String?) -> URL? {
        guard let text, !text.isEmpty, text.count < 2048 else { return nil }
        return validated(URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    nonisolated static func validated(_ url: URL?) -> URL? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }
}

/// Fetches image bytes. The default implementation is a cookie-less,
/// credential-less `URLSession`; tests inject their own.
protocol ArtworkFetching: Sendable {
    func fetch(_ url: URL) async throws -> (Data, Int)
}

enum ArtworkError: Error, Equatable {
    case httpStatus(Int)
    case tooLarge
    case transient
}

/// Size limits and lifetimes of the artwork caches.
struct ArtworkCacheConfiguration: Sendable, Equatable {
    var memoryLimitBytes = 96 * 1024 * 1024
    var diskLimitBytes: Int64 = 300 * 1024 * 1024
    /// Disk entries older than this are refetched.
    var expiration: TimeInterval = 7 * 24 * 3600
    var maxConcurrentDownloads = 6
    var maxImageBytes = 8 * 1024 * 1024
    /// How long a failed URL isn't retried (scrolling past dead links).
    var failureCooldown: TimeInterval = 10 * 60

    static let diskLimitChoicesMB = [100, 300, 500, 1000]
}

/// Shared image pipeline for channel logos, posters, backdrops and episode
/// thumbnails: memory cache (decoded, cost-bounded) → disk cache (original
/// bytes, size-bounded, expiring) → network (bounded concurrency, duplicate
/// requests coalesced, cancellable, one retry on transient failures).
/// Images are downsampled to the size they're shown at.
final class ArtworkLoader: Sendable {
    static let shared: ArtworkLoader = {
        #if DEBUG
        if LaunchOptions.showcase {
            // Synthetic artwork rendered locally; separate cache directory.
            // Earlier runs' folders are removed so they don't accumulate.
            let temporary = FileManager.default.temporaryDirectory
            let current = "ShowcaseArtwork-\(ProcessInfo.processInfo.processIdentifier)"
            for name in (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []
            where name.hasPrefix("ShowcaseArtwork-") && name != current {
                try? FileManager.default.removeItem(at: temporary.appending(path: name))
            }
            return ArtworkLoader(fetcher: ShowcaseArtworkFetcher(), directory: temporary.appending(path: current))
        }
        #endif
        return ArtworkLoader(enabled: !LaunchOptions.uiTesting)
    }()

    private struct InFlight {
        let task: Task<NSImage?, Never>
        var waiters: Int
    }

    private let fetcher: any ArtworkFetching
    private let disk: ArtworkDiskCache
    private let limiter: AsyncSemaphore
    // NSCache is documented thread-safe; it just isn't annotated Sendable.
    nonisolated(unsafe) private let memory = NSCache<NSString, NSImage>()
    private let inFlight = OSAllocatedUnfairLock(initialState: [String: InFlight]())
    private let failures = OSAllocatedUnfairLock(initialState: [URL: Date]())
    private let stats = OSAllocatedUnfairLock(initialState: ArtworkStats())
    private let configuration: ArtworkCacheConfiguration
    private let isEnabled: Bool

    init(configuration: ArtworkCacheConfiguration = ArtworkCacheConfiguration(),
         fetcher: (any ArtworkFetching)? = nil,
         directory: URL? = nil,
         enabled: Bool = true) {
        self.configuration = configuration
        self.fetcher = fetcher ?? URLSessionArtworkFetcher(maxImageBytes: configuration.maxImageBytes)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        disk = ArtworkDiskCache(directory: directory ?? caches.appending(path: "Artwork", directoryHint: .isDirectory),
                                limit: configuration.diskLimitBytes, expiration: configuration.expiration)
        limiter = AsyncSemaphore(permits: configuration.maxConcurrentDownloads)
        memory.totalCostLimit = configuration.memoryLimitBytes
        isEnabled = enabled
    }

    /// Requested sizes are bucketed so a grid doesn't decode many variants.
    static func bucket(_ maxPixelSize: Int) -> Int {
        for size in [64, 128, 256, 384, 512, 768, 1024, 1600] where maxPixelSize <= size { return size }
        return 2048
    }

    private static func cacheKey(_ url: URL, _ bucket: Int) -> String { "\(bucket)|\(url.absoluteString)" }

    func cachedImage(for url: URL, maxPixelSize: Int) -> NSImage? {
        memory.object(forKey: Self.cacheKey(url, Self.bucket(maxPixelSize)) as NSString)
    }

    var statistics: ArtworkStats { stats.withLock { $0 } }

    /// The image, or nil (missing, broken or cancelled: callers show a placeholder).
    func image(for url: URL, maxPixelSize: Int) async -> NSImage? {
        guard let url = ArtworkURL.validated(url) else { return nil }
        let bucket = Self.bucket(maxPixelSize)
        let key = Self.cacheKey(url, bucket)
        if let cached = memory.object(forKey: key as NSString) {
            stats.withLock { $0.memoryHits += 1 }
            return cached
        }
        guard isEnabled, !Task.isCancelled else { return nil }
        if let failedAt = failures.withLock({ $0[url] }), Date().timeIntervalSince(failedAt) < configuration.failureCooldown {
            return nil
        }

        // Coalesce: one load per (url, size), however many views ask.
        let task: Task<NSImage?, Never> = inFlight.withLock { state in
            if var existing = state[key] {
                existing.waiters += 1
                state[key] = existing
                stats.withLock { $0.coalesced += 1 }
                return existing.task
            }
            let task = Task { await self.load(url, bucket: bucket, key: key) }
            state[key] = InFlight(task: task, waiters: 1)
            return task
        }
        let image = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            // The last interested view going away cancels the download.
            self.inFlight.withLock { state in
                guard var entry = state[key], entry.task == task else { return }
                entry.waiters -= 1
                if entry.waiters <= 0 {
                    entry.task.cancel()
                    state[key] = nil
                } else {
                    state[key] = entry
                }
            }
        }
        inFlight.withLock { state in
            if let entry = state[key], entry.task == task { state[key] = nil }
        }
        return Task.isCancelled ? nil : image
    }

    private func load(_ url: URL, bucket: Int, key: String) async -> NSImage? {
        // 1. Disk.
        if let data = await disk.data(for: url) {
            if let image = Self.thumbnail(from: data, maxPixelSize: bucket) {
                stats.withLock { $0.diskHits += 1 }
                store(image, key: key)
                return image
            }
            await disk.remove(url) // corrupted on disk
        }
        // 2. Network (bounded).
        do { try await limiter.acquire() } catch { return nil }
        defer { limiter.release() }
        var attempt = 0
        while true {
            if Task.isCancelled { return nil }
            do {
                stats.withLock { $0.networkRequests += 1 }
                let (data, status) = try await fetcher.fetch(url)
                guard (200...299).contains(status) else { throw ArtworkError.httpStatus(status) }
                guard data.count <= configuration.maxImageBytes else { throw ArtworkError.tooLarge }
                guard let image = Self.thumbnail(from: data, maxPixelSize: bucket) else {
                    stats.withLock { $0.corrupted += 1 }
                    markFailed(url)
                    return nil
                }
                await disk.store(data, for: url)
                store(image, key: key)
                return image
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled || error is CancellationError { return nil }
                if attempt == 0, Self.isTransient(error) {
                    attempt += 1
                    try? await Task.sleep(for: .milliseconds(400))
                    continue
                }
                markFailed(url)
                return nil
            }
        }
    }

    private func store(_ image: NSImage, key: String) {
        let cost = Int(image.size.width * image.size.height * 4)
        memory.setObject(image, forKey: key as NSString, cost: max(cost, 1))
    }

    private func markFailed(_ url: URL) {
        stats.withLock { $0.failures += 1 }
        failures.withLock { state in
            if state.count > 5_000 { state.removeAll() }
            state[url] = Date()
        }
    }

    static func isTransient(_ error: Error) -> Bool {
        if case ArtworkError.httpStatus(let code)? = error as? ArtworkError { return code >= 500 || code == 429 }
        if case ArtworkError.transient? = error as? ArtworkError { return true }
        if let urlError = error as? URLError {
            return [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost].contains(urlError.code)
        }
        return false
    }

    // MARK: Maintenance (Settings → Storage)

    func clear() async {
        memory.removeAllObjects()
        failures.withLock { $0.removeAll() }
        await disk.removeAll()
    }

    func diskUsage() async -> Int64 { await disk.totalSize() }

    func setDiskLimit(_ bytes: Int64) async { await disk.setLimit(bytes) }

    /// Downsampled decode. Returns nil for data that isn't a complete image.
    nonisolated static func thumbnail(from data: Data, maxPixelSize: Int) -> NSImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceGetStatus(source) == .statusComplete else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              cgImage.width > 0, cgImage.height > 0 else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

struct ArtworkStats: Equatable, Sendable {
    var memoryHits = 0
    var diskHits = 0
    var networkRequests = 0
    var coalesced = 0
    var failures = 0
    var corrupted = 0
}

/// Original image bytes on disk. File names are SHA-256 hashes of the URL,
/// so no URL (or anything embedded in it) appears in the file system.
actor ArtworkDiskCache {
    private let directory: URL
    private var limit: Int64
    private let expiration: TimeInterval
    private var writesSinceTrim = 0

    init(directory: URL, limit: Int64, expiration: TimeInterval) {
        self.directory = directory
        self.limit = limit
        self.expiration = expiration
    }

    nonisolated static func fileName(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func fileURL(_ url: URL) -> URL { directory.appending(path: Self.fileName(for: url)) }

    func data(for url: URL) -> Data? {
        let file = fileURL(url)
        guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey]),
              let modified = values.contentModificationDate else { return nil }
        if Date().timeIntervalSince(modified) > expiration {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return try? Data(contentsOf: file)
    }

    func store(_ data: Data, for url: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(url), options: .atomic)
        writesSinceTrim += 1
        if writesSinceTrim >= 40 {
            writesSinceTrim = 0
            trim()
        }
    }

    func remove(_ url: URL) { try? FileManager.default.removeItem(at: fileURL(url)) }

    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    func setLimit(_ bytes: Int64) {
        limit = bytes
        trim()
    }

    func totalSize() -> Int64 { entries().reduce(0) { $0 + $1.size } }

    private func entries() -> [(url: URL, size: Int64, date: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return [] }
        return files.compactMap { file in
            guard let values = try? file.resourceValues(forKeys: Set(keys)) else { return nil }
            return (file, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast)
        }
    }

    /// Oldest first until under 80 % of the limit.
    func trim() {
        var all = entries()
        var total = all.reduce(0) { $0 + $1.size }
        guard total > limit else { return }
        all.sort { $0.date < $1.date }
        let target = limit * 8 / 10
        for entry in all where total > target {
            try? FileManager.default.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}

/// Plain GETs: no cookies, no stored credentials, no URL cache (the disk
/// cache above is the cache), redirects only to http(s) without userinfo.
final class URLSessionArtworkFetcher: NSObject, ArtworkFetching, URLSessionTaskDelegate {
    private let maxImageBytes: Int
    nonisolated(unsafe) private var session: URLSession!

    init(maxImageBytes: Int) {
        self.maxImageBytes = maxImageBytes
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func fetch(_ url: URL) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ArtworkError.transient }
        if http.expectedContentLength > Int64(maxImageBytes) { throw ArtworkError.tooLarge }
        return (data, http.statusCode)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        ArtworkURL.validated(request.url) == nil ? nil : request
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        // Never answer an authentication prompt from an image host; TLS
        // server trust keeps the system's default evaluation.
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            return (.performDefaultHandling, nil)
        }
        return (.cancelAuthenticationChallenge, nil)
    }
}
