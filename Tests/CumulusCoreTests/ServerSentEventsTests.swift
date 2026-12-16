import Synchronization
import Testing
import Vapor

@testable import CumulusCore

// MARK: Support

/// What a closed peer's write throws. On a real socket it is NIO's
/// `ChannelError.ioOnClosedChannel`, which this target cannot name (Vapor
/// does not re-export it); the body treats every write error alike.
private struct ClosedPeer: Error {}

/// An `AsyncBodyStreamWriter` a test drives: it records each buffer
/// written, lets the test wait for a condition on the writes, can hold every
/// write open until released, and can throw on the next write.
private final class ProbeWriter: AsyncBodyStreamWriter {
    private struct Waiter {
        let condition: @Sendable ([String]) -> Bool
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct State {
        var writes: [String] = []
        var holding: Bool
        var held: [CheckedContinuation<Void, Never>] = []
        var failing = false
        var waiters: [Waiter] = []
    }

    private let state: Mutex<State>

    init(holding: Bool = false) {
        state = Mutex(State(holding: holding))
    }

    var writes: [String] { state.withLock { $0.writes } }

    func write(_ result: BodyStreamResult) async throws {
        guard case .buffer(let buffer) = result else { return }
        if state.withLock({ $0.failing }) { throw ClosedPeer() }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let hold = state.withLock { state in
                if state.holding { state.held.append(continuation) }
                return state.holding
            }
            if !hold { continuation.resume() }
        }
        let ready: [CheckedContinuation<Void, Never>] = state.withLock { state in
            state.writes.append(String(buffer: buffer))
            let writes = state.writes
            let (met, waiting) = (
                state.waiters.filter { $0.condition(writes) }, state.waiters.filter { !$0.condition(writes) }
            )
            state.waiters = waiting
            return met.map(\.continuation)
        }
        for continuation in ready { continuation.resume() }
    }

    /// Returns once the writes so far satisfy `condition`.
    func waitUntil(_ condition: @escaping @Sendable ([String]) -> Bool) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let met = state.withLock { state in
                if condition(state.writes) { return true }
                state.waiters.append(Waiter(condition: condition, continuation: continuation))
                return false
            }
            if met { continuation.resume() }
        }
    }

    /// Completes every held write, and every later one at once.
    func release() {
        let held = state.withLock { state in
            state.holding = false
            defer { state.held = [] }
            return state.held
        }
        for continuation in held { continuation.resume() }
    }

    /// Makes every later write throw ``ClosedPeer``.
    func closePeer() {
        state.withLock { $0.failing = true }
    }
}

