import AppKit
import Foundation
import ImageIO
import os

/// Counting semaphore for async code. `acquire` suspends without blocking a
/// thread and throws `CancellationError` if the waiting task is cancelled.
final class AsyncSemaphore: Sendable {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private struct State {
        var permits: Int
        var waiters: [Waiter] = []
    }

    private let state: OSAllocatedUnfairLock<State>

    init(permits: Int) { state = OSAllocatedUnfairLock(initialState: State(permits: permits)) }

    func acquire() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let cancelled = Task.isCancelled
                let acquired = state.withLock { s -> Bool? in
                    if s.permits > 0 {
                        s.permits -= 1
                        return true
                    }
                    // Cancelled before we could enqueue: onCancel already ran.
                    if cancelled { return nil }
                    s.waiters.append(Waiter(id: id, continuation: continuation))
                    return false
                }
                switch acquired {
                case true?: continuation.resume()
                case nil: continuation.resume(throwing: CancellationError())
                case false?: break
                }
            }
        } onCancel: {
            let waiter = state.withLock { s -> Waiter? in
                guard let index = s.waiters.firstIndex(where: { $0.id == id }) else { return nil }
                return s.waiters.remove(at: index)
            }
            waiter?.continuation.resume(throwing: CancellationError())
        }
        // If cancellation raced with acquiring, we still own the permit and the
        // caller's `defer release()` returns it.
    }

    func release() {
        let next = state.withLock { s -> Waiter? in
            if s.waiters.isEmpty {
                s.permits += 1
                return nil
            }
            return s.waiters.removeFirst()
        }
        next?.continuation.resume()
    }

    var availablePermits: Int { state.withLock { $0.permits } }
}

/// Loads channel logos: memory cache → disk HTTP cache → network, with at
/// most `maxConcurrent` requests in flight, downsampled thumbnails, and a
/// negative cache so dead logo URLs aren't retried while scrolling.
final class LogoImageLoader: Sendable {
    static let shared = LogoImageLoader()

    private let session: URLSession
    private let limiter: AsyncSemaphore
    // NSCache is documented thread-safe; it just isn't annotated Sendable.
    nonisolated(unsafe) private let memory = NSCache<NSURL, NSImage>()
    private let failures = OSAllocatedUnfairLock(initialState: Set<URL>())
    private let maxPixelSize: Int
    private let isEnabled: Bool

    init(maxConcurrent: Int = 6, maxPixelSize: Int = 128, enabled: Bool = !LaunchOptions.uiTesting) {
        let config = URLSessionConfiguration.default
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        config.urlCache = URLCache(
            memoryCapacity: 8 * 1024 * 1024,
            diskCapacity: 200 * 1024 * 1024,
            directory: caches.appendingPathComponent("ChannelLogos", isDirectory: true)
        )
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 15
        config.httpMaximumConnectionsPerHost = 4
        config.httpCookieStorage = nil
        session = URLSession(configuration: config)
        limiter = AsyncSemaphore(permits: maxConcurrent)
        memory.countLimit = 600
        self.maxPixelSize = maxPixelSize
        isEnabled = enabled
    }

    func cachedImage(for url: URL) -> NSImage? { memory.object(forKey: url as NSURL) }

    /// Returns `nil` for unavailable/invalid logos (callers show a placeholder).
    func image(for url: URL) async -> NSImage? {
        if let cached = cachedImage(for: url) { return cached }
        guard isEnabled, !failures.withLock({ $0.contains(url) }) else { return nil }
        do {
            try await limiter.acquire()
        } catch {
            return nil
        }
        defer { limiter.release() }
        if Task.isCancelled { return nil }
        if let cached = cachedImage(for: url) { return cached }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  data.count < 5 * 1024 * 1024,
                  let image = Self.thumbnail(from: data, maxPixelSize: maxPixelSize) else {
                failures.withLock { _ = $0.insert(url) }
                return nil
            }
            memory.setObject(image, forKey: url as NSURL)
            return image
        } catch {
            // Don't blacklist logos whose load was cancelled by scrolling away.
            if !Task.isCancelled, (error as? URLError)?.code != .cancelled {
                failures.withLock { _ = $0.insert(url) }
            }
            return nil
        }
    }

    static func thumbnail(from data: Data, maxPixelSize: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}
