# Issue #468: Port: SendGrid event webhook (ECDSA-verified) and newsletter open/click/bounce analytics

## Understanding

This is **app code in prose-swift**. The work happens in the worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-468` (branch
`issue-468-sendgrid-webhook`, cut from prose-swift `origin/master` f3a9753).
The cumulus PR for this issue only adds this plan, ticks #468 in
`docs/issues/m5/README.md` and closes the issue. The prose-swift PR merges
first.

Five things are ported, all pulled by the `TODO(M5)` markers the issue lists:

1. **Sending.** Each campaign mail carries `newsletter_id` and
   `subscriber_id` (hex ObjectIDs) as `Mail.metadata`, and turns open and
   click tracking on (`Mail.tracking`), per ADR 0078.
2. **The model.** `NewsletterDelivery` gains `openedAt`, `clickedAt`,
   `bouncedAt` and `openCount`.
3. **The webhook.** `POST /webhooks/sendgrid`, verified with ADR 0072's
   `WebhookSignature.sendGrid`, failing closed when no key is configured
   (owner decision 2). Events update the delivery row or unsubscribe the
   subscriber.
4. **Analytics.** The newsletter show page gets Prose's four stat cards and
   three more delivery-log columns.
5. **Segments.** The `engagement` criterion (`active` / `inactive`), in the
   form and in the resolver.

### Sources read

Rails Prose at `/Users/nwwatson/Projects/full-stack-vapor/prose-rails`
(c176ff7):

- `app/controllers/webhooks/sendgrid_controller.rb`
- `app/services/email_service/sendgrid/webhook_processor.rb`
- `app/services/email_service/sendgrid.rb`
- `app/queries/newsletter_analytics_query.rb`
- `app/queries/concerns/time_bucketing.rb` (`percentage`)
- `app/queries/segment_subscribers_query.rb`
- `app/models/segment/criteria_builder.rb`
- `app/views/admin/newsletters/show.html.erb`
- `app/views/admin/shared/_stat_card.html.erb`
- `app/views/admin/segments/_form.html.erb:73-85`
- `config/locales/en.yml:463-467`
- `db/structure.sql:146-155`
- `test/services/email_service/sendgrid/webhook_processor_test.rb`
- `test/controllers/webhooks/sendgrid_controller_test.rb`

Framework (cumulus master, 22c495e): ADR 0072, ADR 0078, ADR 0066,
`Sources/CumulusCore/Security/WebhookSignature.swift`,
`Sources/CumulusTesting/WebhookTestSignature.swift`,
`Tests/CumulusCoreTests/WebhookRequestTests.swift`,
`Sources/CumulusMail/Mail.swift`, `Sources/CumulusData/Condition.swift`,
`Query+Terminals.swift`, `Query+Update.swift`.

### Where the ADRs override the issue body

The issue's own "Changes from the accepted M5 ADRs" section says the ADRs
win. Applied here:

- The call site is
  `req.verifiedWebhookBody(req.application.webhookSignatures.sendGrid)`.
  `SendGridSignature` and `req.cumulus.config` do not exist.
- **No timestamp window.** The criterion "a timestamp outside draft 14's
  tolerance is 401" is dropped. A test pins the opposite: a correctly signed
  request with a two-day-old timestamp is accepted.
- **No dedupe on `sg_event_id`** (owner, 2026-12-15).
- **The boot warning comes from `configureWebhooks`, whatever the mail
  provider** (not "when the mail provider is SendGrid").
- **"Test with the file delivery that the outbox shows them" cannot be done
  as written.** ADR 0078 decision 3: `FileDelivery` writes neither metadata
  nor tracking. The test reads `sent.mail.metadata` and `sent.mail.tracking`
  from the recording outbox (`app.cumulus.mail.recording()`), which is what
  every prose-swift mail test already uses.
- **Ids are read at the top level of each event only.** Prose reads
  `unique_args` first, then the top level
  (`webhook_processor.rb:13-14`). ADR 0078 ("Rails analogue", last bullet,
  and Consequences) records that a personalization's `custom_args` arrive at
  the top level and that the port reads the two keys there. An event that
  carries the ids only under `unique_args` is skipped, and a test pins that.
  Note that Prose's own tests use `unique_args`; they are not copied.
- **Tracking must be switched on.** The issue body does not say so. Without
  `mail.tracking = [.opens, .clicks]` SendGrid never sends `open` or
  `click`, and two of the four cards stay at zero (ADR 0078).

### Decision: `configureWebhooks` covers SendGrid only for now

prose-swift has no Stripe code at all (no route, no controller, no
setting). ADR 0072's sample `configureWebhooks` reads both
`STRIPE_WEBHOOK_SECRET` and `SENDGRID_WEBHOOK_VERIFICATION_KEY`, but the
same ADR assigns the Stripe route and controller to #460 (its "Stripe
(#460)" sample and its Consequences section). This plan builds the SendGrid
half and leaves a one-line extension point for #460:

- `WebhookSignatures` has one member now, `sendGrid`. #460 adds `stripe`.
- `configureWebhooks` warns by looping over `(name, signature)` pairs, so
  #460 adds one pair.
- Every value is read through a trimming `setting` helper (blank is unset),
  the same rule `configureMail` uses. ADR 0072 decision 5 allows this:
  "`configureWebhooks` may trim, as `configureMail`'s `setting` does".

Reasons for not storing the Stripe verifier now:

- The warning text is "… is not set; its webhook refuses every event". With
  no Stripe route that sentence would be printed on every boot about a
  webhook that does not exist.
- `.env.example`, `compose.yaml` and the README would document a variable
  nothing uses (CLAUDE.md prime directive 2).
- The #441 follow-up asks that "the route then refuses every request" for
  Stripe. That cannot be tested without #460's route.

**What happens to the Stripe items in the #441 follow-up comment on #468:**
they are carried to #460 as a comment (Order of Operations, step 13). The
trailing-newline item is half-solved here already, because #460 will read
its secret through the same trimming helper.

If the owner prefers both now, the delta is small: add
`stripe: .stripe(secret: setting("STRIPE_WEBHOOK_SECRET"))` and its pair,
document the variable, and add two Mongo-free tests (unset warns; a secret
with a trailing newline verifies a `WebhookTestSignature.stripe` header
signed with the clean secret). Say so at the plan gate.

### Small divergences from Prose, chosen here

- **Malformed batches.** Prose answers 400 only for unparseable JSON. A
  top-level JSON scalar (`"x"`, `3`, `null`) or a non-object array element
  raises `NoMethodError` in Prose, which is a 500 that SendGrid retries for
  24 hours. The port answers 400 for a top-level value that is neither an
  array nor an object, and skips array elements that are not objects.
  SendGrid sends neither shape.
- **Non-string ids** (a number, an object) are read as missing, so the
  event is skipped and the batch continues.
- **An unknown `engagement` value** posted to the segment form is stored as
  no filter. Prose stores the string and its query ignores it
  (`segment_subscribers_query.rb:66-67`). The result is the same audience.
- **Analytics are counted from the rows the action already loads.** Prose
  runs four `COUNT` queries and also loads every delivery for the log. The
  port's `show` loads the deliveries once and counts in memory.
- **Delivery-log date format.** Prose prints all four columns with
  `l(time, format: :short)` (`"%b %d, %H:%M"`). The port's existing Sent
  column prints `shortDate` (`Dec 16, 2026`). The three new columns use the
  same helper as the Sent column so the row is consistent. The Sent column
  is not changed here.

### Framework gaps

**None found.** Each framework call the port needs exists on cumulus master:
`verifiedWebhookBody`, `WebhookSignature.sendGrid(publicKey:)`,
`WebhookKeyError`, `WebhookTestSignature.sendGrid`, `PostRoute` in
`Group(formToken: .skip)` returning `HTTPStatus`, `Mail.metadata`,
`Mail.tracking`, `FieldUpdate.increment`, `!= nil` on an optional field,
`Condition.or`, `.in` / `.notIn`, `count(groupedBy:on:)`.

One thing is **unverified** and is a named check in step 2: an optional
`String`-raw enum inside an `@Embedded` struct (`Criteria.engagement`). The
only precedents are a non-optional enum in `Criteria` and optional scalars.
If it does not compile or does not round trip, that is a framework gap:
stop, file it in `nwwatson/cumulus` (`kind:gap`, `area:data`), and do not
store the value as a `String?` to get around it.

### Needs the owner

The last acceptance criterion ("a SendGrid test event posted from the
SendGrid console updates a delivery") needs a live SendGrid account and a
public URL. It cannot be done in an agent session. Step 12 says how the PR
records it. ADR 0072 decision 10's named check for #468 (the 768 KB batch
size) has the same problem and is handled in the same step.

## Milestone

M5 ("Rails Prose can be turned off"), track E. The Prose need is newsletter
analytics: prose-swift sends campaigns and records one `NewsletterDelivery`
per recipient, but nothing about what happened to the mail. Prose's admin
shows opens, clicks and bounces per newsletter and lets a segment target
engaged readers. Both read fields that only SendGrid's event webhook fills.
The feature inventory row is `docs/issues/m5/README.md:132` ("SendGrid
events").

## ADR Coverage

**No new app-developer-facing API.** Everything is app code written against
accepted ADRs:

- **ADR 0072** (inbound webhook signatures): the verifier, the
  `configureWebhooks` / `WebhookSignatures` app-code shape, the route group,
  the controller shape, fail-closed, 401 with no reason, the boot refusal on
  a malformed key, no SendGrid freshness window, no dedupe.
- **ADR 0078** (`Mail.metadata`, `Mail.tracking`): the mailer change, the
  `NewsletterMailMetadata` key enum, top-level ids in events.
- **ADR 0066** (`FieldUpdate.increment`): the atomic `openCount`.
- **ADR 0044 / 0048**: `PostRoute` in `Group(formToken: .skip)`.
- **ADR 0054**: the id-list conditions the engagement filter uses.
- **ADR 0027**: flat form field names; a blank select value arrives as nil.

## Files to Touch

### prose-swift (`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-468`)

App:

- `app/config/WebhookSignatures.swift` — **new.** `struct WebhookSignatures:
  Sendable { var sendGrid: WebhookSignature }` and the
  `Application.webhookSignatures` storage accessor, as ADR 0072 writes it
  (the getter traps with "configureWebhooks(_:) was not called in
  configure(_:)").
- `app/config/configure.swift` — add
  `configureWebhooks(_:environment:)`; call it from `configureServices`
  before `app.cumulus.routes(Routes.self)`; hoist `configureMail`'s nested
  `setting` into one file-level helper both functions use.
- `app/config/routes.swift` — a top-level
  `Group(formToken: .skip) { PostRoute("webhooks/sendgrid", SendGridWebhooksController.create) }`
  with no filters, placed after the admin group and before `Get("up", …)`.
  Written in `body` only: nothing links to it.
- `app/controllers/SendGridWebhooksController.swift` — **new.** The ADR 0072
  action: verify, decode, apply each event, answer 200; 400 when the batch
  does not decode. Internal (not `private`), returning the concrete
  `HTTPStatus`.
- `app/models/SendGridEvent.swift` — **new.** The lenient event type,
  `decodeBatch(_:)`, and `apply(now:on:)`. Rails analogue:
  `EmailService::Sendgrid::WebhookProcessor`.
- `app/models/NewsletterDelivery.swift` — the four fields, the atomic
  recording methods, and the doc comment without its `TODO(M5)`.
- `app/models/NewsletterAnalytics.swift` — **new.** A pure value built from
  `[NewsletterDelivery]`: four counts and three rates as text. Rails
  analogue: `NewsletterAnalyticsQuery` with `TimeBucketing#percentage`.
