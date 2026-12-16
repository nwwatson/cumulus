# Issue #440: Core/View: Turbo Stream broadcasts over server-sent events (per ADR 0071)

## Understanding

Implement ADR 0071 (`docs/adr/0071-turbo-stream-broadcasts-over-sse.md`,
accepted 2026-12-15) in the framework. Read that ADR in full before
starting: it is the specification, and it overrides the issue body
wherever the two disagree. The issue's last section ("Changes from the
accepted M5 ADRs") says the same.

What ships:

- A job (or anything holding the `Application`) calls
  `app.cumulus.streams.broadcast(to: .exports, .replace(…), …)`. The call
  is neither `async` nor `throws`.
- A page subscribes with `<TurboStreamSource subscription={ updates } />`,
  where the controller made `updates` with
  `Routes.adminStreams.subscription(to: .exports, on: req)`.
- `Broadcasts("streams", in: admin)` is a route value. Its `GET` runs the
  group's before filters, verifies the signed name list in `?s=`, and
  answers a `text/event-stream` that carries each broadcast as one SSE
  event.
- The broker is in-process, bounded per subscriber (1,000 messages), with
  a 15 s keepalive comment, and it closes every stream on shutdown after
  the queue stops.
- `TurboStream.append(_:text:)` sends escaped text. There is no raw-HTML
  path.
- CumulusTesting gets `streams.record(_:)` and `StreamRecording.received()`.
- The fixture app carries one broadcast stream end to end.

Issue criteria the ADR changed (plan against the right-hand column):

| Issue body | ADR 0071 |
|---|---|
| absolute `ws://`/`wss://` URL from `baseURL` | relative path with a signed token (decision 6) |
| `foreignOriginRefused` | dropped (decision 1) |
| client frames ignored, maximum frame size | dropped (decision 1) |
| `broadcastCrossesProcesses` | `broadcastStaysInProcess` (decision 2) |
| keepalive pings | SSE comment every 15 s (decision 8) |
| reconnect: three options | `EventSource`'s own; `retry: 2000` (decisions 1, 8) |
| `try await context.application.broadcasts.send(…)` | `app.cumulus.streams.broadcast(to:_:)`, no `try await` (decision 4) |
| `<TurboStreamSource stream={…}/>`, `BroadcastStream` enum, `StreamSocket()` | `subscription=`, `StreamName` struct, `Broadcasts` (the surface) |
| "no flash, no form token" | also no importmap tags (decision 3) |
| test list | the 16 names in the ADR, plus the Linux closed-peer check |

Facts probed while planning (2026-12-16, a scratch Vapor 4.122.1 package,
macOS Swift 6.4.4 and a `swift:6.2-noble` container, 6.2.4, on its native
filesystem). The implementer does not need to repeat them, but the PR
should cite them:

1. **The ADR's named check holds on both platforms.** With
   `Response.Body(managedAsyncStream:)` served over a real socket, the
   first `writer.write(.buffer(…))` after the client closed its socket
   throws `ChannelError.ioOnClosedChannel` ("I/O on closed channel")
   at once. This held when the server was writing every 500 ms and when
   it had been idle for 3 s after the close. So a keepalive finds a
   vanished client on its first tick.
2. **An open stream costs shutdown 10 s.** With one client still
   connected, `asyncShutdown()` took 10.00 s on both platforms and logged
   `Could not stop HTTP server: Abort.500: Server stop took too long.`
   The body kept writing successfully during the wait. Decision 9 is
   therefore load-bearing.
3. **Decision 10's in-memory method works.** A `GET` started in a child
   task with `app.testing()`, a subscriber registered inside the body
   closure, a `Task.yield()` poll on the subscriber count, two messages,
   then finishing the `AsyncStream`: the tester returned status 200, the
   headers and the whole body on both platforms.
4. **A body closure that throws fails the in-memory request.**
   `managedAsyncStream` turns a throw into `.error`, and the tester's
   `test()` then throws the same error. On a real socket `.error` fires a
   quiesce event. So the SSE body must *return* in every ending (close,
   overflow, failed write), never throw.

Two things the ADR leaves open that this plan settles inside the ADR's
own words (see ADR Coverage for what is not settled):

- **Shutdown order needs more than "QueueBootHandler calls close last".**
  Vapor runs lifecycle handlers in reverse registration order. Core's
  own handler (for an app with no queue) would run *before* the queue's
  when it was registered later, and close the streams early. This plan
  adds a `package` flag the queue sets, so Core's handler stands down
  when a queue is installed. Order of registration then does not matter.
