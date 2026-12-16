# 0071 — Turbo Stream broadcasts over server-sent events, with an in-process broker

**Status:** accepted · 2026-12-15 · amends 0063
decision 8 · extends 0041 (signed messages)

Issue #430 (draft 03). #440 (draft 13) implements it; #458 (31), #466 (39),
#467 (40) and #470 (43) port the four Prose broadcasts on it.

**The title changed.** The issue and the ledger say "over WebSocket". This
ADR picks server-sent events (decision 1), so #440's title becomes "Turbo
Stream broadcasts over server-sent events".

## Pulling need (M5)

ADR 0063 §8 left broadcasts out of M4 because every one in Prose is in the
admin and in M5. Prose has four, each sent from a job and each one-way:

| Stream | Subscribing page | Broadcasts | Port |
|---|---|---|---|
| `membership_tiers` | `admin/membership_tiers/index.html.erb:3-5`, only while a tier is unsynced | two `replace`s per sync (`sync_membership_tier_job.rb:29-42`) | #458 |
| `chat_<id>` | `admin/posts/_editor_panel.html.erb:89-91`, `admin/ai/conversations/show.html.erb:1` | `append` a placeholder (`ai_response_job.rb:12-17`), `append` each chunk as raw `html:` (`:32-36`), `replace` with the stored message (`:43-48`) or an error box (`:50-54`) | #466 |
| `post_<id>_ai_image` | `admin/posts/_featured_image_modal.html.erb:1` | `replace` with the preview or the error (`generate_featured_image_job.rb:16-21,23-28`) | #467 |
| `exports` | `admin/exports/index.html.erb:2` | `replace` the row, at start and at end (`export_job.rb:7-8,17,22-28`) | #470 |

## What Prose actually does

Surveyed in `prose-rails` on 2026-12-15.

- **Transport.** Action Cable. Production uses `solid_cable`, which polls a
  database table every 0.1 s and keeps messages for a day
  (`config/cable.yml:11-17`). Development uses the `async` adapter, which is
  in-process only (`cable.yml:1-6`, whose comment says a console broadcast
  does not reach the browser).
- **No connection authentication.** There is no `app/channels/`. The only
  guard is turbo-rails' signed stream name in `turbo_stream_from`. Any
  browser holding the signed name can subscribe, signed in or not.
- **Who sees which page.** `Admin::BaseController` requires only a
  signed-in user (`admin/base_controller.rb:5`), so writers reach the post
  editor and its AI chat. `Admin::ExportsController` adds `require_admin`
  (`exports_controller.rb:3`). Membership tiers become admin-only by owner
  decision 2.
- **Raw chunks.** Each AI chunk is appended with `html: chunk.content`
  (`ai_response_job.rb:32-36`) into a hidden span whose text a Stimulus
  controller renders as Markdown (`admin/ai/messages/_assistant_streaming.html.erb:4-10`).
  LLM output is therefore parsed as HTML. The owner decided to fix this
  (owner decision 2, 2026-12-15).
- **A form in broadcast markup.** The export row has a `button_to` delete
  (`admin/exports/_export.html.erb:23-25`). A broadcast partial has no
  request, so Rails renders it with no per-session token.
- **No replay.** A page that subscribes after a broadcast misses it. Action
  Cable does not replay, and solid_cable's one-day retention is for its
  polling, not for late subscribers.

## What Cumulus has (verified)

- `TurboStream` (`Sources/CumulusView/TurboStream.swift:30-78`) has `append`
  and `replace`. Its `render(into:context:)` is `package` (`:68`).
- `RenderContext` has a public memberwise init
  (`Sources/CumulusView/RenderContext.swift:95-116`). The asset-aware builder
  is internal and takes a `Request`
  (`Sources/CumulusCore/Assets/Application+Assets.swift:98-116`). In
  development it rescans the load path on every call (`:107-115`).
- `SignedMessage` (ADR 0041) signs a typed payload for one purpose with a
  required lifetime (`Sources/CumulusCore/Security/SignedMessage.swift:34-110`).
- The form-token check accepts the `X-CSRF-Token` header as well as the
  field (`Sources/CumulusCore/Security/FormToken.swift:5-45`). Session and
  form-token cookies are `SameSite=Lax`
  (`Sources/CumulusCore/Security/SignedCookiesMiddleware.swift:35,40`).
- Jobs get `application` from `JobContext`
  (`Sources/CumulusQueue/JobContext.swift:22`) and run inside `App serve`
  (ADR 0040 decision 7). The generated app's stop budget is 30 s; the queue
  takes up to 12 s of it, and Vapor's HTTP shutdown up to 10 s after the
  lifecycle handlers (`Sources/CumulusQueue/QueueBootHandler.swift:22-31`).