- `app/mailers/NewsletterMailMetadata.swift` — **new.** The two key names,
  used by the mailer and by `SendGridEvent`'s coding keys (ADR 0078).
- `app/mailers/NewsletterMailer.swift` — `campaign` sets `metadata` and
  `tracking`.
- `app/jobs/SendNewsletterJob.swift` — remove the doc comment's "Not
  ported" paragraph (the ids travel as mail metadata); pass `job.now` to
  `targetSubscribers`.
- `app/models/Newsletter.swift` — doc comment only: remove the analytics
  `TODO(M5)` (lines 20-21).
- `app/models/Newsletter+Sending.swift` — `targetSubscribers` gains
  `now:` and calls the async resolver.
- `app/controllers/admin/NewslettersController.swift` — `show` builds
  `NewsletterAnalytics` and passes it; doc comment loses its `TODO(M5)`.
  `editPage` passes nothing new (it already has a `db`).
- `app/views/admin/newsletters/show.html` — four stat cards; Opened,
  Clicked and Bounced columns.
- `app/views/components/admin/stat_card.html` — **new.** Label, value,
  optional note, test id. Rails analogue: `admin/shared/_stat_card`.
- `app/models/Segment.swift` — `Criteria.engagement`, the `Engagement`
  enum with Prose's option texts, `Draft.engagement`, `apply`, the async
  resolver, `subscriberCount`, and the doc comments without their two
  `TODO(M5)` markers.
