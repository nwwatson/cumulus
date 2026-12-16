---
title: "Port: outgoing webhooks — 9 events, HMAC-signed deliveries, SSRF guard with IP pinning, auto-disable"
labels: [complexity:high, area:port, kind:feature]
depends_on: [15-odm-encrypted-fields]
---
## Milestone & why now
M5, track E, kept only if owner decision 1 keeps outgoing webhooks.
prose-swift has none. Its `TODO(M5)` markers this resolves:
- `app/models/Subscriber+Authentication.swift:89` and
  `app/models/Subscriber.swift:33-34`: `subscriber.created`;
- `app/models/UnsubscribeLink.swift:56-57`: `subscriber.deleted`;
- `app/models/Comment.swift:17-19` and
  `app/models/Comment+Moderation.swift:35-36`: `comment.created` and
  `comment.approved`.

Prose's behaviour:
- **Model** (`app/models/webhook.rb`): `url`, `events` (a subset of
  `EVENTS`, `:2-6`: post.published, post.updated, post.deleted,
  post.scheduled, post.unpublished, subscriber.created,
  subscriber.deleted, comment.created, comment.approved), an encrypted
  `signing_secret` (`SecureRandom.hex(32)`), `active`,
  `consecutive_failures`, `last_triggered_at`, `last_response_code`. The
  URL must be http(s) with a host that `UrlGuard.blocked_host?` passes
  (`:64-75`).
- **Emitters:** `post/webhookable.rb` (status transitions; `post.updated`
  on any other update of a published post; `post.deleted` when a
  published post is destroyed), `subscriber.rb:34,55`, `comment.rb:30-41`.
- **Dispatch** (`webhook_dispatcher.rb`): one `DeliverWebhookJob` per
  active webhook subscribed to the event.
- **Delivery** (`deliver_webhook_job.rb`, `webhooks/sender.rb`): body
  `{event, timestamp, data}`; headers `X-Prose-Timestamp`,
  `X-Prose-Signature: sha256=<hex HMAC-SHA256(secret, "ts.body")>`,
  `X-Prose-Event`, `X-Prose-Delivery`, `User-Agent: Prose-Webhooks/1.0`;
  timeouts 5/10/10 s; no redirects; non-2xx is a failure. Three attempts;
  every attempt is logged as a `WebhookDelivery`; the log keeps 100 per
  webhook (`webhook.rb:44-47`). Only the last failed attempt counts
  toward auto-disable, which happens at 5 consecutive failures
  (`:28-42`); a success resets it.
- **SSRF guard** (`webhooks/url_guard.rb`): blocks `localhost`,
  `*.local`, `*.internal` and the listed IPv4/IPv6 ranges (including
  IPv4-mapped IPv6), refuses if **any** resolved address is blocked, then
  connects to the vetted address so a DNS rebind cannot redirect
  (`sender.rb:43-45`).
- **Admin** (`admin/webhooks_controller.rb`, admin role only): CRUD;
  `test` sends a `ping` event; `regenerate_secret`; the secret is shown
  once through `flash[:raw_secret]`; `webhook_deliveries#index` shows the
  newest 50.

**Prose defects (owner decision 2, which now leans to fixing):**
- `post.updated` fires on every autosave of a published post. The port
  emits it only for a non-autosave save.
- `comment.created` fires for unapproved fediverse comments
  (`comment.rb:19,40`), sending unmoderated text to third parties. The
  port emits it only for comments created approved.

## App-developer API
App code:
```swift
try await WebhookDispatcher.deliver(.subscriberCreated, SubscriberPayload(subscriber), on: db, queue: queue)

struct DeliverWebhookJob: Job {
    static var maxAttempts: Int { 3 }
    var webhookID: ObjectID; var event: WebhookEvent; var data: JSONValue; var deliveryID: UUID
    func perform(_ job: JobContext) async throws { /* sign, pinned POST, log, prune, count */ }
}
```

## Rails analogue / deliberate divergence
`Net::HTTP` with `ipaddr=` becomes AsyncHTTPClient with
`HTTPClient.Configuration.dnsOverride = [host: vettedIP]` (public in AHC
1.36.1, `HTTPClient.swift:842-848`; it keeps the hostname for TLS SNI and
certificate checks) and redirects disabled, one short-lived client per
delivery. DNS resolution is `getaddrinfo` in app code; Cumulus has no
resolver API. `X-Prose-Delivery` is a UUID stored in the job, stable
across retries (Prose used `job_id`; `JobContext` exposes no job id).
The guard is shared with draft 46. If owner decision 1 drops this draft
and keeps 46, 46 takes over the guard criteria.

## Acceptance Criteria
- [ ] `Webhook` and `WebhookDelivery` models; the secret is an encrypted
      field (15). Unknown events and non-http(s) URLs are validation
      errors. Tests.
- [ ] `UrlGuard` refuses every range in `url_guard.rb:15-20`, blocked
      names, IPv4-mapped IPv6 forms (`::ffff:127.0.0.1`), and a host
      where any one resolved address is blocked. Unit tests per range.
- [ ] Delivery connects to the vetted address: with an injected resolver
      and blocklist, a name answering a safe address then a blocked one
      (a rebind) is still delivered to the first, and the request carries
      the original `Host`. Test.
      Redirects are not followed. Tests.
- [ ] The signature is `sha256=` + hex HMAC-SHA256 over
      `"<timestamp>.<body>"`, verifiable by a receiver; the four headers
      are sent. Test that recomputes it.
- [ ] Each of the 9 events fires from the matching prose-swift path
      (status changes from admin saves and the scheduled-publish job;
      destroy of a published post; first subscribe; unsubscribe; comment
      create; approve). Drafts never emit `post.updated`/`post.deleted`.
      A test per event.
- [ ] Autosaves do not emit `post.updated`; unapproved comments do not
      emit `comment.created` (owner decision 2: fix). Tests.
- [ ] Three attempts with the queue's backoff; every attempt is logged;
      only the third failure increments `consecutiveFailures`; the fifth
      consecutive counted failure sets `active = false`; a success resets
      the count. The log is pruned to 100. Tests with a clock.
- [ ] Admin only (a writer is refused). `test` enqueues a `ping`;
      `regenerate_secret` replaces the secret. Tests.
- [ ] The raw secret is shown once, after create and after regenerate,
      and is never written to a cookie, a log or a job payload (ADR 0029
      §2: a signed cookie does not hide a value). It uses the same
      mechanism draft 35 settles for API tokens. Test.
- [ ] Manual check, recorded in the PR: a webhook to a request-bin
      receives a signed `ping`.

## Tests
prose-swift `AppTests` against a real Mongo; receivers are local test
servers reached through an injected resolver.

## Out of scope
- Payload versions, per-webhook custom headers, manual redelivery.
- A framework HTTP client with SSRF protection (draft 06 may propose it).