- **Vapor 4.122.1** streams a response body:
  `Response.Body(managedAsyncStream:)` and `init(asyncStream:)`
  (`vapor/Sources/Vapor/Response/Response+Body.swift:190-215`). Each
  `AsyncBodyStreamWriter.write` completes when NIO has written and flushed
  the buffer (`vapor/Sources/Vapor/HTTP/Server/HTTPServerResponseEncoder.swift:136-176`),
  so a slow client makes the writer wait.
- **Vapor's server shutdown waits for in-flight responses.** It quiesces the
  server (`HTTPServer.swift:632-641`). A connection whose request is still
  in flight is not closed (`HTTPServerRequestDecoder.swift:253-260`), and the
  wait fails after `shutdownTimeout`, 10 s by default (`HTTPServer.swift:157`).
  An open stream that nothing ends therefore costs every deploy 10 s.
- **VaporTesting's in-memory tester collects the whole body**
  (`VaporTestUtils/TestingApplication.swift:138-142`, through
  `Response.Body.collect`, `Response+Body.swift:101-117`). A stream test
  must end the stream before it can read it.
- **Turbo 8.0.23** (`Sources/cumulus/AppTemplate/vendor/javascript/turbo.min.js`):
  - `StreamSourceElement` (line 19) opens
    `this.src.match(/^ws{1,2}:/) ? new WebSocket(this.src) : new EventSource(this.src)`.
    It closes the source on disconnect and does nothing else: no `close`
    or `error` handler and no reconnect.
  - `StreamObserver` (line 19) listens for `message` events only, and
    renders `e.data` when it is a string. An SSE message with no `event:`
    field is a `message` event.
  - `FormSubmission.prepareRequest` (line 5) sets `X-CSRF-Token` from
    `<meta name="csrf-token">` on every non-GET submission.
- **MongoKitten 7.16.3** has `watch()` (change streams,
  `MongoKitten/ChangeStream.swift:217-251`). `FindCommand` has no
  `tailable` or `awaitData` (`MongoKittenCore/Commands/Find.swift:7-16`).
  Those flags exist only on the legacy `OpQuery`
  (`MongoCore/Protocol/OpQuery.swift:12-25`), which MongoDB 8 no longer
  accepts for `find`.
- prose-swift's `compose.yaml` (origin/master) runs `mongo:8` standalone,
  with no `--replSet`.

## The surface

### Stream names (prose-swift, `app/streams/StreamName+Prose.swift`)

```swift
import CumulusCore
import CumulusData

/// The four broadcast streams. Rails analogue: the strings given to
/// `turbo_stream_from` and `broadcast_*_to`.
extension StreamName {
    static let exports = StreamName("exports")
    static let membershipTiers = StreamName("membership_tiers")
    static func chat(_ id: ObjectID) -> StreamName { StreamName("chat_\(id.hexString)") }
    static func aiImage(post id: ObjectID) -> StreamName { StreamName("post_\(id.hexString)_ai_image") }
}
```

### The route (prose-swift, `app/config/admin_streams_routes.swift`)

```swift
import CumulusCore

extension Routes {
    /// `GET /admin/streams?s=<signed names>`: the page's server-sent event
    /// stream. Rails analogue: the Action Cable mount and
    /// `Turbo::StreamsChannel`, which Prose never authenticates.
    static let adminStreams = Broadcasts("streams", in: admin)
}

// In Routes.body, inside `Group(before: LoadAdminSite(), StartFormToken())`.
// Only RequireAuthentication, not LoadAdminLayout: the stream renders no page.
Group(before: RequireAuthentication()) {
    adminStreams
}
```

### Subscribing pages

The controller signs the subscription, because templates have no secrets
and no request. The template renders it with a framework component.

```swift
// app/controllers/admin/ExportsController.swift (#470)
func index(_ req: Request) async throws -> Rendered<AdminExportsIndex> {
    let exports = try await Export.sort(\.createdAt, .descending).all(on: req.db)
    return render(AdminExportsIndex(
        exports: exports, updates: try Routes.adminStreams.subscription(to: .exports, on: req)))
}
```

```html
<!-- app/views/admin/exports/index.html -->
@template(exports: [Export], updates: StreamSubscription)
@layout(Layouts.Admin(title: "Exports — \(Current.site.value.name)"))
<TurboStreamSource subscription={ updates } />
<ul id="exports">
  @for export in exports {
    <AdminExportRow export={ export } />
  }
</ul>
```