- `app/controllers/admin/SegmentsController.swift` — `show` calls the async
  resolver.
- `app/views/components/admin/segment_fields.html` — the Engagement select
  and its help line.
- `.env.example` — document `SENDGRID_WEBHOOK_VERIFICATION_KEY` (optional;
  unset means the webhook refuses every event).
- `compose.yaml` — pass it through to the app service as
  `${SENDGRID_WEBHOOK_VERIFICATION_KEY:-}`, with a comment.
- `README.md` — a row in the mail variable table, and a short "SendGrid
  event webhook" paragraph: the URL, where the key comes from in SendGrid's
  dashboard, that an unset key refuses every event and warns at boot, that
  a malformed key refuses boot.

Tests:

- `Tests/AppTests/SendGridWebhookTests.swift` — **new.** The request suite
  (Mongo).
- `Tests/AppTests/WebhookSettingsTests.swift` — **new.** The boot tests the
  #441 follow-up asks for (no Mongo).
- `Tests/AppTests/NewsletterAnalyticsTests.swift` — **new.** The rounding
  table (no Mongo).
- `Tests/AppTests/NewslettersTests.swift` — metadata and tracking on the
  campaign mail; the show page's cards and columns.
- `Tests/AppTests/SubscribersTests.swift` — one assertion that a
  confirmation mail has no metadata and no tracking.
- `Tests/AppTests/SegmentResolveTests.swift` — call sites move to the async
  resolver; the engagement cases.
- `Tests/AppTests/AdminAudienceTests.swift` — the test at line 460 flips.
- `Tests/AppTests/AdminPostsTests.swift` — `onlyThePostsRoutesWrite` gains
  `"POST /webhooks/sendgrid"` at its registration position.
- `Tests/AppTests/ProductionSettingsTests.swift` — one test that
  `compose.yaml` passes the webhook key to the app.