- **`shutdownClosesStreamsAfterQueue` is two test cases.** An app cannot
  answer a request after `asyncShutdown()`, so the "subscribe after close
  gets `retry` and an end" half is its own case against
  `streams.close()`.

## Milestone

M5 (epic #22, ledger `docs/issues/m5/README.md`). The Prose need: four
admin broadcasts sent from jobs, ported by #470 (exports, the first
consumer), #458 (membership tiers), #466 (AI chat) and #467 (AI image).
ADR 0071's "Pulling need" table lists the Prose files.

## ADR Coverage

ADR 0071 covers every app-developer-facing name this issue adds:
`StreamName`, `Broadcasts` and `subscription(to:on:)`,
`StreamSubscription`, `TurboStreamSource`,
`Application.Cumulus.streams` / `Streams.broadcast(to:_:)`,
`TurboStream.append(_:text:)`, and CumulusTesting's
`Streams.record(_:)` and `StreamRecording.received()`. ADR 0041 covers
the signed token and ADR 0063 the `TurboStream` values and
`RenderedTurboStreams`.

Gaps. None of these needs `/design-api` in my judgement, but each is a
place where the build needs a choice the ADR did not write down. Do not
widen any of them; record each in the PR body.

1. **The route-table row.** `RouteEntry.controller` is a non-optional
   `String` and `cumulus routes` prints it. `Broadcasts` has no
   controller, and the ADR does not say what the row shows. Plan:
   `controller: "Broadcasts"`, `action: nil`, `parameter: nil`, and one
   sentence added to `RouteEntry.controller`'s doc comment. No new public
   member.
2. **`in:` is required.** The ADR spells
   `init(_ path: String, in: Namespace)`. Every other route value takes
   `in namespace: Namespace? = nil`. Plan: implement exactly the ADR's
   required parameter. The fixture declares a `Namespace` for it. If a
   port needs a root-level stream route, that is a follow-up.
3. **`Streams` type shape.** The ADR shows `public var streams: Streams`
   and an `extension Application.Cumulus.Streams`. Plan: a public struct
   nested in `Application.Cumulus`, holding `public let application`,
   as `Application.Assets` and `Application.Cumulus.Secrets` do.
4. **`StreamRecording`.** The ADR names `received()` and that it returns
   `RenderedTurboStreams`; the sample calls it with `try`. Plan:
   `public struct StreamRecording: Sendable` with
   `public func received() throws -> RenderedTurboStreams`, and nothing
   else public. It adds one name to CumulusTesting's pinned public list.
5. **Whether `StreamName` exposes its string.** The ADR lists only
   `init(_:)`, `Hashable`, `Sendable`. Plan: the stored name is
   `package`, not public.
6. **Shutdown mechanism.** The ADR says "the mechanism is #440's". The
   plan's mechanism is `package`-only (see Order of Operations step 6),
   so it adds no app-facing API.

If the implementer finds a build need beyond these six, stop and file it
rather than add a public name.

## Files to Touch

CumulusView (do **not** touch `Sources/CumulusView/Sanitizer/`; another
session owns it):

- `Sources/CumulusView/TurboStream.swift` — add
  `public static func append(_ target: String, text: String) -> TurboStream`.
  Implement it with a private `Template` struct whose `render` is
  `buffer.text(text)`, so `render(into:context:)` and the `Action` enum
  do not change. Update the type's doc comment: broadcasts are a second
  consumer, and there is no raw-HTML factory.
- `Sources/CumulusView/StreamSubscription.swift` (new) —
  `public struct StreamSubscription: Sendable` holding the relative URL
  (path plus `?s=<token>`), with a `package init(path: String)`. No
  public init.
- `Sources/CumulusView/TurboStreamSource.swift` (new) —
  `public struct TurboStreamSource: Template` with
  `public init(subscription: StreamSubscription)`. It writes
  `<turbo-stream-source src="…"></turbo-stream-source>` with the value
  through `buffer.escaped`. Hand-written Swift: CumulusView has no
  template plugin. A compiled template reaches it as
  `TurboStreamSource(subscription: updates).render(into:context:)`,
  which is what the compiler already emits for a component tag
  (`Tests/CumulusTemplatesTests/Goldens/component-call/expected.swift`).
  No compiler change.

CumulusCore (new directory `Sources/CumulusCore/Streams/`):