```swift
// app/controllers/admin/MembershipTiersController.swift (#458)
// Rails: `if @tiers.any? { |tier| !tier.synced_to_stripe? }` around turbo_stream_from.
let updates =
    tiers.contains { !$0.isSyncedToStripe }
    ? try Routes.adminStreams.subscription(to: .membershipTiers, on: req) : nil
return render(AdminMembershipTiersIndex(tiers: tiers, memberCounts: counts, updates: updates))
```

```html
<!-- app/views/admin/membership_tiers/index.html -->
@template(tiers: [MembershipTier], memberCounts: [ObjectID: Int], updates: StreamSubscription?)
@if let updates {
  <TurboStreamSource subscription={ updates } />
}
```

The post editor holds the chat and the image modal. **One connection per
page**: one subscription carries both names (decision 6).

```swift
// app/controllers/admin/AdminPostsController.swift, edit (#466, #467)
let post = try await Post.editable(by: Current.user.value).find(\.slug, slug, on: req.db)
let chat = try await Chat.latest(for: post, on: req.db)
var names: [StreamName] = [.aiImage(post: post.id)]
if let chat { names.append(.chat(chat.id)) }
let updates = try Routes.adminStreams.subscription(to: names, on: req)
```

### Broadcasting from jobs

```swift
// app/jobs/ExportJob.swift (#470). Rails: broadcast_replace_to "exports", target: dom_id(export)
private func broadcast(_ export: Export, _ job: JobContext) {
    job.application.cumulus.streams.broadcast(
        to: .exports, .replace("export_\(export.id.hexString)", AdminExportRow(export: export)))
}

// app/jobs/SyncMembershipTierJob.swift (#458): both replaces in one message.
job.application.cumulus.streams.broadcast(
    to: .membershipTiers,
    .replace("membership_tier_\(tier.id.hexString)_card", AdminTierCard(tier: tier, memberCount: count)),
    .replace("membership_tier_\(tier.id.hexString)_row", AdminTierRow(tier: tier, memberCount: count)))

// app/jobs/GenerateFeaturedImageJob.swift (#467)
job.application.cumulus.streams.broadcast(
    to: .aiImage(post: post.id), .replace("ai-image-modal-content", AdminAiFeaturedImagePreview(post: post)))

// app/jobs/AiResponseJob.swift (#466)
let streams = job.application.cumulus.streams
streams.broadcast(to: .chat(chat.id), .append("ai-messages", AdminAiAssistantStreaming(chat: chat)))
for try await delta in answer {  // ADR 0074's loop
    streams.broadcast(to: .chat(chat.id), .append("ai-streaming-content-\(chat.id.hexString)", text: delta))
}
streams.broadcast(
    to: .chat(chat.id), .replace("ai-streaming-message-\(chat.id.hexString)", AdminAiMessage(message: stored)))
```

`broadcast` is neither `async` nor `throws` (decision 4). ADR 0074's sample
writes `try await job.broadcast(to:…, .append(id, Text(text)))`. #466 writes
the spelling above instead.

### A test (prose-swift, #470)

```swift
@Test func exportJobBroadcastsTheRow() async throws {
    try await withApp { app in
        let export = try await Export.request(kind: .markdown, by: admin, on: app.db)
        let exports = app.cumulus.streams.record(.exports)
        try await app.cumulus.queue.performEnqueued()
        let streams = try exports.received()
        #expect(streams.map(\.action) == ["replace", "replace"])
        #expect(streams.allSatisfy { $0.target == "export_\(export.id.hexString)" })
        #expect(streams[1].html.contains("Download"))
    }
}
```

## Decisions

### 1. The transport is server-sent events, not WebSocket (question 1)

`<turbo-stream-source src="/admin/streams?s=…">` with a relative URL. Turbo
opens an `EventSource` for any `src` that does not start with `ws:` or `wss:`.

- **Reconnects come free.** `EventSource` reconnects after a dropped
  connection, including a server restart and a deploy. Turbo never
  reconnects a WebSocket (verified above). A WebSocket page goes silent after
  every deploy unless the framework ships its own reconnecting element.
- **It is a GET through the ordinary route table.** The route's before
  filters run as for any page. There is no upgrade path and no second kind
  of handler. A refused request is an ordinary answer. The browser's
  `EventSource` gives up for good on any answer that is not a `200
  text/event-stream`, a redirect to the sign-in page included. So a refused
  subscriber does not retry in a loop.
- **A relative URL.** No `ws://` or `wss://` built from `baseURL` (ADR
  0050), and no scheme mapping.