- `Tests/AppTests/Support/AdminAudienceTestDatabase.swift` — add
  `NewsletterDelivery.self` to the dropped collections, because the resolver
  tests now seed deliveries.

### cumulus (this repo)

- `docs/plans/issue-468.md` — this plan.
- `docs/issues/m5/README.md` — tick `#468` (line 486); add a box for the
  follow-up issue from step 12 if one is filed.
- `.claude/agent-memory/issue-planner/` — the planner's notes (versioned on
  purpose; stage explicit paths).

## Order of Operations

Run every prose-swift command from
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-468`. Tests use the
private Mongo container:
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27025/prose_swift_test`.

0. **Check the framework checkout and the baseline.**
   - prose-swift's `Package.swift` depends on `path: "../cumulus"`, which is
     the main checkout `/Users/nwwatson/Projects/full-stack-vapor/cumulus`.
     Check that it is at or past 22c495e:
     `git -C ../cumulus merge-base --is-ancestor 22c495e HEAD && echo ok`.
     If not, stop and report. Never check out a branch there or edit it: it
     is shared with other sessions.
   - `git fetch origin && git rebase origin/master` in the prose-swift
     worktree (other M5 port PRs are merging).
   - Run `bin/check` once before changing anything. If the baseline is red
     against the newer cumulus, stop and report; that is not this issue's
     fault and is not fixed here.
   - If the first build rewrites `Package.resolved`, commit that change on
     its own.

1. **`NewsletterDelivery` fields.** Add `openedAt: Date?`, `clickedAt:
   Date?`, `bouncedAt: Date?` and `openCount: Int = 0`. A stored document
   without them decodes as nil / 0. Keep the convenience initializer
   working. Add four static methods, each taking `newsletterID`,
   `subscriberID`, `now` and `db`, each a conditional `updateAll` on the
   pair (the unique index serves the filter), each also setting `updatedAt`
   as Rails' `update` does:
   - `recordOpen`: first `.increment(\.openCount, by: 1)` on the pair. If
     the matched count is 0, the pair is unknown: return false. Then a
     second update on the pair with `\.openedAt == nil` that sets
     `openedAt`. Two updates, both atomic: concurrent opens each count, and
     only one sets the date.
   - `recordClick`: on the pair with `\.clickedAt == nil`, set `clickedAt`.
   - `recordBounce`: on the pair, set `bouncedAt` to `now` every time, as
     Prose does (`webhook_processor.rb:35`: the date moves on a repeat).
   Do not add `readonlyFields`: nothing calls `save` on a delivery.
   Verify: the model builds; `ModelDeclarationTests` and `SchemaTests`
   still pass (adjust a pin only if it lists this model's fields).

2. **Segments: the criterion and the resolver.**
   - `Criteria` gains `var engagement: Engagement?` as its last member (so
     the 23 existing `Criteria(…)` calls still compile), with
     `enum Engagement: String, Codable, Sendable, CaseIterable { case
     active, inactive }` and a `label` giving Prose's option texts:
     "Active (opened/clicked in last 90 days)" and "Inactive (no
     opens/clicks in last 90 days)".
   - **Named check:** build, then round trip a segment with
     `engagement: .active` and one without the key through Mongo. If the
     optional enum in an `@Embedded` fails, stop and file the gap (see
     Understanding).
   - `Draft` gains `engagement: String?`; `apply` stores
     `Criteria.Engagement(rawValue:)`, so blank and unknown values are nil.
   - Replace the sync `resolve(_:)` with one resolver:
     `func resolve(_ audience: Query<Subscriber> = Subscriber.confirmed,
     now: Date = Date(), on db: Database) async throws -> Query<Subscriber>`.
     Labels and dates are unchanged. For a non-nil engagement it first
     reads the engaged subscriber ids:
     `NewsletterDelivery.where(.or(\.openedAt != nil, \.clickedAt != nil),
     \.sentAt >= now − 90 days).count(groupedBy: \.subscriberID, on: db)`
     and takes the keys. `active` adds `.in(\.id, ids)`; `inactive` adds
     `.notIn(\.id, ids)`. An empty id list is correct for both (`$in []`
     matches nobody, `$nin []` matches everyone). 90 days is
     `90 * 86_400` seconds, as `90.days.ago`.
   - Keep **one** resolver. Do not leave a sync overload that ignores
     engagement: a caller picking it would silently widen an audience.
   - Update the callers: `subscriberCount(on:)`,
     `Newsletter.targetSubscribers(now:on:)` (new `now:` parameter,
     defaulting to `Date()`), `SendNewsletterJob` (passes `job.now`),
     `SegmentsController.show`, and the existing test call sites.
   - Remove the two `TODO(M5)` markers in `Segment.swift`.
   Verify: `swift test --filter SegmentResolveTests` passes with the
   existing cases moved to the new signature.

