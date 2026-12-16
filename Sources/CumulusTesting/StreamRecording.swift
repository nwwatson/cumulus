import CumulusCore
import Synchronization
import Vapor

extension Application.Cumulus.Streams {
    /// Records every broadcast to any of `names` from now on, in this
    /// application, and returns the recording. A job test runs the job and
    /// reads what it broadcast with ``StreamRecording/received()``.
    ///
    /// Rails analogue: turbo-rails' `capture_turbo_stream_broadcasts` and
    /// `assert_turbo_stream_broadcasts`. It is a subscriber on the same
    /// in-process broker as a page's connection, so it covers rendering and
    /// routing by name, not the HTTP wire (ADR 0071 decision 10):
    ///
    /// ```swift
    /// let exports = app.cumulus.streams.record(.exports)
    /// try await app.cumulus.queue.performEnqueued()
    /// let streams = try exports.received()
    /// #expect(streams.map(\.action) == ["replace", "replace"])
    /// ```
    ///
    /// A recording never falls behind and is never dropped. It stops when
    /// the application shuts down.
    ///
    /// An empty list is a programming error and traps, as it does for
    /// `Broadcasts.subscription(to:on:)`.
    public func record(_ names: StreamName...) -> StreamRecording {
        precondition(!names.isEmpty, "a stream recording needs at least one StreamName")
        let recording = StreamRecording()
        _ = subscribe(to: names, sink: { recording.append($0) })
        return recording
    }
}

/// What ``Application/Cumulus/Streams/record(_:)`` has seen, in order.
public struct StreamRecording: Sendable {
    private let messages = RecordedMessages()

    init() {}

    /// Every broadcast recorded so far, read back as one Turbo Stream body.
    /// Throws when a broadcast is not the markup `TurboStream` writes, which
    /// a test should treat as a failure.
    public func received() throws -> RenderedTurboStreams {
        try RenderedTurboStreams(messages.html.joined())
    }

    /// The recording's sink: keeps `message` and always takes it.
    func append(_ message: StreamMessage) -> Bool {
        messages.append(message.html)
        return true
    }
}

/// The recorded HTML, shared between the broker's sink and the test.
private final class RecordedMessages: Sendable {
    private let recorded = Mutex<[String]>([])

    var html: [String] {
        recorded.withLock { $0 }
    }

    func append(_ html: String) {
        recorded.withLock { $0.append(html) }
    }
}