- **No cross-site hijacking surface.** `EventSource` without
  `withCredentials` sends no cookies cross-origin, and the session cookie is
  `SameSite=Lax`, which a cross-site subresource request does not carry. A
  foreign page's `EventSource` therefore arrives signed out, and the route's
  filter refuses it. A cross-origin page could not read the response anyway
  without CORS headers, which Cumulus never sends. So there is no `Origin`
  check: #440's `foreignOriginRefused` criterion is dropped, and this
  paragraph is its record.
- **All four streams are one-way.** WebSocket's only advantage, client
  frames, is unused. Dropping it also drops #440's "client frames ignored,
  maximum frame size" criterion.

**The cost, stated.** Over HTTP/1.1 a browser allows six connections per
host, and an open `EventSource` holds one. Decision 6 keeps each page to one
connection. Six admin tabs on plain HTTP/1.1 (local development) would still
stall that browser's other requests to the host. Over HTTP/2 the limit does
not bite. Production is behind #477's TLS proxy, and whether that proxy
speaks HTTP/2 to browsers is a named check there. WebSockets do not count
against the six. That is the one point for them, and it does not outweigh
silent pages after every deploy.

*Rejected:*
- WebSocket plus a framework-shipped reconnecting Stimulus controller: more
  JavaScript to vendor and maintain, an upgrade route kind, an `Origin`
  check and an absolute URL, all to carry one-way data.
- WebSocket with "reload the page after a deploy" documented: admins would
  lose AI chunks and export updates silently. That is a regression from
  Prose, whose Action Cable client reconnects.
- The Action Cable protocol and `@rails/actioncable`: a second protocol
  and client for the same four one-way streams.

### 2. The broker is in-process (question 2)

`app.cumulus.streams` holds the open subscribers of this `Application`, by
stream name, behind a `Mutex`. `broadcast` renders the streams once into one
message and hands it to each subscriber of that name. Nothing touches Mongo.

- **It is enough for M5.** Jobs run inside `serve`, and a second server is
  fenced out (ADR 0040 decision 7). Every broadcast and every subscriber are
  in the one process. Prose's own development adapter, `async`, is the same
  design.
