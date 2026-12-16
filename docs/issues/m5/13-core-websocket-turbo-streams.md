---
title: "Core/View: Turbo Stream broadcasts over WebSocket (per the ADR from draft 03)"
labels: [complexity:high, area:core, area:view, kind:feature]
depends_on: [03-design-turbo-streams-over-websocket]
---
## Milestone & why now
M5. This implements the ADR from draft 03. ADR 0063 §8 left WebSocket
streams out of M4. Prose broadcasts from jobs to four admin-only
streams:
- `exports` (`export_job.rb:22-28`, a replace);
- `membership_tiers` (`sync_membership_tier_job.rb:29-42`, two
  replaces);
- `chat_<id>` (`ai_response_job.rb:12-17,32-36,43-54`: an append of a
  placeholder, an append per streamed chunk, and a replace at the end);
- `post_<id>_ai_image` (`generate_featured_image_job.rb:16,23`).

Pages subscribe with `turbo_stream_from` (`admin/exports/index.html.erb:2`,
`admin/membership_tiers/index.html.erb:4`,
`admin/posts/_editor_panel.html.erb:90`,
`admin/posts/_featured_image_modal.html.erb:1`). Production uses
solid_cable, polling every 0.1 s (`config/cable.yml`). Prose has no
`app/channels/`, so a cable connection is never authenticated. Only the
signed stream name protects a stream.

What Cumulus has:
- `TurboStream` (`Sources/CumulusView/TurboStream.swift`) has `append`
  and `replace`, exactly the actions these broadcasts use. Its render
  is `package` and takes a `RenderContext` built per request (`:68`).
- Jobs run inside `App serve` (ADR 0040 decision 7), so a broadcast
  starts with no request.
- Vapor ships websocket-kit (`Package.resolved`) and `app.webSocket`.

The vendored Turbo 8.0.23 has `<turbo-stream-source>`. It opens
`new WebSocket(src)` when `src` starts with `ws:` or `wss:`, and an
`EventSource` otherwise. It has no reconnect logic for the socket
(`Sources/cumulus/AppTemplate/vendor/javascript/turbo.min.js`,
`StreamSourceElement`). So no Action Cable client is needed.

First port consumer: draft 43 (exports, one replace on `exports`), kept
by owner decision 1 (2026-12-15). Drafts 31, 39 and 40 follow.

## App-developer API
As the ADR from draft 03 settles it. The shape below is illustrative:
```swift
enum AdminStreams: BroadcastStream {   // typed names, signed when rendered
    case exports
    case chat(ObjectID)
}

// template (admin/exports/index.html)
<TurboStreamSource stream={ AdminStreams.exports }/>

// job
try await context.application.broadcasts.send(
    .replace("export_\(export.id.hexString)", ExportRow(export: export)),
    to: AdminStreams.exports)

// routes
Namespace("admin", filters: [RequireAdmin()]) { StreamSocket() }
```

## Rails analogue / deliberate divergence
`turbo_stream_from` and `Turbo::StreamsChannel.broadcast_*_to` over
Action Cable. The divergences:
- the wire is Turbo's own `<turbo-stream-source>` (plain WebSocket or
  SSE), not the Action Cable protocol;
- stream names are typed values;
- the socket's upgrade request runs the route's filters, so the
  connection is authenticated, where Prose's is not.

## Acceptance Criteria
- [ ] The subscription element renders an absolute `ws://` or `wss://`
      URL built from `baseURL` (`http` → `ws`, `https` → `wss`), with
      the stream name signed. Test `streamSourceRendersSignedURL`.
- [ ] A tampered stream name, a name signed for another purpose, or a
      missing one is refused before the upgrade. A client cannot
      subscribe to `chat_<other id>`. Test `tamperedStreamNameRefused`.
- [ ] The upgrade runs the group's filters, so a request with no admin
      session is refused without upgrading. Test
      `streamSocketRunsFilters`.
- [ ] Cross-site WebSocket hijacking is blocked: an upgrade whose
      `Origin` is missing or does not match `baseURL`'s origin is
      refused. Test `foreignOriginRefused`.
- [ ] A broadcast from a job (no `Request`) reaches every socket on
      that stream and no socket on any other. The frame is the same
      markup `TurboStream` writes, so `RenderedTurboStreams` parses it.
      Test `broadcastReachesOnlyItsStream`.
- [ ] Broadcasts render with an application-level `RenderContext`:
      asset paths, no flash, and no form token. A streamed form
      therefore carries no token, and the doc comment says so. Test
      `broadcastContextHasNoToken`.
- [ ] Across processes, as the ADR decides (a tailable capped
      collection, or change streams on a replica set): a broadcast sent
      from `Application` A reaches a socket on `Application` B on the
      same database. The latency is recorded in the PR (Prose polls
      every 0.1 s). Mongo integration test `broadcastCrossesProcesses`.
      If the ADR settles on in-process only, the limit is documented
      instead, and the test pins it.
- [ ] Broadcasts take a `Template` or escaped text, never a raw HTML
      string. Prose appends raw LLM chunks (`ai_response_job.rb:32-36`).
      The owner decided to fix this (owner decision 2, 2026-12-15):
      draft 39 escapes them, and the framework offers no raw path.
- [ ] **Lifecycle:**
      - a closed socket is unsubscribed, and the subscriber count
        returns to 0;
      - a slow client cannot block the broadcaster (a bounded buffer,
        then close);
      - frames from the client are ignored or close the socket, with a
        small maximum frame size;
      - keepalive pings run at an interval;
      - on SIGTERM the sockets close within the shutdown grace.
      Tests `closedSocketUnsubscribes` and
      `slowSubscriberDoesNotBlockBroadcast`.
- [ ] **Reconnect.** Turbo's element does not reconnect a WebSocket
      (an `EventSource` reconnects by itself). The ADR's answer is
      implemented: SSE, a small reconnecting controller, or a
      documented reload. It is checked by hand by restarting the server
      under an open admin page, and recorded in the PR.
- [ ] A test helper connects to a running test server, subscribes, and
      returns the received streams. The fixture app has one broadcast
      stream, exercised end to end.
- [ ] `vendor/README.md` records the reliance on `<turbo-stream-source>`.
      The probe runs in a `swift:6.2-noble` container, and the PR
      records this.

## Tests
Request tests for the element and upgrade refusals, socket tests against
a running test server, and Mongo integration for cross-process delivery
(a real mongod; skips cleanly when absent).

## Out of scope
- Public (visitor) streams. All four Prose streams are admin-only.
- Action Cable's protocol, channels with server-side actions, and
  presence.
- Streaming HTTP to an LLM (draft 06).
- Actions beyond `append` and `replace`. Prose's broadcasts use no
  others.