3. **Segment form.** In `segment_fields.html`, after the date fields, add a
   `<select id="engagement" name="engagement">` with a blank "Any engagement
   level" option and one option per `Engagement` case, `selected` on the
   stored one (follow the `labelMode` select's `@if … selected` shape), the
   label "Engagement" and the help line "Based on newsletter open and click
   activity in the last 90 days." No `data-action`: the port has no
   `segment-builder` controller.
   Verify: the flipped `AdminAudienceTests` case (Test Strategy).

4. **Mail metadata and tracking.** Add `NewsletterMailMetadata` (two static
   string keys). In `NewsletterMailer.campaign`, set `mail.metadata` to the
   two hex ids and `mail.tracking = [.opens, .clicks]`. Fix the
   `SendNewsletterJob` and `Newsletter` doc comments.
   Verify: the new `NewslettersTests` and `SubscribersTests` assertions.

5. **`configureWebhooks`.**
   - Hoist `setting` to a file-level helper taking the `environment`
     closure: trim whitespace and newlines; empty is nil. `configureMail`
     uses it unchanged in behaviour.
   - `configureWebhooks(_ app:, environment:)` builds
     `WebhookSignatures(sendGrid: try .sendGrid(publicKey: setting(…)))`,
     logs `app.logger.warning("\(name) is not set; its webhook refuses
     every event")` for each unconfigured pair, and stores the value. A
     malformed key throws `WebhookKeyError.malformed` out of it, which
     refuses boot.
   - No environment gate: testing and development warn too. The warning is
     the signal; hiding it in some environments would be a silent path.
   - Call it from `configureServices` before the routes line, with the
     default environment.
   Verify: `WebhookSettingsTests`.

6. **`SendGridEvent`.**
   - Three optional strings: `event`, `newsletterID`, `subscriberID`, with
     the coding keys `event`, `NewsletterMailMetadata.newsletterID` and
     `.subscriberID`, read at the top level. A value that is not a string
     reads as nil (decode each with `try?`).
   - `static func decodeBatch(_ body: Data) throws -> [SendGridEvent]`: an
     array gives its object elements (others skipped); a lone object gives
     a batch of one; anything else, and unparseable JSON, throws. `[]` is an
     empty batch.
   - `func apply(now: Date, on db: Database) async throws`: both ids must
     parse as `ObjectID`, else return. Then by `event`:
     - `open` → `recordOpen`; `click` → `recordClick`; `bounce` and
       `dropped` → `recordBounce`;
     - `spamreport` and `unsubscribe` → only if a delivery row exists for
       the pair (Prose: `return unless delivery`), call the existing
       `Subscriber.unsubscribe(subscriberID, now:, on:)`. This check
       matters: without it a signed event naming any subscriber id would
       unsubscribe them without a delivery to tie it to;
     - anything else → nothing.
   - The time written is the request's `now`, not the event's `timestamp`
     (Prose: `Time.current`). One `now` per batch.
   - `Subscriber.unsubscribe` is the single seam where #469 will later fire
     `subscriber.deleted`. Do not add that here.

7. **Controller and route.** Write the controller as in ADR 0072:
   `let body = try req.verifiedWebhookBody(req.application.webhookSignatures.sendGrid)`,
   `guard let events = try? SendGridEvent.decodeBatch(body) else { return
   .badRequest }`, apply each with one `Date()`, return `.ok`. The refusal
   is thrown straight out; do not catch or rewrite it. Add the route group.
   Add `"POST /webhooks/sendgrid"` to `AdminPostsTests.onlyThePostsRoutesWrite`
   at the position the route table gives it.
   Verify: `SendGridWebhookTests`.

8. **Analytics.** `NewsletterAnalytics(deliveries:)` with `recipients`,
   `opens`, `clicks`, `bounces` (rows whose date is set) and `openRate`,
   `clickRate`, `bounceRate` as text with one decimal. The rule is Prose's
   `percentage`: 0.0 when there are no deliveries, else
   `(n / d * 100)` rounded to one decimal, half away from zero. Compute it
   as `(Double(n) / Double(d) * 100 * 10).rounded(.toNearestOrAwayFromZero)
   / 10`, then format with one decimal. **Do not format the unrounded value
   with `%.1f`:** probed 2026-12-16, 1 of 400 is `0.3` in Ruby and in the
   two-step Swift form, but `0.2` with a bare `%.1f`. `show` builds it from
   the deliveries it already loads.

9. **Show page.** Add the `AdminStatCard` component and use it four times:
   Recipients (keep `data-testid="recipients"` and the `<dd>` the existing
   test pins), Opens, Clicks, Bounces, the last three with the note
   `"\(rate)%"`. Add the Opened, Clicked and Bounced headers and cells: the
   date in the Sent column's format, or `—` when unset. Do not refactor the
   dashboard's cards onto the component. If the Tailwind build is checked
   in (`app/assets/builds`), rebuild it only if a new class is used; prefer
   classes the page already has.

10. **Docs and deploy files.** `.env.example`, `compose.yaml`, `README.md`
    as listed. Remove every `TODO(M5)` the issue names and confirm with
    `grep -rn "TODO(M5)" app Tests` that the remaining ones belong to other
    issues.

11. **Gate.** `swift format --in-place --recursive app Tests`, then
    `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27025/prose_swift_test
    bin/check`. State the result in the PR body. Confirm the Mongo-gated
    suites ran rather than skipped.

12. **Rehearsal, and the two owner checks.**
    - **Local rehearsal (do this in-session, record the commands and output
      in the PR).** Make a P-256 key with `openssl ecparam -name prime256v1
      -genkey`, export the public key as base64 DER
      (`openssl pkey -pubout -outform DER | base64`), start the app in
      development with it in `SENDGRID_WEBHOOK_VERIFICATION_KEY`, insert a
      newsletter and a delivery, and `curl` a batch in SendGrid's documented
      event shape with the two headers, the signature made by
      `openssl dgst -sha256 -sign` over the timestamp followed by the body.
      Show the row before and after. Then post the same body with one byte
      changed and show the 401. Use a scratch database and stop only the
      server you started.
    - **Manual check from the SendGrid console: pending owner action.** The
      PR body carries an unticked box with the exact steps: deploy or
      tunnel the app to a public HTTPS URL; in SendGrid, set the Event
      Webhook URL to `<origin>/webhooks/sendgrid`, enable signature
      verification, copy the verification key into
      `SENDGRID_WEBHOOK_VERIFICATION_KEY`; send a campaign to one address;
      press "Test Your Integration" and also open the real mail; confirm
      the delivery's Opened column fills. The console's sample events are
      not expected to carry this app's `newsletter_id` (not verified), in
      which case the console test proves only the signature path (a 200, no
      refusal in the log) and the real opened mail proves the update.
    - **ADR 0072 decision 10's named check** (batch size against the 1 MiB
      limit): try to confirm the 768 KB figure in SendGrid's reference
      documentation and cite the page in the PR. If it cannot be confirmed,
      record it as the second pending owner action: watch for 413s on the
      route in the first week after deploy. Do not raise the body limit.
    - Since prose-swift has no production deploy yet (M5 draft 53), propose
      one follow-up cumulus issue, "Owner: SendGrid console check and batch
      size check against a deployed prose-swift (#468)", so #468 can close
      with the check tracked. File it only with the owner's agreement at
      the PR gate; otherwise #468 stays open until the owner has done the
      check.

13. **Carry the Stripe items to #460.** Comment on cumulus #460 with the
    Stripe half of the #441 follow-up: when #460 adds `stripe` to
    `WebhookSignatures` and its pair to `configureWebhooks`, it adds to
    `WebhookSettingsTests` (a) unset `STRIPE_WEBHOOK_SECRET` boots, warns
    once and its route refuses every request, and (b) a secret with a
    trailing newline verifies an event signed with the clean secret,
    because the value is read through the trimming `setting`.

14. **PRs.** Open the prose-swift PR (body: `bin/check` result, the
    rehearsal, the two pending owner actions, the decisions listed under
    Understanding, the cumulus SHA built against). After it merges, open
    the cumulus PR: this plan, the README tick, the follow-up box if filed,
    the memory files; run cumulus's `bin/check` first and state the result.

## Test Strategy

All Swift Testing. Database suites run against real MongoDB, are
`.serialized`, use a database name of their own, and carry
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }` so they skip cleanly. No mocked driver. Request
fixtures are signed in the test with a fresh `P256.Signing.PrivateKey()`
and `WebhookTestSignature.sendGrid(body:privateKey:at:)` from
CumulusTesting. The verifier's own vectors are cumulus's tests and are not
repeated.

### `SendGridWebhookTests` (new, Mongo; database `prose_swift_sendgrid_webhook_test`)

Helper: `NewslettersTestDatabase.withApp`, then
`try configureWebhooks(app) { environment[$0] }` to install the test's key
(the default call inside `configureServices` read the process
environment), then a `RecordingLog` on `app.logger`. Each case seeds a
newsletter, a confirmed subscriber and a delivery row.

- `signedBatchIsApplied` — a signed batch with an `open` and a `click` is
  200; the row has `openedAt`, `clickedAt`, `openCount == 1`.
- `refusedRequestsChangeNothing` (parameterised) — signed by another key;
  body changed by one byte after signing; no signature header; no timestamp
  header; empty body. Each is 401, the row is unchanged, the response body
  contains none of "signature", "mismatch", "header", and the log has one
  `webhook refused` entry.
- `oldTimestampIsAccepted` — signed `at:` two days ago is 200. Pins that
  SendGrid has no window (the dropped criterion).
- `unconfiguredRefusesEverything` — with the key unset
  (`configureWebhooks(app) { _ in nil }`), an unsigned request and a request
  correctly signed by some key are both 401 and change nothing. This is the
  no-fail-open test, through the real route.
- `routeAnswersWithoutTrapping` — on an app that only ran
  `configureServices`, a POST to the route answers (401 or 200), which
  proves `configureServices` calls `configureWebhooks`.
- `malformedJSONIs400` — signed `{not json` and signed `"text"` are 400.
- `loneObjectIsABatchOfOne` — a signed single event object is 200 and
  applied. A signed `[]` is 200.
- `openSetsOnceAndCounts` — two `open` requests: `openCount == 2`,
  `openedAt` equals the value after the first.
- `concurrentOpensCountAll` — ten `open` requests sent from a task group:
  `openCount == 10`. (The criterion says two; ten makes a lost update far
  likelier to show.)
- `clickSetsOnce` — a second `click` keeps the first `clickedAt`.
- `bounceAndDroppedSetBouncedAt` (parameterised over both names).
- `spamReportAndUnsubscribeUnsubscribe` (parameterised over both names) —
  the subscriber's `unsubscribedAt` is set; a second event keeps the first
  date ("once").
- `unsubscribeNeedsADelivery` — a `spamreport` naming a real subscriber and
  a newsletter id with no delivery row leaves the subscriber subscribed.
- `skippedEventsDoNotStopTheBatch` — one signed batch holding, in order: an
  unknown id pair; missing ids; `"abc"` ids; numeric ids; ids only under
  `unique_args`; `"event": "delivered"`; no `event` key; a non-object
  element; then a valid `click`. It is 200, the click is applied, and
  nothing else in the row or the subscriber changed.
- `routeIsOutsideEveryGroup` — the route table row for
  `POST /webhooks/sendgrid` has `checksFormToken == false` and no filters;
  the 200 response sets no cookie.

### `WebhookSettingsTests` (new, no Mongo) — the #441 follow-up

Shape follows `ProductionSettingsTests`: `Application.make`, call
`configureWebhooks(app) { settings[$0] }`, shut down, then assert.

- `malformedKeyRefusesBoot` (parameterised: `"not base64!"`, base64 of
  random bytes, a valid key with characters removed) — throws
  `WebhookKeyError.malformed`.
- `unsetKeyBootsWarnsOnceAndRefuses` (parameterised: nil, `""`, `"  "`,
  `"\n"`) — does not throw; the `RecordingLog` has exactly one warning
  whose message names `SENDGRID_WEBHOOK_VERIFICATION_KEY`;
  `app.webhookSignatures.sendGrid.isConfigured` is false; `verify` on a
  correctly signed body throws a refusal whose cause is `.notConfigured`.
  The route-level half of "refuses every request" is
  `unconfiguredRefusesEverything` above.
- `setKeyBootsWithoutAWarning` — a good key: no warning, `isConfigured`.
- `keyWithTrailingNewlineStillVerifies` — the key with a trailing newline
  and surrounding spaces is configured, and `verify` accepts a body signed
  by the matching private key. This is the SendGrid form of the review
  point from #489; the Stripe form goes to #460 (step 13).
- The Stripe cases are **not** here, because `configureWebhooks` does not
  read `STRIPE_WEBHOOK_SECRET` yet (see the decision in Understanding).

### `NewsletterAnalyticsTests` (new, no Mongo)

- `ratesRoundAsProse` — table: 0 of 0 → `0.0`; 0 of 5 → `0.0`; 1 of 3 →
  `33.3`; 2 of 3 → `66.7`; 1 of 1 → `100.0`; 1 of 8 → `12.5`; 1 of 400 →
  `0.3` (the case a bare `%.1f` gets wrong); 3 of 400 → `0.8`.
- `countsRowsWithADate` — a mixed list gives the four counts.

### Existing suites that change

- `NewslettersTests`
  - new `campaignCarriesIdsAndTracking`: after `performEnqueued`, the
    outbox mail's `metadata` is exactly the two hex ids and `tracking ==
    [.opens, .clicks]`.
  - `showAndSidebar` keeps its pins. New `showHasTheStatCardsAndColumns`:
    four deliveries (opened and clicked; opened; bounced; untouched) give
    Recipients 4, Opens 2 with `50.0%`, Clicks 1 with `25.0%`, Bounces 1
    with `25.0%`; the Opened, Clicked and Bounced headers are present; an
    unset cell prints `—`. A newsletter with no deliveries shows `0.0%`
    three times.
- `SubscribersTests` — in an existing confirmation-mail test, assert
  `mail.metadata.isEmpty && mail.tracking.isEmpty`: only campaigns are
  tracked (ADR 0078 decision 2).
- `SegmentResolveTests`
  - every existing call moves from `segment.resolve()` to
    `try await segment.resolve(on: db)`. Same expectations: not a
    regression, the resolver became async because engagement needs a query.
  - new `engagementActiveAndInactive`, with a fixed `now` and deliveries:
    `one` opened, sent 10 days ago; `two` clicked only, sent 89 days ago;
    `three` opened, sent 91 days ago; `four` sent 5 days ago, never opened;
    `five` none; `pending` and `gone` opened recently. `active` is
    `[one, two]`; `inactive` is `[three, four, five]`.
  - new `engagementBoundaryIsInclusive`: sent exactly 90 days before `now`
    is active.
  - new `engagementNarrowsAnAudience`: combined with a label and with a
    mailing-list audience, the result stays inside both.
- `AdminAudienceTests` — `segmentFormHasNoEngagement` becomes
  `segmentFormHasEngagement`: the form has an `engagement` control with the
  three option texts; posting `active` stores `.active` and the edit form
  shows it selected; posting blank stores nil; posting `bogus` stores nil
  and the form still saves. The old assertions are the opposite of the new
  behaviour by design (the issue names this flip).
- `AdminPostsTests.onlyThePostsRoutesWrite` — one more entry. It lists
  every non-GET route, so any new write route moves it.
- `ProductionSettingsTests` — new `composePassesTheWebhookKey`:
  `composeAppEnvironment()` has `SENDGRID_WEBHOOK_VERIFICATION_KEY`, and it
  is **not** in `required` (the app boots without it).
- `SeedsTests`, `bin/demo-m1`: unchanged. No model is added.

No golden files change: no template-compiler behaviour is touched. No
generator changes, so no generate-then-build test.

## Non-Goals

- **Anything Stripe**: no `STRIPE_WEBHOOK_SECRET`, no Stripe member, no
  route (#460).
- **Framework changes.** No edit under `../cumulus/Sources`. A gap is filed,
  not worked around.
- **A SendGrid timestamp window or `sg_event_id` dedupe** (ADR 0072
  decision 4; owner 2026-12-15).
- **Reading `unique_args`** (ADR 0078).
- **`NewsletterOverviewQuery`**, per-link click URLs, storing raw events,
  other providers' webhooks (the issue's Out of scope).
- **The `subscriber.deleted` outgoing webhook** on unsubscribe (#469).
- **A second, sync resolver** kept beside the async one.
- **Indexes** on `sentAt`, `openedAt` or `clickedAt`. Prose has none
  (`structure.sql:153-155`), and nothing measured asks for one.
- **Denormalising engagement onto `Subscriber`** (a `lastEngagedAt` field).
  It would make the resolver a plain condition, but it is a field Prose
  does not have and differs when a newsletter is deleted. Suggest it as a
  follow-up only if the id list becomes a problem (Risks).
- **Changing the Sent column's date format**, or moving the dashboard's
  cards onto the new component.
- **Seeding deliveries** in `DevData`, or changing `SeedsTests`.
- **Tracking any other mail** (confirmations, magic links, digests, post
  notifications).
- **Rate limiting or IP allow-listing** the route; **a per-route body
  limit**.
- **Hiding the boot warning** in testing or development.
- **Editing ADR 0072 or 0078.**

## Risks

- **The baseline.** prose-swift f3a9753 was built against an older cumulus.
  Step 0 runs the gate before any change so a break from the newer
  framework is seen as such.
- **Parallel port sessions.** Open prose-swift PRs (#40 comment replies,
  #41 retire the importer, #43 page views) touch `configure.swift`,
  `routes.swift`, `AdminPostsTests.onlyThePostsRoutesWrite` and the test
  database helpers (PR #41 removes `ProseImporter`, which
  `SubscribersTestDatabase` reads). Rebase late and keep both sides' lines.
- **The async resolver is a wide mechanical change.** Every caller of
  `resolve` and `targetSubscribers` moves. The danger is a missed caller
  that still compiles; there is none if the sync method is deleted rather
  than kept.
- **The engaged-id list is sent in the query.** `active` / `inactive` put
  every engaged subscriber id of the last 90 days into one `$in` / `$nin`.
  That is fine for a blog's list (roughly 20 bytes per id against a 16 MB
  limit) and it runs once per segment row on the admin lists, each time
  scanning `newsletter_deliveries` without an index on `sentAt`. Record the
  numbers in the PR if the seeded data makes it slow; do not add an index
  on a guess.
- **A batch that fails halfway is retried whole.** A database error on the
  fifth event answers 500; SendGrid resends all of them; the first four
  `open`s count twice. This is the accepted no-dedupe exposure (ADR 0072
  decision 4), not a bug to fix here.
- **The process environment in tests.** `configureServices` reads the real
  environment (and Vapor loads `.env`). A developer with a webhook key in
  `.env` gets a configured default app. Every webhook test therefore
  installs its own settings with `configureWebhooks(app) { … }` and never
  relies on the default.
- **Log noise.** Every test app boot now logs one warning. That is the
  designed behaviour.
- **Optional enum in `@Embedded`** (step 2's named check).
- **Swift 6.2 on Linux.** Keep the controller internal and its action's
  return type the concrete `HTTPStatus`, as cumulus's own webhook test
  does; the existing `PostRoute("unsubscribe", UnsubscribesController.create)`
  is the precedent. If anything about the route is written differently,
  build the test tree in a `swift:6.2-noble` container with a timeout.
- **The SendGrid console's test events probably carry no ids** (not
  verified), so the manual check also opens a real mail (step 12).
- **Click tracking rewrites the campaign's links** through SendGrid's
  domain, including the footer's unsubscribe and email-preferences links in
  the HTML part. Prose does the same. The `List-Unsubscribe` header is not
  rewritten. Say so in the PR.

## Complexity Assessment

**high** — no single part is hard and the framework pieces all exist, but
it spans a signed public endpoint that can unsubscribe readers, atomic
counters under concurrency, a resolver signature change that touches every
audience path, two views, deploy files and about thirty new test cases
across eight files, plus two checks that only the owner can finish.
