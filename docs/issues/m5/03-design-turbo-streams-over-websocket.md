---
title: "Design: Turbo Streams over WebSocket (broadcasts)"
labels: [complexity:high, area:core, area:view, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M5. ADR 0063 §8 left broadcasts out of M4 because every one in Prose is
admin and M5. Prose has exactly four streams, each fed from a job:

| Stream | Page that subscribes | Broadcasts |
|---|---|---|
| `membership_tiers` | `admin/membership_tiers/index.html.erb:4` | two `replace`s per tier sync (`sync_membership_tier_job.rb:29-42`) — draft 31 |
| `chat_<id>` | `admin/posts/_editor_panel.html.erb:90`, `admin/ai/conversations/show.html.erb:1` | `append` a placeholder, `append` each text chunk as raw `html:`, then `replace` (`ai_response_job.rb:12,32-36,43,50`) — draft 39 |
| `post_<id>_ai_image` | `admin/posts/_featured_image_modal.html.erb:1` | `replace` with the preview or the error (`generate_featured_image_job.rb:16,23`) — draft 40 |
| `exports` | `admin/exports/index.html.erb:2` | `replace` the export row (`export_job.rb:23-28`) — draft 43 |

Transport in Prose: Action Cable with `solid_cable` in production, which
polls a database table every 0.1 s and keeps messages a day
(`cable.yml:11-17`); `@rails/actioncable` is pinned (`importmap.rb:5`).
There is no `app/channels/`, so no connection authentication: the only
guard is turbo-rails' signed stream name.

What Cumulus has:
- `TurboStream` (ADR 0063) is `Sendable` with `append` and `replace`, but
  its render is `package` (`TurboStream.swift:68`): an app cannot render
  one itself.
- Rendering needs a `RenderContext`, and the only builder that fills asset
  paths is `assets.renderContext(for: Request, …)`
  (`Application+Assets.swift:98`). A job has no request.
- No WebSocket or streaming-response code. Vapor 4.122.1 brings
  websocket-kit 2.16.2 and `Response.Body(asyncStream:)`.
- Turbo 8.0.23's vendored `StreamSourceElement` opens a `WebSocket` when
  `src` starts with `ws:`/`wss:` and an `EventSource` otherwise, and has no
  reconnect logic of its own for the WebSocket case.
- Jobs run inside `App serve`, one process (ADR 0040 decision 7); a second
  server is fenced out of M5.
- prose-swift's `mongo:8` runs standalone (`compose.yaml`, no `--replSet`).

## App-developer API
A sketch from the four call sites. `/design-api` settles it.
```html
<!-- app/views/admin/exports/index.html -->
{ streamSource(Streams.exports) }   <!-- <turbo-stream-source src="…signed…"> -->
<ul id="exports">…</ul>
```
```swift
// app code: the stream names, typed
enum Streams {
    static let exports = StreamName("exports")
    static func chat(_ id: ObjectID) -> StreamName { StreamName("chat_\(id.hexString)") }
}

// ExportJob.perform
try await job.application.cumulus.streams.broadcast(
    to: Streams.exports, .replace("export_\(export.id.hexString)", ExportRow(export: export)))

// AiResponseJob: one chunk, escaped as text (owner decision 2, fixed: Prose appends raw HTML)
try await job.application.cumulus.streams.broadcast(
    to: Streams.chat(chat.id), .append("ai-streaming-content-\(chat.id.hexString)", TextChunk(delta)))
```

The ADR must decide:
1. **Transport: WebSocket or SSE.** The ledger names WebSocket, but
   Turbo's own element speaks both. SSE is a plain GET with a streamed
   body, needs no upgrade, reconnects by itself, and takes a relative
   URL; WebSocket needs an absolute `wss://` URL (ADR 0050's `baseURL`)
   and a reconnect. All four streams are one-way. Pick one with reasons;
   the title follows the choice.
2. **Pub/sub across processes.** Change streams need a replica set, and
   prose-swift's `mongo:8` runs standalone. Weigh: an in-process broker
   (enough while jobs run in `serve`, ADR 0040 decision 7, and a second
   server is fenced); a tailable capped collection (MongoKitten 7.16.3
   has `watch()` but no tailable/awaitData find option, so raw commands);
   polling a collection, as `solid_cable` does; or requiring a replica set
   in compose and in the generated app. Say what breaks when a second
   process appears.
3. **A request-free `RenderContext`.** Broadcasts render in a job. Decide
   an app-level builder (asset paths, no flash, no form token) and its
   development-mode importmap behaviour, within `RenderContext`'s growth
   policy (`RenderContext.swift:17-44`).
4. **`TurboStream.render` is `package`.** Decide whether the broadcaster
   lives in CumulusCore (keeping `render` package-scoped) or `render`
   becomes public.
5. **Forms in broadcast markup.** The export row has a delete
   `button_to` (`admin/exports/_export.html.erb:23`). With no form token
   in the context it relies on Turbo's `X-CSRF-Token` from the page's meta
   tag. Confirm that, and test it.
6. **Subscribing is authorised.** Prose relies on a signed stream name
   alone. Decide: a `SignedMessage` stream name (ADR 0041), plus the
   subscribe route inside the admin group so the session cookie is
   checked. A non-admin must get no stream.
7. **Actions and text.** Prose broadcasts `append` and `replace` only. A
   text chunk needs an escaped-text template, not raw HTML (Prose's raw
   chunk is a defect the owner decided to fix, owner decision 2,
   2026-12-15).
8. **Delivery guarantees.** Order per stream; what a late subscriber
   misses (Prose: everything before it joined); back-pressure on a slow
   client; message retention if polling.
9. **Shutdown.** Open streams must not push a deploy past the 30-second
   stop budget pinned in ADR 0040 decision 7.
10. **Testing.** A test that subscribes, runs a job with
    `performEnqueued`, and reads the streams back with
    `RenderedTurboStreams` (ADR 0063 decision 7).

## Rails analogue / deliberate divergence
`turbo_stream_from` and `Turbo::StreamsChannel.broadcast_*_to` over Action
Cable with Solid Cable. Divergences to weigh: no Action Cable protocol or
`@rails/actioncable` client (Turbo's built-in stream source instead); typed
stream names; broadcast templates are typed components, as in ADR 0063.

## Acceptance Criteria
- [ ] An ADR is accepted that answers questions 1–10 and amends ADR 0063
      §8.
- [ ] The ADR shows the four Prose streams as prose-swift would write
      them: the subscribing markup and each job's broadcast.
- [ ] The ADR states its threats with a test for each: a non-admin or a
      signed-out browser cannot subscribe; a forged or tampered stream
      name is refused; chunk text is escaped.
- [ ] If the ADR requires a replica set, it lists the changes to
      prose-swift's `compose.yaml`, the generated app, and
      `CUMULUS_TEST_MONGO_URL`.
- [ ] The ADR names the tests draft 13 must add.

## Tests
None. This is a design issue; draft 13 carries the tests.

## Out of scope
- Public (non-admin) streams. No Prose page has one.
- Bidirectional channels (Action Cable channels with `perform`).
- Morphing and the `refresh` action.
- The AI provider's own stream (draft 06).
