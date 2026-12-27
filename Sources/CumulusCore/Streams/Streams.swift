import CumulusView
import Vapor

extension Application.Cumulus {
    /// The app's broadcast streams: send Turbo Streams from a job to every
    /// page subscribed to a stream (ADR 0071).
    ///
    /// Rails analogue: `Turbo::StreamsChannel.broadcast_*_to(stream, …)`.
    ///
    /// ```swift
    /// job.application.cumulus.streams.broadcast(
    ///     to: .exports, .replace("export_\(export.id.hexString)", AdminExportRow(export: export)))
    /// ```
    public var streams: Streams {
        Streams(application: application)
    }

    /// The `app.cumulus.streams` namespace (see ``Application/Cumulus/streams``).
    public struct Streams: Sendable {
        /// The application whose subscribers this namespace reaches.
        public let application: Application

        /// Renders `streams` once, in order, as one message, and queues it
        /// for every subscriber of `stream` in this process. Returns at once.
        /// It never waits on a browser and never fails: no subscriber means
        /// the message is dropped.
        ///
        /// Rails analogue: `Turbo::StreamsChannel.broadcast_replace_to` and
        /// `broadcast_append_to`. Pages subscribe with `<TurboStreamSource>`
        /// and a subscription from ``Broadcasts/subscription(to:on:)``.
        ///
        /// - **In this process only.** The subscribers are this
        ///   `Application`'s open connections. A command run outside `serve`
        ///   (a console, `db seed`) broadcasts to nobody, and during a deploy
        ///   overlap a job finishing on the old server reaches only the old
        ///   server's pages, which miss that update until they reload.
        /// - **No replay.** A page that subscribes after a broadcast misses
        ///   it.
        /// - **The application's render context.** There is no request: the
        ///   templates get asset paths (the production manifest's, as a page
        ///   gets them), and no flash, no form token and no importmap tags.
        ///   A form in broadcast markup therefore has no
        ///   `authenticity_token` field. It still posts through Turbo, which
        ///   sends the page's `<meta name="csrf-token">` as `X-CSRF-Token`;
        ///   such a form with `data-turbo="false"` answers 422.
        /// - **Stream components, not pages.** A template that declares
        ///   `@layout` renders its whole layout inside the `<template>`.
        /// - **A slow page is dropped, not waited for.** Each subscriber holds
        ///   up to 1,000 messages; one that does not fit closes that page's
        ///   connection, and the browser reconnects and misses what came
        ///   between.
        public func broadcast(to stream: StreamName, _ streams: TurboStream...) {
            let context = application.cumulus.assets.broadcastRenderContext()
            var buffer = HTMLBuffer()
            for turboStream in streams {
                turboStream.render(into: &buffer, context: context)
            }
            broker.broadcast(StreamMessage(html: buffer.content), to: stream)
        }

        /// Ends every open stream and refuses new subscribers, which get the
        /// `retry` preamble and an immediate end. Idempotent. Called on
        /// shutdown, after the queue stops (ADR 0071 decision 9).
        package func close() {
            broker.close()
        }

        /// How many subscribers, connections and recordings, are open.
        package var subscriberCount: Int {
            broker.subscriberCount
        }

        /// How often an open connection writes a keepalive comment: 15 s
        /// unless a test sets it. Set it while configuring.
        package var keepaliveInterval: Duration {
            get {
                application.storage[KeepaliveIntervalKey.self] ?? ServerSentEvents.defaultKeepaliveInterval
            }
            nonmutating set { application.storage[KeepaliveIntervalKey.self] = newValue }
        }

        /// Whether the queue closes the streams once it has stopped, so
        /// CumulusCore's own shutdown handler stands down. CumulusQueue sets
        /// it when it installs; nothing else should.
        package var closesAfterQueue: Bool {
            get { application.storage[ClosesAfterQueueKey.self] ?? false }
            nonmutating set { application.storage[ClosesAfterQueueKey.self] = newValue }
        }

        /// Registers `sink` for every broadcast to any of `names`, and
        /// returns its id, or `nil` after ``close()``. `sink` answers whether
        /// it took the message; one that does not is removed and `onEnd`
        /// runs. `onEnd` also runs on ``unsubscribe(_:)`` and ``close()``.
        package func subscribe(
            to names: [StreamName], sink: @escaping @Sendable (StreamMessage) -> Bool,
            onEnd: @escaping @Sendable () -> Void = {}
        ) -> UInt64? {
            broker.subscribe(StreamBroker.Subscriber(names: Set(names), deliver: sink, finish: onEnd))
        }

        /// Removes the subscriber `id`.
        package func unsubscribe(_ id: UInt64) {
            broker.unsubscribe(id)
        }

        /// The application's broker. `routes(_:)` creates it while
        /// configuring; an app that never calls `routes(_:)` (a queue or job
        /// test) gets it on first use.
        var broker: StreamBroker {
            if let broker = application.storage[StreamBrokerKey.self] { return broker }
            // The lazy path. A queue or job test that never ran `routes(_:)`
            // may reach the broker from two tasks at once (a job broadcasting
            // while the test records); without this lock each could create
            // its own broker and one task's subscribers would never hear the
            // other's broadcasts. The check is repeated under the lock so
            // exactly one broker is stored. Storage's own lock guards each
            // read and write, not this check-then-store. Once stored, the
            // broker never changes, so every later call returns from the
            // read above without taking this lock.
            return application.locks.lock(for: StreamBrokerKey.self).withLock {
                if let broker = application.storage[StreamBrokerKey.self] { return broker }
                let broker = StreamBroker()
                application.storage[StreamBrokerKey.self] = broker
                return broker
            }
        }

        /// Creates the broker and installs CumulusCore's shutdown handler,
        /// once per application. Called by `routes(_:)`.
        func installOnce() {
            _ = broker
            guard application.storage[StreamsInstalledKey.self] != true else { return }
            application.storage[StreamsInstalledKey.self] = true
            application.lifecycle.use(StreamsShutdownHandler())
        }
    }
}

private struct StreamBrokerKey: StorageKey, LockKey {
    typealias Value = StreamBroker
}

private struct StreamsInstalledKey: StorageKey {
    typealias Value = Bool
}

private struct KeepaliveIntervalKey: StorageKey {
    typealias Value = Duration
}

private struct ClosesAfterQueueKey: StorageKey {
    typealias Value = Bool
}
