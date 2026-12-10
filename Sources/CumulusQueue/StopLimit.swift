import Synchronization

/// Resumes a continuation at most once; later calls do nothing.
private final class OnceResumer: Sendable {
    private let continuation: Mutex<CheckedContinuation<Bool, Never>?>

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = Mutex(continuation)
    }

    func resume(_ value: Bool) {
        let taken = continuation.withLock { slot in
            defer { slot = nil }
            return slot
        }
        taken?.resume(returning: value)
    }
}

/// Waits for `task`, but no longer than `limit`. Returns whether it finished.
///
/// ``QueueWorker/stop()`` and ``RecurringScheduler/stop()`` use it so a
/// MongoDB call that never returns cannot keep the process from stopping
/// (ADR 0040 §7). Both the timer and the watcher are unstructured: a task
/// group would not return until its stuck child had, and `await task.value`
/// does not return early when its caller is cancelled. The result comes
/// through a continuation resumed once. When the limit wins, the watcher and
/// `task` are left running; neither holds a thread.
package func finished(_ task: Task<Void, Never>, within limit: Duration) async -> Bool {
    await withCheckedContinuation { continuation in
        let once = OnceResumer(continuation)
        let timer = Task {
            do {
                try await Task.sleep(for: limit)
                once.resume(false)
            } catch {}
        }
        Task {
            await task.value
            timer.cancel()
            once.resume(true)
        }
    }
}