- `Sources/CumulusCore/Streams/StreamName.swift` (new) —
  `public struct StreamName: Hashable, Sendable`, `public init(_ name: String)`
  with a `precondition` on an empty name. Doc comment shows the
  `extension StreamName { static let … }` idiom and the Rails analogue.
- `Sources/CumulusCore/Streams/Streams.swift` (new) —
  `Application.Cumulus.streams`, `Streams.broadcast(to:_:)`, and the
  `package` surface: `close()`, `subscriberCount`,
  `keepaliveInterval` (get/set), `closesAfterQueue` (get/set), and
  `subscribe(to:sink:)` / `unsubscribe(_:)` for CumulusTesting. The doc
  comment on `broadcast` must state: in-process only (a command outside
  `serve` broadcasts to nobody; a deploy overlap can miss an update); no
  replay; forms in broadcast markup carry no token field and post
  through Turbo's `X-CSRF-Token` header, so `data-turbo="false"` on such
  a form answers 422; no importmap tags; streamed components must not
  declare `@layout`.
- `Sources/CumulusCore/Streams/StreamBroker.swift` (new) — the internal
  concrete broker: a `final class … : Sendable` whose only stored state
  is a `Mutex` (from `Synchronization`, as `MessageKeys` uses). No
  `@unchecked Sendable`, no protocol, no adapter. It holds subscribers by
  id with their name sets, the closed flag, and the named constant
  `subscriberBufferLimit = 1_000`.
- `Sources/CumulusCore/Streams/ServerSentEvents.swift` (new) — the wire:
  the pure framing function (HTML to `data:` lines, split on CR LF, CR
  and LF, then a blank line), the `retry: 2000` preamble, the `:`
  keepalive comment, and the body loop, written against
  `any AsyncBodyStreamWriter` so tests can drive it with their own
  writer.
- `Sources/CumulusCore/Streams/Broadcasts.swift` (new) —
  `public struct Broadcasts: RouteContent`,
  `public init(_ path: String, in namespace: Namespace, file:line:)`,
  `public func subscription(to names: StreamName..., on request: Request) throws -> StreamSubscription`
  and the `[StreamName]` overload, `collect(into:)`, and the subscribe
  handler.
- `Sources/CumulusCore/Streams/StreamSubscriptionToken.swift` (new) —
  the internal `SignedMessage`: `purpose = "cumulus turbo stream"`,
  `lifetime = .seconds(86_400)`, payload the list of names.
- `Sources/CumulusCore/Streams/StreamsShutdownHandler.swift` (new) — the
  `LifecycleHandler` for an app with no queue, with both `shutdownAsync`
  and the sync `shutdown` (the protocol's default `shutdownAsync`
  forwards to the sync one, as `QueueBootHandler` notes).
- `Sources/CumulusCore/Assets/Application+Assets.swift` — add the
  internal `broadcastRenderContext() -> RenderContext` beside
  `renderContext(for:)`: `state?.paths` or empty, and nothing else. It
  must not throw and must not scan the load path.
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — in `routes(_:)`,
  install the broker and Core's shutdown handler once (next to
  `installBaseURLBootHandler()`), so both exist before any request or
  job runs.
- `Sources/CumulusCore/Routing/RouteDefinition.swift` — add `Broadcasts`
  to the list in `RouteContent`'s doc comment.
- `Sources/CumulusCore/Routing/RouteEntry.swift` — one sentence on
  `controller` for the `Broadcasts` row (gap 1).
- `Sources/CumulusCore/Cumulus.swift` — add `app.cumulus.streams, ADR
  0071` to the namespace's doc-comment list.

CumulusQueue:

- `Sources/CumulusQueue/JobQueue.swift` — `installOnce()` sets
  `application.cumulus.streams.closesAfterQueue = true`.
- `Sources/CumulusQueue/QueueBootHandler.swift` — `shutdownAsync` calls
  `application.cumulus.streams.close()` after `worker?.stop()`; the sync
  `shutdown` calls it after the two cancels. Update the doc comment's
  budget paragraph: closing is immediate, the 22 s worst case stands.

CumulusTesting:

- `Sources/CumulusTesting/StreamRecording.swift` (new) —
  `extension Application.Cumulus.Streams { public func record(_ names: StreamName...) -> StreamRecording }`
  and `StreamRecording.received()`. It stays free of `Testing` and
  `VaporTesting`, like the rest of the target.

Fixture app:

- `Package.swift` — add `"CumulusQueue"` to the `CumulusFixtures` and
  `CumulusFixturesTests` dependencies (the fixture gains a job). An
  existing package target, so no ADR. Update the target comment.
- `Sources/CumulusFixtures/Jobs/RefreshReminderJob.swift` (new) — a job
  holding a reminder id that loads the reminder and broadcasts
  `.replace("reminder_form", ReminderForm(…))` to `.reminders`.
- `Sources/CumulusFixtures/Streams/StreamName+Fixtures.swift` (new) —
  `extension StreamName { static let reminders = StreamName("reminders") }`.
- `Sources/CumulusFixtures/Routes.swift` — a `Namespace` and
  `static let streams = Broadcasts("streams", in: …)`, listed inside the
  existing `Group(before: StartFormToken())`.
- `Sources/CumulusFixtures/Controllers/RemindersController.swift` —
  `edit` signs a subscription and passes it to the page.
- `Sources/CumulusFixtures/views/reminders/edit.html` — a new
  `updates: StreamSubscription` prop and
  `<TurboStreamSource subscription={ updates } />`.
- `Sources/CumulusFixtures/CumulusFixtures.swift` — register the job
  (`app.cumulus.queue.jobs = [RefreshReminderJob.self]`).
- `Sources/CumulusFixtures/README.md` — inventory: the job, the stream
  name, the sixth route, the page's new prop.

Tests:

- `Tests/CumulusViewTests/TurboStreamTests.swift` — `textChunkIsEscaped`
  and the `TurboStreamSource` markup case.
- `Tests/CumulusCoreTests/BroadcastsTests.swift` (new) — the route,
  token and broker cases (list under Test Strategy).
- `Tests/CumulusCoreTests/ServerSentEventsTests.swift` (new) — framing,
  keepalive, slow and closed subscribers, driven through a test
  `AsyncBodyStreamWriter`.
- `Tests/CumulusQueueTests/QueueBroadcastTests.swift` (new) —
  `shutdownClosesStreamsAfterQueue`, `broadcastStaysInProcess`,
  `recordingReadsJobBroadcasts` (Mongo-gated).
- `Tests/CumulusFixturesTests/FixtureBroadcastTests.swift` (new) — the
  fixture stream end to end and `broadcastFormPostsWithHeaderToken`.
- `Tests/CumulusFixturesTests/FixtureAppTests.swift` — the route-table
  pin goes from five rows to six.
- `Tests/CumulusFixturesTests/ReminderFormRoundTripTests.swift` — its
  `RemindersEdit(…)` call (line 34) gains the new prop.
- `Tests/CumulusDataTests/PublicTypeNameTests.swift` — add
  `StreamRecording` to both literal CumulusTesting lists (lines 246 and
  296).

Docs:

- `Sources/cumulus/AppTemplate/vendor/README.md` — a section recording
  that the framework relies on `<turbo-stream-source>`'s `EventSource`
  path in Turbo 8.0.23 (any `src` not starting `ws:`/`wss:`;
  `StreamObserver` renders `message` events' string data), so a Turbo
  upgrade re-checks it. This is a generator-template file.
- `docs/issues/m5/README.md` — tick line 452 (`- [ ] #440 …`) and change
  the titles on lines 331 and 452 from "over WebSocket" to "over
  server-sent events".
- `docs/adr/0063-turbo-stream-responses.md` — only if absent: an
  appended italic pointer note under decision 8 (`*(ADR 0071: the
  broadcast channel is SSE; #440.)*`). Check `git log` on the file
  first; the ADR 0071 PR may have added it. Change nothing else in any
  accepted ADR.
- `.claude/skills/cumulus-conventions/SKILL.md` — add the broadcast
  idiom where the Turbo Stream response idiom is described.

## Order of Operations

0. `git fetch origin && git rebase origin/master`. Confirm
   `docs/adr/0071-…` is present and that
   `grep -rn "StreamName\|TurboStreamSource" Sources` is empty.

1. **CumulusView.** Add `append(_:text:)`, `StreamSubscription`,
   `TurboStreamSource`, with their tests. Verify:
   `swift test --filter CumulusViewTests`.

2. **`StreamName` and the broker.** The broker's contract:
   - `subscribe(to names: [StreamName], sink:)` returns an id. A sink is
     a `@Sendable` closure that takes a message and answers whether it
     was accepted. The SSE subscriber's sink is
     `continuation.yield(…)` on an
     `AsyncStream` made with `.bufferingOldest(1_000)`; anything but
     `.enqueued` is "not accepted". A recording's sink appends to its own
     `Mutex`-held array and always accepts.
   - `broadcast` renders every `TurboStream`, in order, into one
     `HTMLBuffer` with `assets.broadcastRenderContext()`, **outside** the
     lock. It then takes the lock once, hands the message to each
     subscriber whose names contain the stream, and removes and finishes
     any that did not accept. Nothing in it awaits.
   - `close()` sets the closed flag, finishes every subscriber and
     empties the table. It is idempotent. After it, `subscribe` hands
     back an already-finished stream and registers nothing.
   - `subscriberCount` is the table's size.
   - A message carries the rendered HTML (for recordings) and its SSE
     frame, both made once per broadcast.

   The broker lives in `application.storage`. Create it in `routes(_:)`
   (step 5) so a served app never creates it lazily. For an app that
   never calls `routes(_:)` (queue tests, a job test with `record`), the
   `streams` accessor creates it on first use under
   `application.locks.lock(for:)`, Vapor's idiom for lazy storage.
   Verify with broker-level tests: `broadcastReachesOnlyItsStream`,
   `oneConnectionHearsSeveralNames`, `broadcastOrderIsPreserved`.

3. **`broadcastRenderContext()`.** Verify with
   `broadcastContextHasNoTokenOrImportmap`.

4. **The SSE body.** One function, roughly
   `serve(_ events: AsyncStream<Event>, keepalive: Duration, to writer: any AsyncBodyStreamWriter) async`:
   - write `retry: 2000` and a blank line;
   - run one child task that yields a keepalive element into the same
     subscriber stream every `keepalive`, so a single loop does all the
     writing and order stays FIFO;
   - for each element write one buffer (a frame or `:` plus a blank
     line);
   - **return** when the stream finishes or a write throws; cancel the
     timer and unsubscribe in a `defer`. Never rethrow (probe fact 4).

   `keepaliveInterval` defaults to 15 s and is a `package` setting in
   storage, as the queue's `timings` are. Verify with
   `ServerSentEventsTests`.

5. **`Broadcasts`, the token and the handler.**
   - `collect(into:)` appends one `PendingRoute`: `GET`, the namespace's
     segments plus the path's, `expectedPlaceholders: 0`,
     `controller: "Broadcasts"`, `action: nil`, the registrar's filters,
     and a handler built with `RouteHandler.collection(filters:action:)`
     so filters run exactly as for `Get`.
   - The action reads `s` from the query, verifies it with
     `secrets.verify(_:as:)`, and throws `Abort(.forbidden)` when that is
     `nil` or the list is empty. Only then does it build the response:
     status 200, `Content-Type: text/event-stream`,
     `Cache-Control: no-cache`, `X-Accel-Buffering: no`, and
     `Response.Body(managedAsyncStream:)` running step 4. Set the three
     headers as literal strings.
   - **Subscribe inside the body closure**, not in the handler, so a
     response whose body never starts leaves no subscriber behind.
   - `subscription(to:on:)` signs the names with
     `request.application.cumulus.secrets` and returns
     `StreamSubscription(path: "<route path>?s=<token>")`. The token
     alphabet needs no percent-encoding (ADR 0041). It `throws` what
     `sign` throws (`SecretsError.notConfigured`). An empty name list is
     a programming error: `precondition`.
   - `routes(_:)` installs the broker and `StreamsShutdownHandler` once,
     guarded by a storage flag.

   Verify with `streamSourceRendersSignedPath`,
   `tamperedStreamNameRefused`, `streamRouteRunsFilters`, and the route
   table row.

6. **Shutdown order.**
   - `StreamsShutdownHandler.shutdownAsync` (and `shutdown`) call
     `streams.close()` unless `streams.closesAfterQueue` is true.
   - `JobQueue.installOnce()` sets `closesAfterQueue = true`.
   - `QueueBootHandler.shutdownAsync` calls `streams.close()` last, after
     the scheduler and worker have stopped. The sync `shutdown` does the
     same after its cancels.

   The result is "queue stops, streams close, Vapor stops HTTP" whichever
   of `queue.jobs` and `routes(_:)` the app sets first. Verify with
   `shutdownClosesStreamsAfterQueue` in both configure orders.

7. **CumulusTesting.** `record(_:)` subscribes a recording sink.
   `received()` joins the recorded HTML and parses it with
   `RenderedTurboStreams`. Add the name to `PublicTypeNameTests`. Verify
   with `recordingReadsJobBroadcasts`.

8. **Fixture app** and its tests, README and the two edited pins.

9. **Docs:** `vendor/README.md`, the ledger tick and retitle, the ADR
   0063 pointer note if absent, SKILL.md.

10. **Gates.**
    - `swift format lint`, `swift build`, `swift test`, then `bin/check`.
    - `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`,
      because `vendor/README.md` is under `AppTemplate`.
    - The whole suite in a `swift:6.2-noble` container on its native
      filesystem (`git archive` into the container, not a bind-mounted
      build directory). Build the whole test tree under a timeout: Swift
      6.2.4 can hang on `some`-over-private-type actions passed to route
      values (#194, #208).
    - By hand: generate a scratch app with `cumulus new --path`, add a
      stream route and a page, open it in a browser, restart the server,
      and see the page reconnect and receive. The fixture app is a
      library and cannot be served. If no browser is available, say so in
      the PR and record a `curl -N` session showing `retry: 2000`, an
      event and the keepalive instead; do not claim the browser check.
    - PR body: `bin/check` result, the container run, the probe facts
      above, the six ADR Coverage choices, and the hand check.
    - `gh issue edit 440 --title "Core/View: Turbo Stream broadcasts over server-sent events"`
      if the title still says WebSocket.

## Test Strategy

Swift Testing throughout. No mocked driver; Mongo cases use the scratch
database helpers and skip cleanly when Mongo is absent. All 16 ADR names
appear below, each as a test function of that name.

`Tests/CumulusViewTests/TurboStreamTests.swift`:

- `textChunkIsEscaped` — `.append("x", text: "<img src=x onerror=alert(1)>")`
  renders `&lt;img…` inside `<template>`. Also assert that
  `RenderedTurboStreams` cannot see a tag in it.
- a `TurboStreamSource` case: the exact markup, with a path holding `&`
  and `"` written escaped.

`Tests/CumulusCoreTests/BroadcastsTests.swift` (`@testable import
CumulusCore`; private or distinctly named stub types, concrete return
types only):

- `streamSourceRendersSignedPath` — the rendered `src` is the route's
  path plus `?s=`, and the token verifies as the internal message with
  the names given.
- `tamperedStreamNameRefused` — parameterised: a changed byte, a
  truncated token, an expired one (sign with `now:` a day and a second
  back), one signed by another `SignedMessage` type, and no `s` at all.
  Each answers 403 and `subscriberCount` stays 0.
- `streamRouteRunsFilters` — a group filter that throws stops the
  request with its own answer; `subscriberCount` stays 0.
- `broadcastReachesOnlyItsStream` — two in-memory subscribers on two
  names; each body parses, through the SSE parse helper and
  `RenderedTurboStreams`, to its own stream only.
- `oneConnectionHearsSeveralNames`.
- `broadcastOrderIsPreserved` — many broadcasts from a task group to one
  name with two subscribers; both received lists are equal, and each
  task's own broadcasts are in the order it made them.
- `broadcastContextHasNoTokenOrImportmap` — importmap configured and a
  production manifest loaded (follow `AssetsTests` for booting in
  production); a stub template writes `csrfTokenField`, `importmapTags`
  and `assetPath("a.css")`; the first two are empty and the path is the
  digested one.
- `subscribeAfterCloseGetsRetryAndEnd` — the second half of the ADR's
  `shutdownClosesStreamsAfterQueue`: after `streams.close()` a valid
  `GET` answers 200 with exactly the `retry: 2000` preamble and ends;
  also, an app with no queue ends an open subscriber on
  `asyncShutdown()`.
- a route-table case: the row's method, path, `controller`, filters.

The in-memory wire method (probe fact 3): start the `GET` in a child
task, poll `subscriberCount` with `await Task.yield()` until it is 1,
broadcast, `close()`, then read the body. No port, no sleep. Put the
poll and a small SSE parser (events from `data:` lines, comments
separately) in the test file as helpers.

`Tests/CumulusCoreTests/ServerSentEventsTests.swift` — these drive the
body function with a test `AsyncBodyStreamWriter` that signals each
write, can hold a write open and can throw:

- `sseFramingSplitsLines` — HTML with CR, LF and CR LF, an empty line
  and a trailing newline frames to valid `data:` lines; the parser
  rebuilds it with LF.
- `keepaliveIsSent` — interval injected at a few milliseconds; the test
  awaits the writer's signal for a `:` comment. No sleep.
- `closedSubscriberUnsubscribes` — a writer that throws
  `ChannelError.ioOnClosedChannel` on the next write: the body returns,
  does not throw, and `subscriberCount` returns to 0. A second case ends
  an in-memory request normally and sees the same count. This test's
  comment records the probe: the real-socket behaviour was observed on
  macOS and in `swift:6.2-noble` on 2026-12-16 (probe fact 1). See Risks
  for the optional real-socket case.
- `slowSubscriberDoesNotBlockBroadcast` — one subscriber whose writer
  never completes a write, one that drains. Broadcast more than 1,000
  messages: every `broadcast` call returns without awaiting, the slow
  subscriber is removed at the bound, and the other receives every
  message. Release the held write at the end so no task leaks.

`Tests/CumulusQueueTests/QueueBroadcastTests.swift` (Mongo-gated):

- `shutdownClosesStreamsAfterQueue` — `withServingApps`, one job that
  waits on a signal and then broadcasts; a sink subscribed through the
  broker. Start the job, begin `asyncShutdown()`, release the job inside
  the grace. The sink saw the message, then the end. Run it in both
  configure orders (routes before jobs, jobs before routes). Without
  step 6's flag the second order fails, which is the mutant this test
  exists to kill.
- `broadcastStaysInProcess` — two `Application`s on one scratch
  database; a broadcast on A reaches A's recording and not B's.
- `recordingReadsJobBroadcasts` — `record`, enqueue, `performEnqueued`,
  `received()`.

`Tests/CumulusFixturesTests/FixtureBroadcastTests.swift`:

- the fixture end to end: `GET` the edit page with `TestBrowser`, read
  the `turbo-stream-source` `src`, subscribe to it in memory, run
  `RefreshReminderJob`, close, and parse the event. Mongo-gated, since
  the job loads a reminder.
- `broadcastFormPostsWithHeaderToken` — the broadcast `ReminderForm` has
  no `authenticity_token` field. Sending its action with the page's
  token in `X-CSRF-Token` and no field passes the check; without the
  header it is 422.

Existing tests that change, and why none is a regression:

- `FixtureAppTests.theRouteTableIsTheFixturesFiveRoutes` — a sixth row
  for the stream route; rename the test.
- `ReminderFormRoundTripTests` — the page has one more prop.
- `PublicTypeNameTests` — one more CumulusTesting name.
- Any fixture test that pins the model or index list may see
  `cumulus_jobs` once the fixture registers a job (see Risks).

No template-compiler behaviour changes, so no golden changes. No
generator output changes beyond a README, so the generate-then-build
tests run unchanged.

## Non-Goals

- WebSocket, Action Cable, an `Origin` check, client frames.
- Cross-process delivery, a broker protocol or adapter, Mongo change
  streams, a capped collection, polling.
- Replay, `id:` fields, `Last-Event-ID`.
- A raw-HTML factory, a `SafeHTML` overload, or making
  `TurboStream.render` public.
- Actions beyond `append` and `replace`; `refresh`; morphing.
- Coalescing chunks, or a setting for the buffer size, the retry delay
  or the token lifetime. They are named constants.
- Any new member on `RenderContext`.
- Binding the token to the session.
- An optional `in:` on `Broadcasts`, or a public string on `StreamName`.
- Porting any Prose stream (#458, #466, #467, #470) or touching
  prose-swift.
- Changing the `cumulus new` template beyond `vendor/README.md`: no
  stream route, page or job in generated apps.
- Anything under `Sources/CumulusView/Sanitizer/`.
- #477's proxy checks (buffering, HTTP/2). They are named there.
- Editing accepted ADRs beyond the one pointer note.

## Risks

- **Shutdown order is easy to get subtly wrong.** See step 6. The test
  must run both configure orders.
- **Throwing from the body.** A rethrown write error becomes `.error`,
  fails in-memory requests and fires a quiesce event on a real
  connection. Every ending returns.
- **A stalled client.** A write that never completes keeps its request
  in flight until Vapor's 10 s timeout even after `close()`. The ADR
  accepts this. Do not add a write timeout.
- **Leaked tasks in tests.** A held write or an un-shut-down app crashes
  or hangs the test process. Release every held writer and use the
  existing `withApp` / `withServingApps` cleanup.
- **The closed-peer check in the gate.** A real-socket test needs a
  bound port and a raw client. The plan pins the behaviour at the writer
  seam and records the probe. If the implementer adds a real-socket case
  (`withServingApps` binds port 0), keep it bounded and Mongo-free, and
  drop it if it is flaky rather than add sleeps.
- **Fixture pins.** Registering a job installs the queue: `serve` is
  wrapped and `JobRecord` becomes a framework model, so `db prepare`
  plans see `cumulus_jobs` indexes. Grep `CumulusFixturesTests` for
  index and model pins and update them. If that spreads past two or
  three pins, register the job in the new test's own `configure` closure
  instead and leave `CumulusFixtures.configure` alone; say so in the
  README.
- **Swift 6.2.4 on Linux.** New route-value code beside `some`-returning
  actions is where the known compiler hang lives. `Broadcasts` takes no
  action closure, which avoids it, but the container build is still
  required.
- **Storage races.** `application.storage[…] = …` is a read-modify-write
  of the whole storage. Create the broker at configure time and keep all
  runtime state inside the broker's `Mutex`; do not write to storage
  from `broadcast`, `subscribe` or `close`.
- **`HTTPMediaType ==` ignores parameters.** Pin the raw `Content-Type`
  header string in tests.
- **Parallel sessions** are editing other areas. Stage explicit paths;
  expect to rebase `Package.swift`, `PublicTypeNameTests.swift` and the
  ledger.

## Complexity Assessment

high — I agree with the label. The API is fully designed, but the build
spans five targets and brings the framework's first long-lived response:
a lock-guarded broker with back-pressure, a cross-target shutdown order
that registration order can silently break, and about twenty tests of
which several need deterministic concurrency without sleeps, on two
platforms.

## Amendment · 2026-12-16: review fixes (PR #503 review)

The owner chose "Check and fix". This build re-run makes only these changes:

1. **Closed-peer check over a real socket** (review Should Fix 1). Add one
   test to `Tests/CumulusQueueTests/QueueBroadcastTests.swift`, which already
   has `withServingApps` binding an ephemeral port; or to a CumulusCore test,
   if a real-port helper exists there. The test:
   - sets a short `streams.keepaliveInterval` (e.g. 50 ms);
   - opens `GET <path>?s=<token>` over a raw socket (NIO `ClientBootstrap`
     only if NIO is already reachable from that test target; otherwise
     `URLSession`/Foundation streams on 127.0.0.1);
   - reads the `retry: 2000` preamble;
   - closes the socket;
   - waits, with a bounded deadline, for `subscriberCount == 0`.
   Keep the stub-writer test as is.
   Do not add a dependency: if neither NIO nor Foundation can do this from an
   existing test target, stop and report.
2. **Pin the keepalive** (Should Fix 2):
   - assert `ServerSentEvents.defaultKeepaliveInterval == .seconds(15)`;
   - add a route-level test that sets `app.cumulus.streams.keepaliveInterval`
     to a few ms and sees a `:` comment in the body of a real subscription.
3. **Bind the token to its route** (Should Fix 3). Derive the token purpose
   from the route's path: `"cumulus turbo stream " + path`. The signing
   (`subscription(to:on:)`) and the verifying (the `Broadcasts` handler) both
   use the route's own path. A token signed for one `Broadcasts` route then
   fails at another with 403. This adds no public API.
   - Add a case to `tamperedStreamNameRefused`, or a new test, with two
     `Broadcasts` routes in different namespaces: a token from route A is
     refused at route B.
   - Update the doc comment.
4. **Nits:**
   - `StreamRecording`/`record()` with no names: make it a precondition
     failure, matching `subscription(to:)`;
   - fix the doc wording in `Broadcasts.swift:30-33` ("until one keepalive
     interval after the browser leaves");
   - add a comment on the lazy broker's lock in `Streams.swift:109-117`.
5. **Scratch app for the by-hand reconnect check** (review Blocking 1).
   - Generate with `cumulus new --path <scratchpad>/reconnect440`, pointing
     at this checkout.
   - Add one page that renders `<TurboStreamSource>` for a stream and a
     target `<div id="tick">`.
   - Add a GET route that broadcasts `.replace("tick", text: <timestamp>)`
     to it.
   - Build it.
   - Do not commit the scratch app.
   - Report how to serve it, its port, and the two URLs.
   The orchestrator drives the browser, restarts the server, and records the
   result in the PR.

Out of scope here: anything else from the review's Nits list, and any public
API change.