- **What breaks when a second process appears.** A broadcast reaches only
  the subscribers of the process that sent it. In M5 this can happen only
  during a deploy overlap (#477): a job finishing on the old container
  broadcasts to the old container's subscribers, which are being closed
  (decision 8). The browser reconnects to the new container and has missed
  that update until the page reloads. The database already holds the
  result. A command run outside `serve` (a console, `db seed`) broadcasts
  to nobody. The limit is documented on `broadcast`, and the test
  `broadcastStaysInProcess` pins it with two `Application`s on one
  database.
- **No adapter protocol.** The broker is a concrete internal type. A
  cross-process transport is designed when the fence on a second server is
  lifted, by its own ADR, against a real need (CLAUDE.md directive 2).

*Rejected:*
- Change streams: they need a replica set. prose-swift's compose file, the
  generated app, #477's deploy and every test `mongod` would change, for a
  second process that M5 forbids.
- A tailable capped collection: MongoKitten 7.16.3's `FindCommand` has no
  `tailable` or `awaitData`. It would be raw `find`/`getMore` commands,
  written and maintained in Cumulus, to reach the same single process.
- Polling a collection, as solid_cable does: ten queries a second per
  process while idle, up to 100 ms added to every AI chunk, and a retention
  sweeper. All of that buys a second process that does not exist.

### 3. Broadcasts render with an application-level `RenderContext` (question 3)

A broadcast has no request. The broker renders with a context built from
the application:

- **asset paths:** the production manifest's paths, as a page gets them.
  In development and testing, logical names, as now.
- **no importmap tags, in every environment.** A broadcast is a fragment
  inside `<template>`, never a page head. So there is no load-path rescan in
  development. That matters for the AI chunk stream, which would otherwise
  rescan once per chunk.
- **no flash, no form token** (decision 5).

This adds **no member** to `RenderContext`. Its public init already takes
these values (`RenderContext.swift:95-116`), so its growth policy is not
engaged. The builder is an internal `assets.broadcastRenderContext()` in
CumulusCore beside `renderContext(for:)`. It reads `application.storage`
only, so it cannot throw.

### 4. The broadcaster lives in CumulusCore; `TurboStream.render` stays `package` (question 4)

CumulusCore and CumulusView are in one package, so the broker calls the
`package` `render` as `FormOutcome` does. An app never renders a
`TurboStream` itself: it hands values to `.stream` (ADR 0063) or to
`broadcast`. Making `render` public would let app code build its own wire
format, with nothing gained.

```swift
extension Application.Cumulus {
    /// Rails analogue: `Turbo::StreamsChannel.broadcast_*_to(stream, …)`.
    public var streams: Streams { get }
}

extension Application.Cumulus.Streams {
    /// Renders `streams` once, in order, as one message, and queues it for
    /// every subscriber of `stream` in this process. Returns at once. It
    /// never waits on a browser and never fails: no subscriber means the
    /// message is dropped.
    public func broadcast(to stream: StreamName, _ streams: TurboStream...)
}
```

**Not `async`, not `throws`.** Rendering cannot fail, and handing a message
to a subscriber's buffer does not wait. A job therefore cannot be slowed or
failed by a browser. If a cross-process transport ever needs `async
throws`, the four ports' few call sites gain `try await`. That is
acceptable, and it is not designed for now.

`StreamName` is a public `struct` in CumulusCore with `init(_ name: String)`
(a programming-error trap on an empty name), `Hashable` and `Sendable`.
Apps declare their names as static members, as above, so a typo is a
compile error at every call site after the first.

### 5. Forms in broadcast markup post with Turbo's header token (question 5)

A broadcast renders `context.csrfTokenField` empty, because there is no
session to take a token from. The export row's delete form therefore has no
`authenticity_token` field. It still posts, because:

- Turbo sets `X-CSRF-Token` from `<meta name="csrf-token">` on every non-GET
  form submission (`FormSubmission.prepareRequest`, verified above);
- `Layouts.Admin` writes `{ context.csrfMetaTags }` (prose-swift
  `app/views/layouts/admin.html:8`);
- the form-token check accepts the header (`FormToken.swift:5-12`).

The doc comment on `broadcast` says so. A form in broadcast markup that opts
out of Turbo (`data-turbo="false"`) would answer 422. Test:
`broadcastFormPostsWithHeaderToken` renders a broadcast row, then posts its
form's action with the page's token in `X-CSRF-Token` and no field. The post
passes. Without the header it gets 422.

*Rejected:* putting the subscriber's form token into the message. A message
goes to every subscriber of the stream, and each has a different token.

### 6. Subscribing is authorised twice: the route's filters, then a signed name list (question 6)

- **The filters.** `Broadcasts` is a `RouteContent` like `Get`, so it runs
  its group's before filters. prose-swift mounts it under
  `RequireAuthentication`. A signed-out browser is redirected to sign in.
  `EventSource` follows the redirect, gets HTML, and gives up. No subscriber
  is registered.
- **The names are signed.** `subscription(to:on:)` signs the list of names
  as an internal `SignedMessage` with purpose `"cumulus turbo stream"` and a
  lifetime of one day (ADR 0041). The signature goes in the query string
  `s`. The route verifies it and answers **403** to a token that is missing,
  tampered with, expired, or signed for another purpose. It answers before
  any stream opens. A client cannot turn `chat_<mine>` into
  `chat_<yours>`.
- **Which stream a user may hear is decided by the page that signed it.**
  The route group admits every signed-in staff user, writers included,
  because writers use the AI chat on their own posts. A name is signed only
  into a page whose own filters and scopes admitted the viewer: the exports
  page sits behind an admin-only filter (Prose's `require_admin`,
  `exports_controller.rb:3`, ported by #470); the editor behind
  `Post.editable(by:)` (draft 57). A writer is never handed `exports`.
- **One connection per page.** `subscription(to:)` takes one or more names
  (`StreamName...` and `[StreamName]`). One `<turbo-stream-source>` hears
  all of them (decision 1's connection limit).
- **The lifetime.** A day covers a tab left open overnight and reconnecting
  after a restart. An older tab's reconnect gets 403, and the page stops
  updating until the next navigation, which signs afresh. A signed-out
  user's reconnect fails at the filter.
- **The rendered markup.** `TurboStreamSource` (CumulusView) writes
  `<turbo-stream-source src="/admin/streams?s=…"></turbo-stream-source>`,
  with the attribute escaped. `StreamSubscription` has only a `package`
  init. A template cannot point the element anywhere the framework did not
  sign.

*Rejected:*
- The signed name alone, as Prose does: any browser holding a page's HTML
  could listen signed out.
- The filter alone: any signed-in writer could subscribe to `exports` or to
  another writer's chat by typing the name.
- Binding the token to the viewer's session or form token: the URL appears
  only in the page's own HTML and the server's log. The filter already
  requires a session. The binding would add a cookie read and a failure
  mode to every reconnect, so it is more magic than it is worth.
- Signing in the template: templates have no secrets and no request, and
  `RenderContext`'s growth policy forbids adding them.

### 7. `append` and `replace`, plus escaped text (question 7)

The four streams use only `append` and `replace` (ADR 0063 decision 1). The
chunk stream adds one factory to `TurboStream`:

```swift
extension TurboStream {
    /// Appends `text`, HTML-escaped, to the element whose id is `target`.
    /// For streamed text such as AI chunks. Rails has no counterpart;
    /// Prose's `html:` chunk is the defect this replaces.
    public static func append(_ target: String, text: String) -> TurboStream
}
```

It writes `buffer.text(text)` inside `<template>`, so `<` becomes `&lt;`,
and Turbo appends a text node. Prose's Stimulus controller reads the span's
`textContent`, which is exactly the model's text, and renders it as
Markdown. **There is no raw-HTML path**: no `html:` factory, and `SafeHTML`
is not accepted. A template is the only way to send markup. Test:
`textChunkIsEscaped` sends `<img src=x onerror=alert(1)>` and reads back
`&lt;img…`.

**The chunk rate.** A streamed answer is many small broadcasts, tens per
second at about 150 bytes each. Each is one rendered message and one flushed
write per subscriber. There is no coalescing in the framework: at this size
a write per chunk is cheap, and coalescing would add latency to the one
stream where latency shows. The final `replace` rewrites the whole message
from the stored text. A subscriber that lost chunks (decision 8) still ends
with the full answer.

### 8. Delivery: ordered, live-only, bounded per subscriber (question 8)

- **Order per stream.** The message is rendered outside the lock. It is then
  queued to every subscriber of the stream under the lock. So every
  subscriber sees the stream's messages in the same order, and one job's
  broadcasts arrive in the order it made them. Each subscriber writes its
  own queue in FIFO order.
- **Late subscribers miss what came before.** There is no replay. Messages
  carry no `id:`, so the browser sends no `Last-Event-ID`. This is Prose's
  behaviour. The race it implies is that a fast export may finish before the
  page's `EventSource` connects, and then the row shows "processing" until a
  reload. Prose has the same race. A replay is designed when a port shows
  it matters.
- **Back-pressure.** Each subscriber has a buffer of 1,000 messages
  (`AsyncStream`, `.bufferingOldest`). A message that does not fit ends that
  subscriber's stream: its response closes, and the browser reconnects
  after the `retry` delay. The broadcaster never waits. The client misses
  the messages between, as a late subscriber would. The number is a named
  constant, not a setting.
- **Retention:** none. Nothing is stored, so there is nothing to sweep.
- **The wire.** `Content-Type: text/event-stream`,
  `Cache-Control: no-cache`, `X-Accel-Buffering: no`. The stream opens with
  `retry: 2000`. Each message is one SSE event with no `event:` field: one
  `data: ` line per line of the rendered HTML, split on CR LF, CR or LF as
  the SSE grammar requires, then a blank line. The browser joins the lines
  with LF. The HTML parser treats CR LF as LF anyway, so nothing changes in
  the DOM.
- **Keepalive.** A comment line (`:`) every 15 s. It keeps intermediaries
  from timing out an idle stream. It also finds a client that vanished,
  because the write fails and the subscriber is removed. A closed browser is
  therefore unsubscribed within 15 s.

### 9. Shutdown closes every stream after the queue stops (question 9)

On shutdown, every open stream is ended (`.end`), so its request completes.
Vapor's quiesce then finds nothing in flight. Without this, any open admin
tab holds the server for its full 10 s `shutdownTimeout`.

- **Order: the queue stops, then the streams close, then Vapor stops
  HTTP.** A job that finishes inside the worker's grace still reaches the
  open pages. Vapor runs lifecycle handlers in reverse order of
  registration (`Application.swift:313-315`), and the stream route is
  collected after `queue.jobs` is set. So the close cannot be a handler
  registered at route collection. The mechanism is #440's. The obvious one
  is a `package` `streams.close()` that `QueueBootHandler.shutdownAsync`
  calls last, plus CumulusCore's own handler for an app with no queue. A
  test pins the order.
- **Subscribing after close** gets `200`, `retry: 2000`, and an immediate
  end. The browser comes back to the next server instead of giving up, as it
  would on a 503.
- **The budget.** Closing is immediate, so ADR 0040 decision 7's 22 s worst
  case is unchanged. One residue is a client so stalled that its last write
  never completes. Its request stays in flight until Vapor's 10 s timeout,
  which is inside that same 22 s.
- **After a restart** each tab reconnects within about 2 s, with the same
  signed URL, which is still valid. Messages sent in the gap are missed
  (decision 8).

### 10. Testing (question 10)

- **App tests record a stream in-process.** CumulusTesting adds
  `app.cumulus.streams.record(_ names: StreamName...) -> StreamRecording`.
  It is a subscriber on the same broker, so it covers rendering and routing
  by name. `received()` returns everything so far as `RenderedTurboStreams`
  (ADR 0063 decision 7). It does not cover the HTTP wire, which is the
  framework's job to test. That keeps prose-swift's job tests free of
  sockets and timing.
- **Framework tests cover the wire in memory.** A test starts the
  subscribe `GET` in a child task with `app.testing()`, waits for the
  subscriber count to reach 1, broadcasts, then closes the broker. The
  in-memory tester then returns the body, and the test parses its SSE
  events. No port and no sleep.

## Rails analogue and the divergence

`turbo_stream_from "exports"` in the view, and
`Turbo::StreamsChannel.broadcast_replace_to("exports", target:, partial:)` in
the job, over Action Cable with solid_cable. The divergences:

- **The wire is Turbo's own `<turbo-stream-source>` over SSE.** There is no
  Action Cable protocol, no `@rails/actioncable` and no `/cable`.
- **Stream names are typed** (`StreamName` static members), not strings.
- **The controller signs, the template renders.** turbo-rails signs inside
  the view helper, which has the app's secrets. A Cumulus template has
  neither secrets nor a request (ADR 0051, `RenderContext`'s growth
  policy), so the subscription is a prop.
- **The subscription is authenticated.** Prose's cable never is.
- **Broadcast content is a typed component or escaped text.** There is no
  `html:` string.
- **Broadcasts are in-process.** solid_cable crosses processes by polling.
  Cumulus has one process (ADR 0040).

## What the implementation touches (#440)

No new dependency, no migration, no Mongo collection.

- **CumulusView:**
  - `TurboStream.append(_:text:)`;
  - `StreamSubscription`, public, with a `package` init from a path;
  - `TurboStreamSource`, a public component with
    `init(subscription: StreamSubscription)`.
- **CumulusCore:**
  - `StreamName`;
  - `Broadcasts`, a `RouteContent` with `init(_ path: String, in: Namespace)`,
    `subscription(to: StreamName..., on: Request) throws` and its
    `[StreamName]` overload, and the subscribe handler;
  - the internal `SignedMessage` for name lists;
  - `Application.Cumulus.Streams`, the broker (`Mutex`, no `@unchecked`);
  - `assets.broadcastRenderContext()`;
  - the SSE writer;
  - the shutdown handler and the `package` `close()`.
- **CumulusQueue:** `QueueBootHandler.shutdownAsync` closes the streams after
  the worker stops (decision 9).
- **CumulusTesting:** `Streams.record(_:)` and `StreamRecording.received()`.
- **Fixture app:** one broadcast stream end to end (a job, a page, the
  route).
- **Docs:** `vendor/README.md` records the reliance on
  `<turbo-stream-source>`'s `EventSource` path, so a Turbo upgrade checks it.

### The tests #440 adds

- `streamSourceRendersSignedPath`: the element's `src` is the route's path
  with an `s` token that verifies, attribute-escaped.
- `tamperedStreamNameRefused`: a changed, truncated, expired,
  other-purpose or missing token answers 403, and no subscriber is
  registered.
- `streamRouteRunsFilters`: a refusing before filter in the group stops the
  subscribe, and no subscriber is registered.
- `broadcastReachesOnlyItsStream`: two subscribers on two names; each
  receives only its own, as `RenderedTurboStreams`.
- `oneConnectionHearsSeveralNames`.
- `broadcastOrderIsPreserved`: many broadcasts from concurrent tasks; every
  subscriber sees the same order.
- `broadcastContextHasNoTokenOrImportmap`: with an importmap configured, a
  broadcast template sees empty `csrfTokenField` and `importmapTags`, and
  production asset paths.
- `broadcastFormPostsWithHeaderToken` (decision 5).
- `textChunkIsEscaped` (decision 7).
- `sseFramingSplitsLines`: HTML containing CR, LF and CR LF becomes valid
  `data:` lines, and the parse rebuilds it.
- `closedSubscriberUnsubscribes`: the subscriber count returns to 0.
- `slowSubscriberDoesNotBlockBroadcast`: a subscriber that never drains is
  closed at the bound, and the others and the broadcaster carry on.
- `keepaliveIsSent`, with the interval injected.
- `shutdownClosesStreamsAfterQueue`: a job finishing in the grace reaches
  the subscriber, then the stream ends, and a subscribe after close gets
  `retry` and an end.
- `broadcastStaysInProcess`: two `Application`s on one database; a
  broadcast on A does not reach B (decision 2's documented limit).
- `recordingReadsJobBroadcasts`: `record`, then `performEnqueued`, then
  `received()`.
- **By hand, recorded in the PR:** restart the server under an open admin
  page and see it reconnect and receive. Run the whole suite in a
  `swift:6.2-noble` container.

### Named checks (not verified in this ADR)

- **#477:** the TLS proxy must not buffer `text/event-stream` responses
  and must not end a long-lived response early. If it does end it, record
  the interval: `EventSource` reconnects, so an end is tolerable but loses
  messages. Also record whether it serves HTTP/2 to browsers (decision 1's
  connection limit).
- **#440:** that Vapor's `managedAsyncStream` write to a peer that has gone
  fails promptly on Linux (the keepalive relies on it). Pin it in
  `closedSubscriberUnsubscribes`.

## Consequences for other issues

- **#440:**
  - **The title** becomes "… over server-sent events".
  - **The source element:** "absolute `ws://`/`wss://` URL from `baseURL`"
    becomes "a relative path with a signed token".
  - **Dropped:** the `Origin` criterion (decision 1 records why) and the
    client-frame criterion.
  - **Cross-process:** the criterion takes its in-process branch, pinned by
    `broadcastStaysInProcess`.
  - **Keepalive:** pings become SSE comments.
  - **Reconnect:** `EventSource`'s own.
  - **Context:** "no form token" also gains "no importmap".
  - **The test list** is the one above.
- **#477:** no replica set. Its replica-set criterion is void. It gains
  the SSE proxy check above.
- **#466:**
  - chunks use `.append(_:text:)`;
  - the error box becomes a component, not an `html:` string;
  - ADR 0074's sample drops `try await` and `Text(…)` on `broadcast`.
- **#458, #467, #470:**
  - subscribe with `Routes.adminStreams.subscription(to:on:)` and
    `<TurboStreamSource>`;
  - broadcast as shown;
  - test with `streams.record`.
  - #458 keeps Prose's "only while a tier is unsynced".
- **ADR 0063 decision 8** ("no WebSocket channel in M4") is amended: the
  broadcast channel is this ADR, over SSE.

## Out of scope

- **Public (visitor) streams.** No Prose page has one.
- **Bidirectional channels**, presence and Action Cable's protocol.
- **Actions beyond `append` and `replace`**, `refresh`, and morphing.
- **Replay and `Last-Event-ID`.**
- **Cross-process delivery**, until the second-server fence lifts.
- **The AI provider's own stream:** ADR 0074, #433.

## Amendment · 2026-12-16 (#440's implementation plan)

This note records two choices made while planning #440. It does not change
any decision above.

- **The shutdown order needs a flag.** Decision 9 left the mechanism to
  #440 and suggested "`QueueBootHandler` closes the streams last, plus
  CumulusCore's own handler for an app with no queue". On its own that is
  not enough. Vapor runs lifecycle shutdown handlers in reverse order of
  registration, and Core's handler is registered at route collection, after
  `queue.jobs` is set. So Core's handler would run first and close the
  streams before the queue stops. #440 adds a `package` flag,
  `streams.closesAfterQueue`. `JobQueue.installOnce()` sets it. Core's
  handler then stands down, and `QueueBootHandler.shutdownAsync` calls
  `streams.close()` after the worker stops. In an app with no queue, Core's
  handler closes the streams. The order test runs with the app configured
  in both orders.
- **The shutdown test is split.** `shutdownClosesStreamsAfterQueue`
  (CumulusQueueTests) keeps the first half: a job finishing in the grace
  reaches the subscriber, then the stream ends. The second half, "a
  subscribe after close gets `retry` and an end", moves to
  `subscribeAfterCloseGetsRetryAndEnd` (CumulusCoreTests), because an app
  cannot answer a request after `asyncShutdown()`. It calls
  `streams.close()` directly instead. All sixteen test names in "The tests
  #440 adds" still exist.
- **Each token is tied to its route** (from #440's review). The purpose of a
  subscription token is `"cumulus turbo stream " + route path`, not the bare
  string decision 6 names. A token signed by one `Broadcasts` route answers
  403 at another, so a route's filters can't be skipped by presenting the
  token at a route with weaker ones. This adds no public API.
