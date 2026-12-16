import Synchronization
import Vapor

/// One broadcast, rendered once: the HTML a recording reads and the SSE
/// frame a connection writes, both made before any subscriber sees it.
package struct StreamMessage: Sendable {
    /// The rendered `<turbo-stream>` elements, back to back.
    package let html: String

    /// `html` framed as one server-sent event.
    let frame: ByteBuffer

    init(html: String) {
        self.html = html
        self.frame = ServerSentEvents.frame(html)
    }
}

/// The in-process broker behind `app.cumulus.streams` (ADR 0071 decision 2):
/// the open subscribers of one `Application`, by id, with the names each
/// hears. Concrete and internal; there is no adapter protocol.
///
/// Its only stored state is a `Mutex`, so it is `Sendable` without
/// `@unchecked`. Nothing in it awaits: a broadcast hands the message to
/// each subscriber's own buffer under the lock and returns.
final class StreamBroker: Sendable {
    /// How many messages a subscriber may hold before a broadcast that does
    /// not fit closes it (ADR 0071 decision 8). A named constant, not a
    /// setting.
    static let subscriberBufferLimit = 1_000

    /// A subscriber: the names it hears, how to hand it a message (`false`
    /// when it did not take it) and how to end it.
    struct Subscriber: Sendable {
        let names: Set<StreamName>
        let deliver: @Sendable (StreamMessage) -> Bool
        let finish: @Sendable () -> Void
    }

    private struct State {
        var subscribers: [UInt64: Subscriber] = [:]
        var nextID: UInt64 = 0
        var closed = false
    }

    private let state = Mutex(State())

    /// Registers `subscriber` and returns its id; after ``close()``, finishes
    /// it at once and returns `nil`.
    func subscribe(_ subscriber: Subscriber) -> UInt64? {
        let id: UInt64? = state.withLock { state in
            guard !state.closed else { return nil }
            let id = state.nextID
            state.nextID += 1
            state.subscribers[id] = subscriber
            return id
        }
        if id == nil { subscriber.finish() }
        return id
    }

    /// Removes the subscriber `id`, if it is still registered, and finishes
    /// it.
    func unsubscribe(_ id: UInt64) {
        let removed = state.withLock { $0.subscribers.removeValue(forKey: id) }
        removed?.finish()
    }

    /// Hands `message` to every subscriber of `stream`, in one critical
    /// section, so every subscriber sees the stream's messages in the same
    /// order. A subscriber that does not take it is removed and finished.
    func broadcast(_ message: StreamMessage, to stream: StreamName) {
        let dropped: [Subscriber] = state.withLock { state in
            var refused: [UInt64] = []
            for (id, subscriber) in state.subscribers
            where subscriber.names.contains(stream) && !subscriber.deliver(message) {
                refused.append(id)
            }
            return refused.compactMap { state.subscribers.removeValue(forKey: $0) }
        }
        for subscriber in dropped { subscriber.finish() }
    }

    /// Finishes every subscriber and refuses new ones. Idempotent.
    func close() {
        let all: [Subscriber] = state.withLock { state in
            state.closed = true
            defer { state.subscribers = [:] }
            return Array(state.subscribers.values)
        }
        for subscriber in all { subscriber.finish() }
    }

    /// How many subscribers are registered.
    var subscriberCount: Int {
        state.withLock { $0.subscribers.count }
    }
}
