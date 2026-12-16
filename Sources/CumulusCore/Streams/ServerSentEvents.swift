import Vapor

/// The wire of a broadcast stream (ADR 0071 decision 8): a `retry: 2000`
/// preamble, then one server-sent event per message and a `:` comment
/// every keepalive interval, all written by one loop in FIFO order.
enum ServerSentEvents {
    /// How long the browser waits before it reconnects. A named constant,
    /// not a setting.
    static let preamble = "retry: 2000\n\n"

    /// The keepalive: an SSE comment, which `EventSource` ignores.
    static let keepalive = ":\n\n"

    /// How often a connection writes ``keepalive`` unless a test injects
    /// another interval (`app.cumulus.streams.keepaliveInterval`).
    static let defaultKeepaliveInterval: Duration = .seconds(15)

    /// One element of a connection's queue.
    enum Event: Sendable {
        case message(StreamMessage)
        case keepalive

        var bytes: ByteBuffer {
            switch self {
            case .message(let message): message.frame
            case .keepalive: ByteBuffer(string: ServerSentEvents.keepalive)
            }
        }
    }

    /// `html` as one SSE event with no `event:` field, so Turbo's
    /// `StreamObserver` sees a `message`: a `data: ` line per line of
    /// `html`, split on CR LF, CR or LF as the SSE grammar requires, then a
    /// blank line. The browser joins the lines with LF.
    static func frameText(_ html: String) -> String {
        var text = ""
        text.reserveCapacity(html.utf8.count + 16)
        // "\r\n" is one Character in Swift, so it is one separator.
        for line in html.split(
            omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" })
        {
            text += "data: "
            text += line
            text += "\n"
        }
        text += "\n"
        return text
    }

    /// ``frameText(_:)`` as the bytes a connection writes.
    static func frame(_ html: String) -> ByteBuffer {
        ByteBuffer(string: frameText(html))
    }

    /// Subscribes one connection to `names` on `broker` and writes its
    /// stream to `writer` until the stream ends: closed by the broker, ended
    /// for overflowing its buffer, or cut off by a write that fails because
    /// the client went away. Unsubscribes on every ending.
    ///
    /// Never throws: a thrown body would fail the response with `.error`,
    /// which an in-memory request reports as a failure and a real connection
    /// as a quiesce event. Every ending returns, and Vapor writes `.end`.
    static func stream(
        _ names: Set<StreamName>, from broker: StreamBroker, keepalive: Duration,
        to writer: any AsyncBodyStreamWriter
    ) async {
        let (events, continuation) = AsyncStream.makeStream(
            of: Event.self, bufferingPolicy: .bufferingOldest(StreamBroker.subscriberBufferLimit))
        let subscriber = StreamBroker.Subscriber(
            names: names,
            deliver: { message in
                if case .enqueued = continuation.yield(.message(message)) { return true }
                return false
            },
            finish: { continuation.finish() })
        let id = broker.subscribe(subscriber)
        defer { if let id { broker.unsubscribe(id) } }
        await serve(events, continuation: continuation, keepalive: keepalive, to: writer)
    }

    /// Writes the preamble, then every element of `events`, while a child
    /// task yields a keepalive into the same queue every `keepalive`.
    /// Returns when `events` finishes or a write throws.
    static func serve(
        _ events: AsyncStream<Event>, continuation: AsyncStream<Event>.Continuation, keepalive: Duration,
        to writer: any AsyncBodyStreamWriter
    ) async {
        await withDiscardingTaskGroup { group in
            group.addTask {
                while true {
                    do { try await Task.sleep(for: keepalive) } catch { return }
                    if case .terminated = continuation.yield(.keepalive) { return }
                }
            }
            do {
                try await writer.write(.buffer(ByteBuffer(string: preamble)))
                for await event in events {
                    try await writer.write(.buffer(event.bytes))
                }
            } catch {
                // The client is gone (NIO's `ioOnClosedChannel`): end quietly.
            }
            group.cancelAll()
        }
    }
}
