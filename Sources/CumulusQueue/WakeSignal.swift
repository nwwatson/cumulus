import Synchronization

/// Ends the worker's idle wait early (ADR 0040 §7): an enqueue in this
/// process calls ``signal()``, and the worker waits on ``wait()`` beside its
/// poll timer.
///
/// A signal that finds nobody waiting is kept, so a job stored while a claim
/// is in flight is not missed: the next wait returns at once. Any number of
/// kept signals count as one.
///
/// Not an `AsyncStream`: cancelling a task that waits on one finishes the
/// stream for good, and the worker cancels a wait each time its poll timer
/// fires first. Every later wait would return at once and the worker would
/// claim without pause.
final class WakeSignal: Sendable {
    private enum State {
        case idle
        /// Signalled with nobody waiting.
        case signalled
        case waiting(CheckedContinuation<Void, Never>)
    }

    private let state = Mutex(State.idle)

    /// Ends the current wait, or the next one when nobody is waiting.
    func signal() {
        let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
            guard case .waiting(let waiter) = state else {
                state = .signalled
                return nil
            }
            state = .idle
            return waiter
        }
        waiter?.resume()
    }

    /// Returns when signalled, or when the calling task is cancelled. One
    /// caller at a time: the worker has at most one idle wait.
    func wait() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let proceed = state.withLock { state in
                    switch state {
                    case .signalled:
                        state = .idle
                        return true
                    case .idle:
                        // The handler below may already have run and found
                        // nobody waiting.
                        if Task.isCancelled { return true }
                        state = .waiting(continuation)
                        return false
                    case .waiting:
                        preconditionFailure("WakeSignal.wait() called while another wait is in progress")
                    }
                }
                if proceed { continuation.resume() }
            }
        } onCancel: {
            let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
                guard case .waiting(let waiter) = state else { return nil }
                state = .idle
                return waiter
            }
            waiter?.resume()
        }
    }
}