/// One `<li>` stream, as a broadcast renders it.
private func message(_ text: String) -> StreamMessage {
    StreamMessage(
        html: #"<turbo-stream action="append" target="t"><template>"# + text + "</template></turbo-stream>")
}

/// Starts one connection on `broker` for `names`, writing to `writer`.
private func connect(
    _ names: Set<StreamName>, to broker: StreamBroker, writer: ProbeWriter,
    keepalive: Duration = .seconds(3600)
) -> Task<Void, Never> {
    Task { await ServerSentEvents.stream(names, from: broker, keepalive: keepalive, to: writer) }
}

// MARK: Tests

/// The SSE wire (#440, ADR 0071 decision 8), driven through a test writer:
/// framing, keepalives and how a slow or vanished client ends.
@Suite("Server-sent events")
struct ServerSentEventsTests {
    @Test("HTML with CR, LF and CR LF frames as data: lines the SSE parser rebuilds with LF")
    func sseFramingSplitsLines() throws {
        let html = "<p>a</p>\r\n<p>b</p>\r<p>c</p>\n\n<p>d</p>\n"
        let frame = ServerSentEvents.frameText(html)
        #expect(frame == "data: <p>a</p>\ndata: <p>b</p>\ndata: <p>c</p>\ndata: \ndata: <p>d</p>\ndata: \n\n")
        // No bare CR survives, and the event ends with one blank line.
        #expect(!frame.contains("\r"))
        let events = SSEParse(frame)
        #expect(events.events == ["<p>a</p>\n<p>b</p>\n<p>c</p>\n\n<p>d</p>\n"])
        #expect(ServerSentEvents.frameText("one line") == "data: one line\n\n")
    }

    @Test("a keepalive comment is written every interval")
    func keepaliveIsSent() async {
        let broker = StreamBroker()
        let writer = ProbeWriter()
        let connection = connect([StreamName("k")], to: broker, writer: writer, keepalive: .milliseconds(5))
        await writer.waitUntil { $0.count >= 3 && $0.dropFirst().allSatisfy { $0 == ":\n\n" } }
        #expect(writer.writes.first == "retry: 2000\n\n")
        broker.close()
        await connection.value
        #expect(broker.subscriberCount == 0)
    }

    /// The real-socket half of ADR 0071's named check was probed on
    /// 2026-12-16 with a scratch Vapor 4.122.1 server, on macOS and in
    /// `swift:6.2-noble`: after the client closed its socket, the next
    /// `managedAsyncStream` write threw `ChannelError.ioOnClosedChannel` at
    /// once, whether the server had been writing every 500 ms or idle for
    /// 3 s. So a keepalive finds a vanished client on its first tick. This
    /// test pins what the body does with that failure.
    @Test("a write to a closed peer ends the body without throwing, and unsubscribes it")
    func closedSubscriberUnsubscribes() async {
        let broker = StreamBroker()
        let writer = ProbeWriter()
        let connection = connect(
            [StreamName("gone")], to: broker, writer: writer, keepalive: .milliseconds(5))
        await writer.waitUntil { !$0.isEmpty }
        #expect(broker.subscriberCount == 1)
        writer.closePeer()
        // `stream` is `async`, not `throws`: the failed keepalive write
        // returns, and Vapor ends the response.
        await connection.value
        #expect(broker.subscriberCount == 0)
        // A broadcast after it reaches nobody and does not trap.
        broker.broadcast(message("late"), to: StreamName("gone"))
        #expect(writer.writes == ["retry: 2000\n\n"])
    }

    @Test("a subscriber that never drains is closed at the bound; the other gets every message")
    func slowSubscriberDoesNotBlockBroadcast() async {
        let broker = StreamBroker()
        let slow = ProbeWriter(holding: true)
        let fast = ProbeWriter()
        let name = StreamName("busy")
        let slowConnection = connect([name], to: broker, writer: slow)
        let fastConnection = connect([name], to: broker, writer: fast)
        await fast.waitUntil { !$0.isEmpty }
        // The slow connection is stuck in its preamble write; wait until it
        // has subscribed too.
        while broker.subscriberCount < 2 { await Task.yield() }

        let limit = StreamBroker.subscriberBufferLimit
        // Broadcast in halves, letting the fast subscriber drain between
        // them, so only the slow one fills its buffer. `broadcast` is
        // neither async nor throwing: each call returns without waiting.
        for i in 0..<(limit / 2) { broker.broadcast(message("\(i)"), to: name) }
        await fast.waitUntil { $0.count == 1 + limit / 2 }
        for i in (limit / 2)..<limit { broker.broadcast(message("\(i)"), to: name) }
        await fast.waitUntil { $0.count == 1 + limit }
        #expect(broker.subscriberCount == 2, "the slow buffer holds exactly the limit")
        broker.broadcast(message("\(limit)"), to: name)
        #expect(broker.subscriberCount == 1, "the message past the limit closes the slow subscriber")
        for i in (limit + 1)..<(limit + 10) { broker.broadcast(message("\(i)"), to: name) }
        await fast.waitUntil { $0.count == 1 + limit + 10 }
        let received = fast.writes.dropFirst().map { SSEParse($0).events.first ?? "" }
        #expect(received == (0..<(limit + 10)).map { message("\($0)").html })

        // Let the slow write finish so its task ends: it drains what it
        // buffered, then its finished stream ends it.
        slow.release()
        await slowConnection.value
        #expect(slow.writes.count == 1 + limit)
        broker.close()
        await fastConnection.value
        #expect(broker.subscriberCount == 0)
    }
}
