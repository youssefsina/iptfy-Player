import Foundation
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
