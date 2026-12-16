# Issue #469: Port: outgoing webhooks — 9 events, HMAC-signed deliveries, SSRF guard with IP pinning, auto-disable

Planned 2026-12-16 against cumulus `master` 47b4ea8 (#439, #442 and #481
merged), prose-swift `master` f46546b (worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-469`, branch
`issue-469-webhooks`) and prose-rails c176ff7.

## Understanding

Port Prose's outgoing webhooks into **prose-swift**: two models, an SSRF
guard, a signed sender, a delivery job, a dispatcher, nine emit points and
an admin-only CRUD with a delivery log. Nothing is written in cumulus
except the ledger tick. prose-swift consumes Cumulus through
`path: "../cumulus"`, which is the main cumulus checkout
(`/Users/nwwatson/Projects/full-stack-vapor/cumulus`, on `master` 47b4ea8).

This is the first consumer of ADR 0073 (`EncryptedString`), so it is also
the PR that makes `ENCRYPTION_KEY` a variable production refuses to boot
without.

### Source read (plan against this, not the issue's summary)

`prose-rails/app/models/webhook.rb`
- `EVENTS`: `post.published post.updated post.deleted post.scheduled
  post.unpublished subscriber.created subscriber.deleted comment.created
  comment.approved`. `ping` is **not** in the list, so nobody can
  subscribe to it; only the admin's Test button sends it.
- `MAX_CONSECUTIVE_FAILURES = 5`, `DELIVERY_LOG_LIMIT = 100`.
- Validations, in this order: `url` presence, `events` presence,
  `url_is_http_or_https`, `events_are_known`. Messages:
  - "must be a valid http:// or https:// URL" (not `URI::HTTP`, blank
    host, or a parse error);
  - "must not point to a local, private, or reserved network address"
    (`UrlGuard.blocked_host?(uri.hostname)`; no DNS at validation);
  - "contains unknown event types: a, b".
- `record_delivery_result!(success:, response_code:, count_failure:)`:
  always sets `last_triggered_at` and `last_response_code`; success sets
  `consecutive_failures = 0`; a counted failure adds 1 and sets
  `active = false` at 5 or more. An uncounted failure changes no count.
- `prune_deliveries!`: deletes everything after the newest 100 by
  `attempted_at desc`.
- `regenerate_secret!` writes a new `SecureRandom.hex(32)`.
- Re-enabling `active` in the form does **not** reset
  `consecutive_failures`. A re-enabled webhook is disabled again by its
  next counted failure. Ported as is.

`webhook_delivery.rb`: `webhook_id`, `event`, `payload` (JSON),
`response_code`, `success`, `error_message`, `attempted_at`; index
`[webhook_id, attempted_at]`; `recent` is `attempted_at desc`.

`post/webhookable.rb`
- `after_update_commit` only. **A post created as published or scheduled
  emits nothing** (see "Interpretations" below).
- Status changed: `published` → `post.published`, `scheduled` →
  `post.scheduled`, `draft` → `post.unpublished`.
- Status unchanged and `published?` (the enum, not "live") →
  `post.updated`. Rails fires it for every `update`, changed or not.
  `restore_version!` (`post/versionable.rb:35`, an `update!`) fires it too.
- `after_destroy_commit`, if `published?` → `post.deleted`.

`subscriber.rb:20-37,51-56`: `subscriber.created` only for a new
subscriber, after the confirmation mail is enqueued; `subscriber.deleted`
from `unsubscribe!`, which returns early when already unsubscribed.
`unsubscribe!` has two callers: `unsubscribes_controller.rb:8` and the
SendGrid webhook processor (`webhook_processor.rb:38`, spam report and
unsubscribe events). Both emit.

`comment.rb:19,30-41`: `comment.created` after every create;
`comment.approved` from `approve!`, which returns early when already
approved.

Serializers (`app/services/webhooks/*_serializer.rb`), key order as
written:
- post: `id, title, slug, status, url, author, published_at, updated_at`
  (`url` is `post_url(slug:)`; `author` is `post.user&.display_name`;
  `published_at` is ISO 8601 or `null`);
- subscriber: `id, email, confirmed, created_at`;
- comment: `id, post_id, body, approved, author, created_at` (`body` is
  the raw Markdown; `author` is `identity&.name`).

`webhook_dispatcher.rb`: every active webhook subscribed to the event gets
one `DeliverWebhookJob`.

`deliver_webhook_job.rb`
- Returns without a log entry when the webhook is missing or inactive.
- Envelope `{event, timestamp: Time.current.iso8601, data}`, built anew on
  every attempt.
- Every attempt creates a `WebhookDelivery`, then prunes, then records the
  result with `count_failure: executions >= 3`.
- `retry_on DeliveryError, wait: :polynomially_longer, attempts: 3` with
  an **empty block**: after the third failure the error is swallowed. No
  failed job is left behind.

`webhooks/sender.rb`
- Not `URI::HTTP` → `DeliveryError "Webhook URL must be http or https"`.
- `http.ipaddr = UrlGuard.resolve!(host)`; timeouts open 5, read 10,
  write 10; no redirect is followed (Net::HTTP never follows).
- Headers: `Content-Type: application/json`, `User-Agent:
  Prose-Webhooks/1.0`, `X-Prose-Timestamp` (epoch seconds),
  `X-Prose-Signature: sha256=<hex HMAC-SHA256(secret,
  "<timestamp>.<body>")>`, `X-Prose-Event`, `X-Prose-Delivery`.
- Not 200–299 → `DeliveryError "Webhook endpoint returned <code>"` with
  the code. Any other error → `DeliveryError` with its message, no code.

`webhooks/url_guard.rb`
- Blocked names, case-insensitive, optional trailing dot: `localhost`,
  `*.localhost`, `*.local`, `*.internal`. A blank host is blocked.
- Ranges: `0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16
  172.16.0.0/12 192.0.0.0/24 192.0.2.0/24 192.168.0.0/16 198.18.0.0/15
  198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4 ::/128 ::1/128
  64:ff9b::/96 100::/64 2001:db8::/32 fc00::/7 fe80::/10 ff00::/8`
  (14 IPv4, 8 IPv6).
- `blocked_ip?`: an IPv4-mapped (`::ffff:a.b.c.d`) or IPv4-compatible
  (`::a.b.c.d`) IPv6 address is checked as its IPv4 address. Ruby's
  `ipv4_compat?` is false for `::` and `::1`, which the two `/128` ranges
  catch. An address that does not parse is blocked.
- `blocked_host?` strips `[` `]`, checks the names, then checks a literal
  IP. It does no DNS.
- `resolve!`: blocked host → "Webhook host is not allowed"; no address →
  "Webhook host could not be resolved"; **any** address blocked →
  "Webhook host resolves to a disallowed address"; else the **first**
  address. A literal resolves to itself.

`admin/webhooks_controller.rb` (`require_admin` on everything): index
newest first; `show` redirects to edit; create → edit with
`flash[:raw_secret]` and "Webhook created."; update → index, "Webhook
updated."; destroy → index, "Webhook deleted."; `test` enqueues a `ping`
with `{message: "This is a test delivery from Prose."}` and redirects to
the deliveries page, "Test event sent." (it enqueues even for an inactive
webhook; the job then does nothing); `regenerate_secret` → edit with the
flash secret, "Signing secret regenerated.".
`webhook_deliveries_controller.rb`: the newest 50.
`require_admin` (`concerns/authorization.rb`) redirects to
`admin_root_path` with "You are not authorized to perform this action.".
The sidebar shows "Webhooks" (icon `bolt`) only to an admin
(`layouts/_admin_sidebar_content.html.erb:68`).

Views: `app/views/admin/webhooks/{index,new,edit,_form}.html.erb`,
`app/views/admin/webhook_deliveries/index.html.erb`; strings in
`config/locales/en.yml:583-620` and `:1109-1114`, plus `shared.cancel`
"Cancel", `shared.delete` "Delete", `shared.are_you_sure` "Are you
sure?", `shared.active` "Active", `shared.never` "Never", `shared.ago`
"ago".

### Interpretations this plan is written against (flagged)

1. **A post created already published or scheduled emits no event**, as
   in Rails (`after_update_commit` only). The issue says "status changes
   from admin saves"; a create is not a change. Owner decision 2 listed
   two defects to fix and this is not one of them. If the owner wants the
   create to emit, it is one call in `Admin.PostsController.create`
   (`previous: nil`); do not add it without that decision. Record the
   question in the PR body.
2. **"Autosave" is told apart by a header the autosave controller
   sends**, `X-Prose-Autosave: 1`. The response branch (`FormOutcome`'s
   `json:`) is chosen by an `Accept` ranking that app code cannot ask for
   (`ErrorPagesMiddleware.prefersHTML` is internal), and "this save is an
   autosave" is the app's own fact, so the client states it. A **status
   change still emits** on an autosave: only `post.updated` is
   suppressed. Restoring a version of a published post emits
   `post.updated` (Rails does; it is not an autosave).
3. **`comment.created` only for a comment created approved.** Every
   comment prose-swift can create today is approved, so the rule's test
   is at the helper level; #473 (fediverse replies) is the first caller
   that creates one unapproved.
4. **Two fields differ from the issue's sketch**, with the same meaning:
   - `data` is stored as JSON **text** (`WebhookData`), not a
     `JSONValue`. Cumulus has no JSON value type, a job payload and a
     model are BSON, and BSON coding of a recursive JSON enum (and of
     `null`, which the post payload needs for `published_at`) is
     unprobed. Text is exact and makes the signed body byte-stable.
   - `deliveryID` is a `String` holding a UUID, not a `UUID`: BSON coding
     of Foundation's `UUID` is unprobed and the value is only ever a
     header.
5. **After the third failure the job returns normally** (Rails' empty
   `retry_on` block). Throwing a third time would park a failed job in
   the queue for every dead endpoint.
6. **`Cache-Control: no-store` on the secret's stream answer is not
   planned.** A write action cannot set a response header; that is
   cumulus #487, found by #462 and waived there by the owner. #469's
   criteria do not ask for the header. Add a comment on #487 naming the
   webhook secret as its second consumer. No workaround.

### AsyncHTTPClient: what is reachable (probed 2026-12-16)

Typechecked with `swiftc -typecheck -swift-version 6` (6.4.4, macOS)
against a sibling prose-swift build, AsyncHTTPClient 1.36.2. Not probed
on Linux.

- **With `import Vapor` alone:** `HTTPClient`, `HTTPClient.Configuration`
  (`dnsOverride`, `redirectConfiguration = .disallow`, `timeout`),
  `HTTPClient.Request` and the `EventLoopFuture` call
  `execute(request:).get()` typecheck. Vapor re-exports only
  `class HTTPClient` and `struct HTTPClientError`
  (`vapor/Sources/Vapor/Exports.swift:2-3`).
- **`HTTPClientRequest` does not** ("cannot find 'HTTPClientRequest' in
  scope"). The async API (`execute(_:timeout:)`,
  `response.body.collect(upTo:)`) needs `import AsyncHTTPClient`.
- prose-swift's `Package.swift` does not declare the product today. A
  SwiftPM target that imports a module it does not declare is relying on
  an accident of the build, so the import needs the declaration.

**This plan uses the async API and declares the product**, exactly as ADR
0074 decision 2 spells it (`from: "1.24.0"`, Vapor's floor; the package is
already resolved through Vapor, so no package is added and no pin moves).
The async API is the one that honours task cancellation (the queue cancels
a job at shutdown), takes a total deadline, and bounds the response body.
The `EventLoopFuture` API does none of the three.

What the declaration means under the dependency rule: CLAUDE.md's "adding
a dependency requires an ADR" governs Cumulus's graph, which does not
change. For prose-swift the accepted record is ADR 0074 decision 2. It was
written for #466; #469 relies on the same lines and whichever PR merges
first adds them. **State this in the PR body.** If the owner does not want
#469 to lean on ADR 0074, the fallback needs no manifest change: the
`import Vapor` path above, with `execute(request:deadline:)`. It loses
cancellation and the body bound; do not switch to it silently.

## Milestone

M5 ("Rails Prose can be turned off"), track E, epic #22; kept by owner
decision 1 (2026-12-15). The Prose need: Prose notifies third-party
services of nine site events through signed webhooks, and prose-swift has
none. It also resolves five `TODO(M5)` markers
(`Subscriber+Authentication.swift:89`, `Subscriber.swift:33-34`,
`UnsubscribeLink.swift:56-57`, `Comment.swift:21`,
`Comment+Moderation.swift:35-36`). Draft 46 (#473, ActivityPub) reuses the
guard.

## ADR Coverage

No new app-developer-facing framework API. Everything is app code on
accepted ADRs:

- **0073** — `EncryptedString`. Followed to the letter: the id is minted
  before the secret is encrypted; regenerate assigns a new
  `EncryptedString` and saves; the job decrypts with
  `job.application.cumulus.secrets`; the secret is never in the flash;
  `EncryptedString` is never a field of a form struct; the controller
  never decrypts for display.
- **0074** — outbound HTTP is app code; decision 2 is the
  `AsyncHTTPClient` product declaration (see above); decision 7 is the
  test shape (a stub server in the test process).
- **0070 decision 11 and its amendment of 2026-12-16** — the one-time
  reveal by Turbo Stream, with the plain wrapper as the stream target.
- **0063** (`FormOutcome.stream`), **0057** (`Member`), **0040** (`Job`,
  `maxAttempts`, `retryDelay`, `JobContext.attempt`/`now`), **0061**
  (`readonlyFields`), **0029 decision 2** (a signed cookie hides nothing),
  **0026** (deletes cascade nothing).
- **0072** does not apply: it is inbound signature verification.

Missing coverage: none that blocks. One judgment for the owner, stated
above: #469 leans on ADR 0074 decision 2 for the manifest line.

## Files to Touch

All paths are in the prose-swift worktree unless they start with
`cumulus:`.

### New

- `app/models/Webhook.swift` — `@Model("webhooks")`: `id`, `url`,
  `events: [String]`, `signingSecret: EncryptedString`, `active`,
  `consecutiveFailures`, `lastTriggeredAt: Date?`,
  `lastResponseCode: Int?`, timestamps. `WebhookEvent` (a `String` enum:
  the nine and `.ping`; `subscribable` is the nine). Validations,
  `readonlyFields`, `generateSecret()`, the `Create`/`Update` form
  structs, `recordDeliveryResult`, `pruneDeliveries`, `destroy(on:)`.
- `app/models/WebhookDelivery.swift` — `@Model("webhook_deliveries")`:
  `webhookID`, `event: String`, `payload: String` (JSON text),
  `responseCode: Int?`, `success`, `errorMessage: String?`,
  `attemptedAt`, timestamps; `Index(\.webhookID, \.attemptedAt)`.
- `app/models/WebhookPayloads.swift` — `PostPayload`, `SubscriberPayload`,
  `CommentPayload`, `PingPayload` (`Encodable`, explicit `CodingKeys` in
  Rails' snake case, dates as ISO 8601 strings) and `WebhookData` (the
  JSON text, made from any payload with `.sortedKeys`).
- `app/models/Post+Webhookable.swift` — the post events' rule
  (`webhookEvent(from:autosave:)`) and `emitWebhooks(...)`.
- `app/services/webhooks/UrlGuard.swift` — names, `Blocklist` (CIDR
  ranges, `.standard`), `isBlockedHost`, `isBlockedIP`, `resolve`.
- `app/services/webhooks/HostResolver.swift` — the `getaddrinfo` resolver
  and the `@Sendable (String) async -> [String]` type tests replace.
- `app/services/webhooks/WebhookSender.swift` — signature, request, pinned
  POST, `DeliveryError`.
- `app/services/WebhookDispatcher.swift` — `deliver(_:_:on:queue:)`.
- `app/config/OutgoingWebhooks.swift` — `Application.outgoingWebhooks`
  (resolver, blocklist, timeouts), in the storage pattern of
  `app/config/WebhookSignatures.swift`.
- `app/jobs/DeliverWebhookJob.swift` — the job.
- `app/filters/RequireAdmin.swift` — the admin-only filter. **Same file
  name, type name and body as prose-swift #444 and #446 add** (copy it
  from `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-444/app/filters/RequireAdmin.swift`;
  if one of them has merged by then, rebase and use theirs).
- `app/controllers/admin/WebhooksController.swift` —
  `Admin.WebhooksController`: index, new, create, show, edit, update,
  destroy, test, regenerateSecret.
- `app/controllers/admin/WebhookDeliveriesController.swift` — index.
- `app/config/admin_webhooks_routes.swift` — `adminWebhooks`,
  `adminWebhookTest`, `adminWebhookRegenerateSecret`,
  `adminWebhookDeliveries`.
- `app/views/admin/webhooks/index.html`, `new.html`, `edit.html`;
  `app/views/admin/webhook_deliveries/index.html`.
- `app/views/components/admin/webhook_form.html` (root
  `<div id="webhook_form">`), `webhook_secret_revealed.html`,
  `webhook_created.html`.
- `Tests/AppTests/Support/WebhooksTestDatabase.swift`,
  `Tests/AppTests/Support/WebhookReceiver.swift`.
- `Tests/AppTests/UrlGuardTests.swift`, `WebhookModelTests.swift`,
  `WebhookSenderTests.swift`, `DeliverWebhookJobTests.swift`,
  `WebhookEventsTests.swift`, `AdminWebhooksTests.swift`.

### Changed

- `Package.swift` — the `async-http-client` package (`from: "1.24.0"`,
  with ADR 0074's comment extended to name #469) and the
  `AsyncHTTPClient` product on `App` and `AppTests`.
- `app/config/configure.swift` — `Webhook.self` and
  `WebhookDelivery.self` in `app.cumulus.models`; `DeliverWebhookJob.self`
  in `app.cumulus.queue.jobs`;
  `try app.cumulus.secrets.configureEncryption()` right after
  `secrets.configure()`; `app.outgoingWebhooks = .standard(app)`.
- `app/config/routes.swift` — inside the authenticated admin group,
  `Group(before: RequireAdmin()) { … }` holding the four route values.
- `app/views/components/admin_sidebar.html` — "Webhooks" after "API
  Tokens" in System, inside `@if Current.user.value.role == .admin`.
- `app/helpers/AdminIcon.swift` — `case bolt`, Rails `ICONS["bolt"]`:
  `<path stroke-linecap="round" stroke-linejoin="round" d="M3.75 13.5l10.5-11.25L12 10.5h8.25L9.75 21.75 12 13.5H3.75z" />`.
- `app/javascript/controllers/autosave_controller.js` — the `request`
  call gains `headers: { "X-Prose-Autosave": "1" }`.
- `app/controllers/admin/AdminPostsController.swift` — `update` and
  `destroy` emit.
- `app/controllers/admin/AdminPostVersionsController.swift` — `restore`
  emits.
- `app/jobs/PublishScheduledPostsJob.swift` — emits `post.published`.
- `app/models/Subscriber+Authentication.swift` — `subscriber.created`.
- `app/models/UnsubscribeLink.swift` — `Subscriber.unsubscribe` takes a
  queue, emits when it claimed.
- `app/controllers/UnsubscribesController.swift`,
  `app/models/SendGridEvent.swift`,
  `app/controllers/SendGridWebhooksController.swift` — pass the queue.
- `app/controllers/CommentsController.swift` — `comment.created`.
- `app/models/Comment+Moderation.swift`,
  `app/controllers/admin/AdminCommentsController.swift` — `moderate`
  reports an approval; the controller emits `comment.approved`.
- `app/models/Subscriber.swift`, `app/models/Comment.swift` — the doc
  comments that say the webhooks are not ported.
- `.env.example`, `compose.yaml`, `bin/demo-m1`, `README.md` —
  `ENCRYPTION_KEY`; the `seeded:` line; an "Outgoing webhooks" section.
- Tests with pins that move (see Test Strategy):
  `Tests/AppTests/AdminLayoutTests.swift`,
  `AdminPostsViewTests.swift`, `AdminPostsTests.swift`, `SeedsTests.swift`,
  `ProductionSettingsTests.swift`, `Support/AdminScope.swift`, and every
  caller of a changed signature.
- `cumulus: docs/issues/m5/README.md` — tick the `#469` box (line 491)
  with the prose-swift PR link; add a box for each follow-up filed.

### Shared files other M5 sessions also edit (watch for conflicts)

| File | Line(s) | Who else |
|---|---|---|
| `app/config/configure.swift` | `app.cumulus.models`, `queue.jobs` | every model-adding port |
| `app/config/routes.swift` | the admin `Group` | #444, #446, every admin port |
| `app/filters/RequireAdmin.swift` | whole file | #444, #446 (identical: the second to merge keeps one copy) |
| `app/views/components/admin_sidebar.html` | System section | #446 and any admin port |
| `app/helpers/AdminIcon.swift` | new case + `switch` arm | any port adding a sidebar link |
| `Package.swift` | the AHC lines | #466 (identical lines) |
| `Tests/AppTests/AdminLayoutTests.swift` | whole-sidebar pins (two), `sidebarLinksOnlyWhatIsPorted` | every sidebar change |
| `Tests/AppTests/AdminPostsViewTests.swift` | two whole-sidebar pins | every sidebar change |
| `Tests/AppTests/AdminPostsTests.swift` | the write-route table (~line 790-817) | every new write route |
| `Tests/AppTests/SeedsTests.swift` | `seededLine`, `productionSeededLine` | every model-adding port |
| `bin/demo-m1` | `EXPECTED`, the exported secrets | every model-adding port |
| `Tests/AppTests/Support/AdminScope.swift` | the fixture user's role | #444/#446 if they test an admin-only link |
| `compose.yaml`, `.env.example`, `ProductionSettingsTests.required` | env list | #473 (also needs `ENCRYPTION_KEY`), #460, #466 |
| `README.md` | Admin and Deploy sections | every port |

## Order of Operations

Each step ends in something checkable. Steps 1–6 need no HTTP route.

0. **Set up.** In the prose-swift worktree: `git fetch origin && git
   rebase origin/master`. Confirm the main cumulus checkout is on
   `master` at 47b4ea8 or later (`git -C ../cumulus log -1 --oneline`).
   Start the private Mongo (Test Strategy, "Environment"). The worktree
   has no `.build`; the first build is cold.

1. **Manifest.** Add the AHC package and product (ADR 0074 decision 2's
   lines). Verify: `swift package resolve` leaves `Package.resolved`
   unchanged (async-http-client stays 1.36.2); `swift build` passes.

2. **`UrlGuard` and `HostResolver`.**
   - `Blocklist` is a list of CIDR ranges; `.standard` is the 22 above.
     Parse addresses with `inet_pton` (strict: `AF_INET` takes only a
     dotted quad). An IPv6 address whose first 80 bits are zero and next
     16 are `ffff` is checked as its last 4 bytes (IPv4); one whose first
     96 bits are zero and whose last 32 are neither 0 nor 1 likewise.
     Unparsable → blocked.
   - `isBlockedHost(_:blocklist:)`: blank → true; strip `[` `]`; the name
     rule (lowercase, drop one trailing dot, then `localhost`, or suffix
     `.localhost`, `.local`, `.internal` with at least one character
     before it); else a literal in a blocked range. Names are blocked
     whatever blocklist is injected.
   - `resolve(_:resolver:blocklist:) async throws(UnsafeURL) -> String`
     with Rails' three messages. A literal resolves to itself without
     calling the resolver.
   - `HostResolver.system`: `getaddrinfo(host, nil, AF_UNSPEC,
     SOCK_STREAM)`, each address rendered with `inet_ntop`, duplicates
     dropped, order kept, any failure → `[]`. It blocks, so it runs on
     `application.threadPool` (`runIfActive`), never on the cooperative
     pool.
   Verify: `UrlGuardTests`.

3. **`WebhookSender`.** `static func signature(secret:timestamp:body:)`
   is `"sha256=" + HMAC<SHA256>(key: secret's UTF-8, message:
   "<timestamp>.<body>").hex`. `post(to:body:secret:event:deliveryID:now:)`:
   - parse the URL (`URLComponents`; scheme `http`/`https`, non-empty
     host) else `DeliveryError("Webhook URL must be http or https")`;
   - `let address = try await UrlGuard.resolve(host, …)`; an `UnsafeURL`
     becomes a `DeliveryError` with its message and no code;
   - one `HTTPClient` for this delivery:
     `dnsOverride = [host: address]` when the host is not an IP literal,
     `redirectConfiguration = .disallow`,
     `timeout = .init(connect: .seconds(5), read: .seconds(10), write:
     .seconds(10))`, no proxy. **Shut it down on every path**
     (`try? await client.shutdown()` in both the success and the error
     branch; a client deallocated without shutdown traps in debug).
   - `execute(request, timeout: .seconds(30))` with no `logger` argument
     (AHC's disabled logger), then `body.collect(upTo: 64 * 1024)`.
   - 200–299 → the code. Anything else →
     `DeliveryError("Webhook endpoint returned <code>", responseCode:)`.
     A `CancellationError` is rethrown as is. Any other error →
     `DeliveryError(String(describing: error))`.
   The secret is only ever the HMAC key: it is in no header, no URL and
   no error text. Verify: `WebhookSenderTests`.

4. **Models.** `Webhook`, `WebhookDelivery`, payloads, `WebhookData`.
   - `validations`, in Rails' order: `.presence(\.url)`,
     presence of `events` ("can't be blank"), a `.custom` URL rule (skip
     when blank; the two messages; `UrlGuard.isBlockedHost` with
     `.standard`), a `.custom` events rule ("contains unknown event
     types: a, b", in submitted order).
   - `readonlyFields`: `\.consecutiveFailures`, `\.lastTriggeredAt`,
     `\.lastResponseCode`. An admin's `save` of a copy read earlier must
     not undo what a delivery wrote meanwhile (ADR 0061).
     `signingSecret` is **not** read-only: regenerate saves it.
   - `generateSecret()`: 32 CSPRNG bytes as 64 lowercase hex digits (as
     `ApiToken.generate` makes its bytes).
   - `recordDeliveryResult(success:responseCode:countFailure:now:on:)`
     writes with `updateAll`, never a full save: success →
     `consecutiveFailures = 0`; counted failure →
     `.increment(\.consecutiveFailures, by: 1)`, then a second
     conditional `updateAll` on `\.consecutiveFailures >= 5` setting
     `active = false`; all three set `lastTriggeredAt`,
     `lastResponseCode` and `updatedAt`.
   - `pruneDeliveries(keep: 100, on:)`:
     `WebhookDelivery.where(\.webhookID == id).sort(\.attemptedAt,
     .descending).skip(keep)`, each deleted (no query-wide delete until
     cumulus #506; mark it `TODO(#506)`).
   - `destroy(on:)`: the webhook first, then its deliveries.
   - `configure.swift`: both models, `configureEncryption()`.
   Verify: `WebhookModelTests`; `swift build`.

5. **`OutgoingWebhooks`, `WebhookDispatcher`, `DeliverWebhookJob`.**
   - `WebhookDispatcher.deliver(_ event:, _ payload:, on:, queue:)`:
     encode the payload once; for each
     `Webhook.where(\.active == true, .contains(\.events,
     event.rawValue))` enqueue a job with a fresh lowercase UUID string.
   - The job: `maxAttempts = 3`, default `retryDelay` (3 s, 18 s).
     `perform`:
     1. load the webhook; missing or inactive → return, no log;
     2. `try webhook.decrypt(\.signingSecret, with:
        job.application.cumulus.secrets)`; a failure propagates
        untouched (the queue retries and then parks it; its text names
        no value);
     3. body = `{"event":"<raw>","timestamp":"<ISO 8601 of job.now, UTC,
        whole seconds>","data":<the stored JSON text>}`. Both strings
        come from closed types (an enum's raw value, a formatter), so the
        body is assembled as text and is the same bytes on a retry
        except for the timestamp;
     4. send with `job.application.outgoingWebhooks`; `X-Prose-Timestamp`
        is `Int(job.now.timeIntervalSince1970)`;
     5. create the `WebhookDelivery` (`attemptedAt: job.now`), prune,
        record the result with `countFailure: job.attempt >=
        Self.maxAttempts`;
     6. on a `DeliveryError`: rethrow while `job.attempt <
        Self.maxAttempts`, else return. A `CancellationError` skips 5
        and propagates.
   - `configure.swift`: register the job; set `app.outgoingWebhooks`.
   Verify: `DeliverWebhookJobTests`.

6. **Emit points** (each a call after the write that succeeded; Cumulus
   has no after-write hooks, ADR 0040 decision 8).
   - `Post.webhookEvent(from previous: Status, autosave: Bool) ->
     WebhookEvent?` is pure: status changed → by the new status; else
     `.postUpdated` when published and not an autosave; else `nil`.
     `emitWebhooks(from:autosave:baseURL:on:queue:)` builds `PostPayload`
     (the author is the `Identity` named by `authorID`, `nil` when
     missing; `url` is the absolute post URL, built as
     `PostNotificationMailer` builds it) and dispatches.
   - `Admin.PostsController.update`: after
     `notifySubscribersIfNewlyPublished`, before
     `createVersionIfNeeded` (a failed version write must not lose the
     event), with `autosave: req.headers.first(name: "X-Prose-Autosave")
     != nil`. `create`: nothing (interpretation 1).
   - `Admin.PostsController.destroy`: keep the loaded post; after
     `destroy(on:)`, `post.deleted` when its status was `.published`.
   - `Admin.PostVersionsController.restore`: after the restore,
     `emitWebhooks(from: post.status, autosave: false, …)`.
   - `PublishScheduledPostsJob`: after `publish`, `emitWebhooks(from:
     .scheduled, autosave: false, baseURL:
     job.application.cumulus.baseURL, …)`.
   - `Subscriber.subscribeOrSignIn`: the new-subscriber branch, after the
     confirmation mail is enqueued.
   - `Subscriber.unsubscribe(_:now:on:queue:)`: when the conditional
     update matched 1, load the subscriber and dispatch
     `subscriber.deleted`. Both callers pass their queue
     (`UnsubscribesController.create`; `SendGridEvent.apply` gains a
     `queue:` parameter that `SendGridWebhooksController` fills).
   - `CommentsController.create`: after the create,
     `comment.emitCreatedWebhookIfApproved(author:on:queue:)`, which does
     nothing for `approved == false`.
   - `Comment.moderate` returns whether it **approved** the comment: for
     `approved: true` the update is conditional on `\.approved == false`
     and the answer is "matched 1", so two admins approving at once emit
     once. `Admin.CommentsController.update` dispatches
     `comment.approved` on true.
   - Remove the five `TODO(M5)` notes and the two "not ported" doc lines.
   Verify: `WebhookEventsTests`.

7. **Admin.** Routes file, `RequireAdmin`, controllers, views, sidebar
   link, icon.
   - Routes: `Resources(in: admin, index:new:create:show:edit:update:
     destroy:)` keyed by id; `Member(of: adminWebhooks, post: "test", …)`
     and `post: "regenerate_secret"`;
     `Get("admin/webhooks/:id/webhook_deliveries", …)`. The parameter is
     `:id`, not Rails' `:webhook_id`: routing-kit traps on two names for
     one position.
   - `create`: decode `Webhook.Create` (`url: String?`, `events:
     [String]?`; the form sends `url` and `events[]`); mint the id;
     generate the secret; encrypt for that id; `create`. Invalid →
     `.invalid(render(AdminWebhooksNew(…)))`. Valid →
     ```swift
     .stream(
         .replace("webhook_secret_reveal", AdminWebhookSecretRevealed(raw: secret)),
         .replace("webhook_form", AdminWebhookCreated(webhook: webhook)),
         orRedirect: Routes.adminWebhooks.editPath(webhook.id), alert: Self.createdNotShown)
     ```
     `AdminWebhookCreated` replaces the form (so it cannot be sent twice)
     with "Webhook created." and links to the edit page and the list.
     `createdNotShown`: "The webhook was created but its signing secret
     could not be shown. Regenerate the secret to see one."
   - `regenerateSecret`: load, generate, assign a new `EncryptedString`
     for the webhook's id, `save`; answer
     `.stream(.replace("webhook_secret_reveal", …), orRedirect: edit,
     alert: Self.regeneratedNotShown)` ("The signing secret was
     regenerated but could not be shown. Regenerate it again to see
     one.").
   - **The reveal markup (ADR 0070 amendment, #462's note):**
     ```html
     <div id="webhook_secret_reveal">
       <div data-turbo-temporary data-controller="clipboard" data-clipboard-text-value={ raw } class="…">
         <p …>Your webhook signing secret (copy it now — it won't be shown again):</p>
         … <code …>{ raw }</code> … <button type="button" data-action="clipboard#copy" …>Copy</button>
       </div>
     </div>
     ```
     The stream target is the plain wrapper. `data-turbo-temporary` is
     **only** on the box inside it. `new.html` and `edit.html` render
     `<div id="webhook_secret_reveal"></div>` empty. Copy the classes
     from `app/views/components/admin/token_revealed.html`.
   - `update`: decode `Webhook.Update` (`url`, `events`, `active: Bool`,
     the checkbox with `value="1"` as the post form's `featured`);
     `save`; → index, "Webhook updated.". Invalid → the edit page, 422.
   - `show` → 303 to edit. `destroy` → `webhook.destroy(on:)`, index,
     "Webhook deleted.". `test` → enqueue a `.ping` with `PingPayload`
     ("This is a test delivery from Prose."), → deliveries, "Test event
     sent.". An unknown id is a 404 everywhere.
   - Deliveries index: the webhook (404 if unknown), the newest 50.
   - Views: port the five ERB files with the strings listed above; the
     events list truncates at 50 characters as Rails' `truncate` does (47
     and `...`); badges and the empty state are inline spans, as
     `api_token_list.html` writes them; the Active checkbox and its help
     ("Automatically disabled after 5 consecutive delivery failures.")
     only on the edit form; submit labels "Create Webhook" / "Update
     Webhook"; the URL placeholder
     `https://example.com/webhooks/prose`.
   - Sidebar: the link only for an admin.
   Verify: `AdminWebhooksTests`; the moved pins.

8. **Production variable and docs.** `ENCRYPTION_KEY` in `compose.yaml`
   (`${ENCRYPTION_KEY:?set ENCRYPTION_KEY (openssl rand -hex 64)}`),
   `.env.example`, `ProductionSettingsTests.required`, `bin/demo-m1`
   (generate it separately: equal to `SECRET_KEY_BASE` is refused), the
   README's Deploy text and its key-loss note (ADR 0073 decision 7:
   regenerate each webhook's secret). README "Outgoing webhooks": the
   events, the headers, how a receiver verifies, retries and auto-disable,
   and the two fixed defects.

9. **Gate.** `swift format --in-place --recursive app Tests`, then
   `run-gated.sh 469-check env CUMULUS_TEST_MONGO_URL=… bin/check`.
   Because `Package.swift` changed and `getaddrinfo`/`inet_pton` come
   from Glibc on Linux, build and run the new suites once in a
   `swift:6.2-noble` container on its native filesystem (CI is off).

10. **Manual check, recorded in the PR body.** `cumulus dev` against the
    development database; create a webhook to a request-bin URL; press
    "Send Test Event"; confirm the bin received `ping` with the four
    headers and that the signature recomputes from the revealed secret
    (`printf '%s' "<ts>.<body>" | openssl dgst -sha256 -hmac <secret>`).
    Paste the headers with the secret and signature redacted.

11. **PRs.** prose-swift PR (body: `bin/check` result, the container
    result, the manual check, interpretation 1's question, the ADR 0074
    reliance, the #487 waiver). Then the cumulus PR: tick #469 in
    `docs/issues/m5/README.md`, add boxes for follow-ups filed. Remove
    the Mongo container.

## Test Strategy

Swift Testing, in prose-swift's `AppTests`. Mongo suites use the real
database and carry
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }`. No driver or HTTP client is mocked: the
receiver is a real server on a real socket.

### Environment

prose-swift's suites use fixed database names, and other M5 sessions run
at the same time, so this work gets its own server:

```sh
docker run -d --name mongo-469 -p 27036:27017 mongo:8 --wiredTigerCacheSizeGB 0.25
export CUMULUS_TEST_MONGO_URL=mongodb://localhost:27036/prose_swift_test
# heavy runs, at most two at once across all sessions:
/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 469-test swift test --filter <Suite>
/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 469-check bin/check
# when the PR is open:
docker rm -f mongo-469
```

Filter by the suite's **type name**. Use `SiteTestDatabase.*` (the
importer helpers are gone). `HTTP.base` is a stable `static let`. Any test
that builds a post form by hand must send `visibility`.

### Support

- `WebhooksTestDatabase` — one database per Mongo suite
  (`prose_swift_webhooks_test`, `…_webhook_model_test`,
  `…_webhook_delivery_test`, `…_webhook_events_test`), built as
  `ApiTokensTestDatabase.withApp` is: `SiteTestDatabase.withApp(database:
  dropping:)`, `configureServices`, the in-process `App db prepare`, the
  fixture site, `app.cumulus.queue.reset()`. A helper stores a webhook
  with a **known** secret (`EncryptedString(secret, for:
  \Webhook.signingSecret, of: id, with: app.cumulus.secrets)`), through
  `insert` when the URL must skip validation.
- `WebhookReceiver` — a second Vapor `Application` on `127.0.0.1`, port 0
  (the shape of cumulus's `Tests/CumulusMailTests/SendGridTestSupport.swift`;
  nothing is imported from cumulus's tests). It records each request's
  method, path, headers and raw body bytes behind a `Mutex`, answers a
  status the test sets, and has a `/redirect` route answering 302 to
  `/landed`. Shut down in every test.
- Injection: tests set `app.outgoingWebhooks` to a stub resolver (a
  `Mutex`-backed list of answers, counting calls) and a chosen
  `Blocklist`. The receiver is on loopback, which `.standard` blocks, so
  delivery tests pass a blocklist without `127.0.0.0/8`. The URL under
  test is `http://hooks.example.test:<port>/hook`: `.test` never resolves,
  so a request that arrives proves the pinned address was used.
- Clock: `app.cumulus.queue.performEnqueued(at:)` sets `JobContext.now`.
  A job enqueued by `enqueue` is stamped with the wall clock, so use
  `t0 = Date() + 60 s`, cut to whole milliseconds, then `t0 + 3` and
  `t0 + 21`.

### Suites and cases

`UrlGuardTests` (no Mongo)
- one parameterized case **per range**: an address inside each of the 22
  is blocked, and its neighbours just outside are not (for example
  `9.255.255.255`, `11.0.0.0`; `172.15.255.255`, `172.32.0.0`;
  `100.63.255.255`, `100.128.0.0`; `fbff::1`, `fe00::1`);
- IPv4-mapped (`::ffff:127.0.0.1`, `::ffff:10.0.0.1`,
  `::ffff:7f00:1`) and IPv4-compatible (`::127.0.0.1`) forms are
  blocked; `::ffff:93.184.216.34` is not; `::` and `::1` are blocked;
- names: `localhost`, `LOCALHOST.`, `a.localhost`, `printer.local`,
  `db.internal`, `x.internal.` blocked; `local`, `internal`,
  `example.com`, `notlocalhost` not; blank blocked; `[::1]` blocked;
- an unparsable address is blocked;
- `resolve`: every answer safe → the first; **any one** answer blocked →
  "Webhook host resolves to a disallowed address"; no answer → "Webhook
  host could not be resolved"; a blocked name → "Webhook host is not
  allowed" with the resolver never called; a literal → itself, resolver
  never called;
- the system resolver on numeric spellings that are not strict literals
  (`2130706433`, `127.1`, `0x7f.0.0.1`): whatever addresses come back are
  all refused by `.standard` (an empty answer is also a refusal). No
  network is needed.

`WebhookSenderTests` (no Mongo; receiver)
- `signature` known answer: secret `whsec_test_secret`, timestamp
  `1700000000`, body
  `{"event":"ping","timestamp":"2023-11-14T22:13:20Z","data":{"message":"This is a test delivery from Prose."}}`
  → `sha256=15b1dcd95e3bbe44f3d0394c849df97baf00f4e4f7ebf321592644314228e4dc`
  (computed with `openssl dgst -sha256 -hmac`);
- a delivery: the receiver's recorded body bytes equal the bytes sent;
  `X-Prose-Signature` equals the test's own HMAC over
  `"<X-Prose-Timestamp>.<recorded body>"`; `X-Prose-Timestamp`,
  `X-Prose-Event`, `X-Prose-Delivery`, `User-Agent: Prose-Webhooks/1.0`
  and `Content-Type: application/json` are present;
- **rebind**: the resolver answers `127.0.0.1` first and `10.0.0.5` on
  any later call, with a blocklist of `10.0.0.0/8`. The request arrives,
  its `Host` is `hooks.example.test:<port>`, and the resolver was called
  exactly once;
- a mixed-case host (`Hooks.Example.TEST`) still arrives (the
  `dnsOverride` key must match what AHC looks up);
- 302 → `DeliveryError` with code 302 and `/landed` never requested;
- 500 → "Webhook endpoint returned 500", code 500; 204 → success;
- a closed port → a `DeliveryError` with no code;
- `ftp://…` and a URL with no host → "Webhook URL must be http or https",
  nothing sent;
- with `.standard`, a URL to the receiver's `127.0.0.1` is refused and the
  receiver sees nothing.

`WebhookModelTests` (Mongo)
- valid create; the raw document's `signingSecret` starts `v1:` and the
  secret's bytes are nowhere in it;
- messages, each exact: blank URL; `ftp://x`; `http://`; `not a url`;
  `http://localhost/x`, `http://10.0.0.1/x`, `http://[::1]/x`,
  `http://[::ffff:127.0.0.1]/x`, `http://printer.local/x` (the reserved
  message); no events; `["post.published", "bogus", "ping"]` → "contains
  unknown event types: bogus, ping"; nothing is written;
- `recordDeliveryResult`: uncounted failure keeps the count; five counted
  failures → 5 and `active == false` exactly at the fifth; a success → 0
  and leaves `active` alone; `lastTriggeredAt`/`lastResponseCode` set
  each time, the code cleared by a failure with none;
- a `save` of a copy read before a counted failure does not undo the
  count (`readonlyFields`);
- `pruneDeliveries`: 105 with distinct `attemptedAt` → the newest 100;
- `destroy` removes the webhook's deliveries and no other webhook's;
- `generateSecret`: 64 lowercase hex, two calls differ.

`DeliverWebhookJobTests` (Mongo; receiver; clock)
- success: one request, one delivery (`success`, 200, `attemptedAt ==
  job.now`), `consecutiveFailures == 0`, no job left;
- **three attempts**, receiver answering 500: drain at `t0` throws the
  `DeliveryError`, 1 delivery, count 0; drain at `t0 + 2` runs nothing;
  at `t0 + 3` throws, 2 deliveries, count 0; at `t0 + 21` does **not**
  throw, 3 deliveries, count 1, and
  `queue.enqueued(DeliverWebhookJob.self)` is empty;
- `X-Prose-Delivery` is the same on all three attempts, and differs
  between two webhooks receiving one event;
- with `consecutiveFailures` at 4, an exhausted event → 5,
  `active == false`; a later `WebhookDispatcher.deliver` enqueues nothing
  for it;
- fail then succeed on the retry: count stays 0, 2 deliveries;
- a success with the count at 3 → 0;
- 100 deliveries stored, one more attempt → still 100, the oldest gone;
- missing webhook, and inactive webhook: no request, no delivery, no
  throw;
- a refused host (the resolver answers a blocked address): a failed
  delivery with "Webhook host resolves to a disallowed address", no code,
  nothing received;
- the envelope: `event`, `timestamp` (ISO 8601 of `job.now`), `data`
  equal to the payload by key;
- a stored secret that does not decrypt (the field overwritten with
  `"abc"`): the job throws `DecryptionFailed`, nothing is sent;
- the raw job document (through `db.mongo`) contains no secret.

`WebhookEventsTests` (Mongo; one webhook subscribed to all nine; assert
with `queue.enqueued(DeliverWebhookJob.self)`), one test per event and
the negatives:
- `post.published`: admin form save draft → published; and
  `PublishScheduledPostsJob` (`queue.runRecurring(at:)` then inspect);
- `post.scheduled`: draft → scheduled; `post.unpublished`: published →
  draft;
- `post.updated`: a browser save of a published post; restoring a
  version of a published post;
- `post.deleted`: destroying a published post;
- **drafts**: a save and a destroy of a draft enqueue nothing;
- **autosave**: the same save with `X-Prose-Autosave: 1` and
  `Accept: application/json` enqueues no `post.updated`; an autosave
  that changes the status still enqueues the status event;
- creating a post as published enqueues nothing (interpretation 1; name
  the test so a later decision flips one assertion);
- `Post.webhookEvent(from:autosave:)` as a table over every status pair
  and both autosave values (no Mongo needed);
- `subscriber.created`: first subscribe enqueues one; the same address
  again enqueues none;
- `subscriber.deleted`: `POST /unsubscribe` enqueues one, a second POST
  none; a SendGrid `spamreport` for a real delivery enqueues one;
- `comment.created`: a posted comment enqueues one; the helper called for
  a stored `approved: false` comment enqueues none;
- `comment.approved`: approving a pending comment enqueues one;
  approving an approved one and rejecting enqueue none;
- payload shapes: each payload's JSON keys and values (post `url` is
  `http://prose.test/posts/<slug>`, `published_at` is `null` for a post
  with none, ids are hex strings);
- an inactive webhook and one not subscribed to the event get no job;
- with no webhook stored, each path enqueues no `DeliverWebhookJob`.

`AdminWebhooksTests` (Mongo; `AdminBrowser`, with a writer signed in as
`AdminApiTokensTests` does it)
- **writer refused**: every route (index, new, create, show, edit,
  update, destroy, test, regenerate_secret, deliveries) answers 303 to
  `/admin` with "You are not authorized to perform this action." and
  changes nothing; a signed-out visitor goes to sign-in; writes without
  the form token are refused;
- **create reveals once** (Turbo Stream `Accept`, `RecordingLog`
  installed): the stream holds a `replace` for `webhook_secret_reveal`
  with one 64-hex secret and a `replace` for `webhook_form`; the secret
  decrypts from the stored field; it is in no `Set-Cookie`, no log entry
  (`RecordingLog.texts` at `.trace`), not in the raw `webhooks` document;
  the next GET of the edit page does not contain it;
- **markup pin**: the stream's target opens `<div
  id="webhook_secret_reveal">` with no `data-turbo-temporary`, and the
  box inside it carries `data-turbo-temporary`; `new` and `edit` render
  the empty plain wrapper;
- **without Turbo**: create answers 303 to the edit page with
  `createdNotShown`; the secret is in no answer and no cookie; the
  webhook exists;
- invalid create: 422, the messages, nothing stored;
- **regenerate**: the stream reveals a secret different from the first;
  the stored ciphertext changed; a delivery made afterwards verifies
  with the new secret and not the old; without Turbo, the alert;
- **test**: enqueues one job with event `ping` and the message; the raw
  job document holds no secret; redirects to the deliveries page with
  "Test event sent.";
- update: URL, events and Active saved, → index with "Webhook updated.";
  unchecking Active stores false; an unknown event is 422;
- destroy removes the webhook and its deliveries;
- index: newest first, Active/Disabled badge, "Never" and "… ago",
  truncated events, the empty state;
- deliveries: 51 stored → the newest 50, with Success/Failed and "No
  response"; an unknown id is 404;
- escaping: a URL with `<` `&` `"` is escaped in the list and the form.

### Existing tests that change, and why none is a regression

- `AdminLayoutTests` (the two whole-sidebar pins and
  `sidebarLinksOnlyWhatIsPorted`) and `AdminPostsViewTests` (two
  whole-sidebar pins): `AdminScope`'s fixture user is an admin, so the
  Webhooks link is added after API Tokens. Add a writer case showing no
  link (`AdminScope.run` gains a `role:` parameter, default `.admin`).
- `AdminPostsTests`' write-route table: six new lines after the
  `api_tokens` pair, in registration order (`POST /admin/webhooks`,
  `PATCH`/`PUT`/`DELETE /admin/webhooks/:id`,
  `POST /admin/webhooks/:id/test`,
  `POST /admin/webhooks/:id/regenerate_secret`).
- `SeedsTests`' two `seeded:` strings and `bin/demo-m1`'s `EXPECTED`:
  `, webhooks 0, webhook_deliveries 0` at the models' position.
- `ProductionSettingsTests.required` gains `ENCRYPTION_KEY`.
- Callers of `Subscriber.unsubscribe`, `SendGridEvent.apply` and
  `Comment.moderate` (13 call lines in `Tests/AppTests` today): pass the
  queue; behaviour is unchanged where no webhook exists.
- Any test or script that boots a non-development, non-testing
  environment through `configureServices` now needs `ENCRYPTION_KEY`
  beside `SECRET_KEY_BASE`: grep `Tests` and `bin` for `SECRET_KEY_BASE`.

No golden files, no generator tests and no cumulus tests are involved.

## Non-Goals

- **No framework code.** No resolver, HTTP client, SSRF guard, JSON value
  type or job id in any Cumulus target. A gap found on the way is filed
  in cumulus and the port stops there; it is not worked around.
- **No workaround for `Cache-Control: no-store`** (a path-matching
  middleware, a `PostRoute`): it stays with cumulus #487.
- No event on post create (interpretation 1) without the owner's word.
- No payload versions, per-webhook custom headers, or manual redelivery
  (the issue's out-of-scope list).
- No resetting of `consecutiveFailures` when an admin re-enables a
  webhook; Rails does not.
- No shared `HTTPClient` for deliveries and no change to
  `app.http.client.shared`: `dnsOverride` is per client, and a shared one
  would pin every host for every caller.
- No DNS lookup at validation time, and no validation of the port.
- No use of the guard by ActivityPub here; #473 picks it up.
- No emit from the REST API or MCP paths (#463, #464 are not ported);
  they call `emitWebhooks` when they land.
- No masking form for the secret, no "show secret again": it is never
  decrypted for display (ADR 0073 decision 5).
- No edit to any accepted ADR, and no edit to cumulus's
  `docs/demos/m2–m4` scripts.
- No refactor of `Post.destroy`, `notifySubscribersIfNewlyPublished` or
  the sidebar into a generic "after write" mechanism.
- Do not put `RequireAdmin` anywhere but `app/filters/RequireAdmin.swift`
  or change its body from #444/#446's.

## Risks

- **`dnsOverride` and `Host`.** AHC's `applyDNSOverride` looks the URL
  host up exactly and builds the connection target from the override.
  The issue says the original name is kept for `Host`, SNI and
  certificate checks; only `Host` over plain HTTP is tested here (the
  receiver has no TLS). If the rebind test shows `Host` is the IP, or the
  mixed-case test never arrives, stop and report: do not set `Host` by
  hand and move on. HTTPS behaviour is covered by the manual check only.
- **Literal detection must agree with AHC's.** The override is skipped
  for an IP literal. AHC decides "literal" with
  `SocketAddress(ipAddress:)` (`inet_pton`); the guard must use the same
  strictness, or a host could be vetted as one address and connected as
  another. The numeric-spelling tests cover this.
- **`getaddrinfo` has no timeout** (Rails passes 5 s) and cannot be
  cancelled. A stuck resolver holds one thread-pool thread and one of the
  queue's three slots until the OS gives up. Accepted for M5; say so in
  the type's docs.
- **`ENCRYPTION_KEY` becomes required in production** with this PR.
  `compose.yaml`, `bin/demo-m1` and `ProductionSettingsTests` move in the
  same commit. cumulus's `docs/demos/m2`, `m3` and `m4` scripts export
  only `SECRET_KEY_BASE` for prose-swift's compose; if they run against
  prose-swift `master` they will stop booting. Check whether they pin a
  ref and report it; do not edit them here.
- **Linux.** `inet_pton`, `getaddrinfo` and `sockaddr` layouts differ
  between Darwin and Glibc (`sin_len`, `SOCK_STREAM`'s type). The probes
  above ran on macOS only. Step 9's container run is the proof.
- **Shared pins.** Six test files and `bin/demo-m1` hold lines other
  sessions also move (table above). Rebase on `origin/master` before
  `bin/check`, and expect to re-edit the sidebar pins and the `seeded:`
  strings.
- **A full `save` on regenerate** writes `url`, `events` and `active` from
  the copy just loaded. A delivery that auto-disables the webhook between
  that load and the save is undone. The window is one request; accepted.
- **Queue load.** Each event costs one query on `webhooks` in the request
  path (a comment, a subscribe). The collection is tiny and unindexed;
  no index is planned.
- **Delivery throughput.** A dead endpoint holds a queue slot for up to
  30 s per attempt, three times. With the default concurrency of 3, three
  slow webhooks delay mail jobs. Accepted; note it in the README.
- **Cold build.** The worktree has no `.build`; the first `swift build`
  is minutes and must go through `run-gated.sh`.
- **Response body.** Capped at 64 KiB by `collect(upTo:)`; a larger body
  is a failed delivery with AHC's error text. Rails reads the whole body.

## Complexity Assessment

**high** — about 25 new files and 20 changed ones across models, a
security-sensitive guard with 22 ranges and three address forms, a pinned
outbound client on a new product import, a retrying job with counted
failures, nine emit points threaded through seven existing write paths
(three with signature changes), an admin CRUD with a one-time secret
reveal, a new required production variable, and test support (a real
receiver, an injected resolver, a stepped clock) that does not exist in
prose-swift yet. It agrees with the issue's `complexity:high`.
