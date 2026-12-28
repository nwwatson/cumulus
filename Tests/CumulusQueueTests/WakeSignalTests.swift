import Synchronization
import Testing

@testable import CumulusQueue

// The signal that ends the worker's idle wait (ADR 0040 §7). No clock: each
// case proves a wait returned by awaiting it, and that one is still waiting
// by a flag it would have set.

@Suite("Wake signal")
struct WakeSignalTests {
    @Test("a signal with nobody waiting ends the next wait, and only that one")
    func signalIsKept() async {
        let signal = WakeSignal()
        signal.signal()
        signal.signal()
        await signal.wait()

        let returned = Mutex(false)
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await signal.wait()
                returned.withLock { $0 = true }
            }
            for _ in 0..<100 { await Task.yield() }
            #expect(!returned.withLock { $0 })
            signal.signal()
        }
        #expect(returned.withLock { $0 })
    }

    @Test("cancelling a wait ends it, and the signal still works afterwards")
    func cancelledWaitLeavesTheSignalUsable() async {
        let signal = WakeSignal()
        for _ in 0..<100 {
            let wait = Task { await signal.wait() }
            wait.cancel()
            await wait.value
        }

        let returned = Mutex(false)
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await signal.wait()
                returned.withLock { $0 = true }
            }
            for _ in 0..<100 { await Task.yield() }
            #expect(!returned.withLock { $0 })
            signal.signal()
        }
        #expect(returned.withLock { $0 })
    }
}
