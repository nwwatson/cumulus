# Issue #460: Port: the Stripe webhook, `StripeWebhookJob`'s four events, and the daily `SyncStripeSubscriptionJob`

Planned 2026-12-21 against cumulus `426c7c41` (origin/master) and prose-swift
`5cdcd48` (origin/master, which includes #459), with Prose read at
`/Users/nwwatson/Projects/full-stack-vapor/prose-rails` (`c176ff7`). Swift
paths are relative to the prose-swift worktree unless they start with
`docs/` or `Sources/`.

**How to read the evidence.** I ran no build, no test and no probe. A claim
marked **(read)** comes from reading the named file. A claim marked
**(inferred)** is my reasoning and has not been run. A claim marked
**(Stripe docs)** was read on 2026-12-21 from `docs.stripe.com/<page>.md`.
Nothing here was tried against Stripe.

## Stop conditions, read first

- **Framework gaps: none found.** What I checked is listed under "Framework
  gaps". If the implementer finds one, the rule in prose-swift's `CLAUDE.md`
  applies: stop, file it in cumulus, do not work around it in the app.
- **ADR coverage: complete, no `/design-api` needed.** One sentence in ADR
  0072 disagrees with the issue's "Out of scope" list (OD2). It needs the
  owner's answer, not a new ADR.
- **Five owner decisions** (OD1 to OD5): **answered 2026-12-21.** The owner
  approved the plan with the recommended answer of each: OD1-C (re-read
  Stripe, write only if unchanged), OD2 no deduplication, OD3 keep the
  criterion, OD4 `maxAttempts` 10 for `StripeWebhookJob`, OD5 #619 first or
  at the latest before live keys.
- **Do not turn on live-mode keys until #619 is decided** (see "#619").

## Where the work happens

- All code lands in **prose-swift**, in the worktree
  `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-460` (branch
  `issue-460-stripe-webhook`). Do not edit the main prose-swift checkout,
  the shared cumulus checkout (`/Users/nwwatson/Projects/full-stack-vapor/cumulus`)
  or any other worktree.
- The **cumulus** side is a docs-only ledger PR from the worktree
  `/Users/nwwatson/Projects/full-stack-vapor/cumulus/.claude/worktrees/issue-603-scheduler-ea1c03`
  (branch `automated/issue-460-stripe-webhook-76a30f`): this plan and the
  M5 checklist tick. Its body says `Closes #460`.
- prose-swift's `Package.swift:8` resolves cumulus at `../cumulus`, the
  shared checkout. A build reads it and writes nothing there. To read
  framework code, use the cumulus worktree above.
- **Every Swift build or test** goes through
  `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <label> <cmd>`.
- **Never read, print or copy any `.env` file.** Do not run a recursive
  `grep` from the repository root: it reads `.env`. Name the paths.
- Tests never reach live Stripe and never assume the Stripe variables are
  unset: test apps read the developer's real environment through
  `configureServices`.

## Understanding

A Checkout (#459) creates nothing in prose-swift. The membership appears
when Stripe calls `POST /webhooks/stripe`. This issue adds that route, the
job behind it, and the daily job that re-reads every current paid
membership from Stripe. It closes track D's demo.

This is a public, unauthenticated endpoint that grants paid access. The
signature is the only credential.

### What Prose does (read, with line numbers)

- `config/routes.rb:24`: `post "webhooks/stripe"`.
- `app/controllers/webhooks/stripe_controller.rb`: an `ActionController::API`
  (`:2`). It verifies with `construct_webhook_event` (`:7-10`), enqueues
  `StripeWebhookJob.perform_later(event.type, event.data.object.to_hash…)`
  (`:12`) and answers 200. A bad signature logs the gem's message and
  answers 400 (`:14-16`); bad JSON answers 400 (`:17-18`).
- `app/jobs/stripe_webhook_job.rb`: four types, others ignored (`:5-14`).
  - `checkout.session.completed` (`:19-24`): only `mode == "subscription"`;
    retrieves the subscription; `Membership.activate_from_checkout!`.
  - `customer.subscription.updated` (`:26-31`): finds the membership by
    `data["id"]`; none, return; `sync_from_stripe!(data)`.
  - `customer.subscription.deleted` (`:33-38`): `canceled`, `canceled_at`
    now.
  - `invoice.payment_failed` (`:40-46`): `past_due`, found through
    `data["subscription"]`, which is Prose defect 2.
- `app/models/membership/stripe_syncable.rb`: the status map, anything else
  `incomplete` (`:4-15`). `activate_from_checkout!` (`:19-39`) finds the
  subscriber with `Subscriber.find_by(email: customer_email&.downcase)`,
  **confirmed or not, unsubscribed or not** (`:22-24`); the tier by the
  first item's price (`:26-28`); then
  `find_or_create_by!(stripe_subscription_id:)` (`:30-35`), which leaves an
  existing row's subscriber, tier and customer alone; then
  `sync_from_stripe!` (`:37`). `sync_from_stripe!` (`:49-64`) uses `update!`
  on a loaded record.
- `app/jobs/sync_stripe_subscription_job.rb`: returns unless payments are
  configured (`:5`); `Membership.current.where.not(stripe_subscription_id:
  nil)` (`:8`); one failure is logged with `e.message` and the loop
  continues (`:11-12`).
- `config/recurring.yml:25-27`: `every day at 3am`. The file's own comment
  says cron times are in the server time zone, "UTC in the Docker image"
  (`:30`). `config/application.rb:30` leaves `config.time_zone` commented
  out.
- `app/jobs/application_job.rb`: no `retry_on`. A job that raises is not
  retried.
- `db/structure.sql:223`: a plain unique index on
  `memberships.stripe_subscription_id`. SQLite admits any number of NULLs.
- Prose has no event-id deduplication and no ordering.

### What prose-swift and cumulus already have (read)

- `WebhookSignature.stripe(secret:)`, `req.verifiedWebhookBody(_:)`,
  `WebhookRefusal` (400 for Stripe, no reason in the body, one `webhook
  refused` warning with `scheme` and `cause`) and the test signer
  `WebhookTestSignature.stripe(body:secret:at:)`
  (`Sources/CumulusCore/Security/WebhookSignature.swift`,
  `Sources/CumulusTesting/WebhookTestSignature.swift:22`). ADR 0072.
- `configureWebhooks(_:environment:)` with SendGrid only, and a loop over
  `(name, signature)` pairs waiting for the Stripe pair
  (`app/config/configure.swift:184-195`). `WebhookSignatures` has one
  member (`app/config/WebhookSignatures.swift:11-14`).
- The webhook group, with SendGrid's route
  (`app/config/routes.swift:252-254`).
- `StripeClient.subscription(_:)`, `StripeClient.reads(eventVersion:)`,
  `StripeClient.decoder`, `StripeSubscription`, `StripeError` whose printed
  form has no message (`app/services/Stripe/`). ADR 0083.
- `Membership` with `Index(\.stripeSubscriptionID, unique: true, sparse:
  true)` (`app/models/Membership.swift:51`) and `Membership.current`. **The
  index the issue asks for already exists, since #458.**
- `stubStripe(_:answers:)` and `StubClient`, whose `.during(effect, answer)`
  runs a write while a Stripe answer is in flight
  (`Tests/AppTests/Support/StubClient.swift`). Fixtures `subscription.json`
  and `subscription_canceled.json`.
- `Recurring.daily(hour:minute:_:)`, UTC only
  (`Sources/CumulusQueue/Recurring.swift:101`). #435.
- `Query.updateAll` with `FieldUpdate.set`, where `nil` unsets
  (`Sources/CumulusData/FieldUpdate.swift:56-62`). ADR 0046.

### What the queue stores and logs (read; this shapes the job)

- A job's fields are stored as `payload` in `cumulus_jobs` until it
  succeeds. A job parked as failed **keeps its payload for good**
  (`Sources/CumulusQueue/JobRecord.swift:23`, `JobRunner.swift:140-144`).
- What `perform` throws is logged and stored as `lastError`, both as
  `String(describing: error)` (`JobRunner.swift:178-186`).
- A payload that does not decode is logged with the decoding error
  (`JobRunner.swift:163`).
- The default is 5 attempts with waits of 3, 18, 83 and 258 seconds, about
  six minutes in all (`Job.swift:98-105`). `maxAttempts` and `retryDelay`
  can be overridden per job type.
- Success logs one `info` line; production hides `info`.

So a job that carries Stripe's whole object, as the issue's sample does,
would store the payer's email in `cumulus_jobs`, and for a failed job keep
it. **The job carries ids only** (decision D1 below).

### Findings that differ from the issue text

1. **The issue's sample job carries `event.dataObject`.** That stores the
   payer's email and the whole payload in `cumulus_jobs`. The plan carries
   ids. See D1.
2. **"Every handler is idempotent" is true and is not enough.** Running one
   event twice is harmless. Running two events in the wrong order is not:
   see "Interleavings". The issue's "Out of scope" line gives idempotency
   as the reason ordering needs no work, and that reason does not hold.
   OD1 is the fix.
3. **The sparse unique index is already declared** (above). Nothing to add;
   it needs `db prepare` to have run.
4. **`app.cumulus.queue.recurring.append(…)`** in the issue's sample:
   `configure.swift:47-53` assigns an array literal. The plan adds one line
   inside it.
5. **"03:00 in the app's configured time zone".** Cumulus schedules are UTC
   only, and prose-swift has no time-zone setting. Prose's cron runs in the
   server's zone, UTC in its image. So the port registers 03:00 UTC, as
   `configure.swift:50` already says for the digests. No gap.
6. **ADR 0072 decision 4 says "#460's job keys on the event id".** The
   issue lists event-id deduplication as out of scope. OD2.
7. **The #457 comment says to read the periods "in the webhook payload".**
   With OD1's recommended answer the webhook reads them from the
   subscription it retrieves, not from the payload. The acceptance
   criterion's wording ("updates periods from the item") holds either way.
8. **The criteria do not cover payments half-configured** (the webhook
   secret set, a Stripe key missing). See D3.
9. **`STRIPE_WEBHOOK_SECRET` is missing from `.env.example`, `compose.yaml`,
   `config/deploy.yml` and `.kamal/secrets`**, and the README's secrets
   table says "Not read yet". All five change here.

### Decisions this plan makes

**D1. The job carries ids, never the object.** `StripeWebhookJob` has four
fields: the event id, the event type, the subscription id and, for a
checkout, the subscriber's id. No email, no payload. The action resolves
the subscriber from the payer's email before it enqueues, so the email is
never stored in the queue. Prose does that lookup in the job; the result is
the same. The alternative, having the job fetch the Checkout Session from
Stripe, needs a seventh client method and a change to ADR 0083's surface
table.

**D2. The HTTP answer for each case.** Stripe retries any non-2xx for up to
three days in live mode, and three times over a few hours in a sandbox
(Stripe docs, `webhooks.md`).

| Case | Answer | Log | Why |
| --- | --- | --- | --- |
| No header, no `v1`, wrong secret, changed body, timestamp outside 300 s, empty body | 400, from `WebhookRefusal` | the framework's `webhook refused` warning | ADR 0072 decision 7 |
| `STRIPE_WEBHOOK_SECRET` unset or blank | 400, same path | the same warning per request, plus one at boot | ADR 0072 decision 5 |
| Signature good, but payments are not configured | **503**, empty body | one `error` line | D3 |
| Body is not an event (bad JSON, or no `id` or `type`) | 400 | one `warning` line, no body | Prose `:17-18` |
| `api_version` missing or in another major release | 400 | one `error` line: event id, type, its version, the pin | ADR 0083 decision 3 |
| A handled type whose object does not decode | 400 | one `error` line: event id, type, the coding path | the port's decoder is wrong; a 200 would hide it (ADR 0083's reasoning) |
| A type the port does not handle | 200, **nothing enqueued** | none | Prose enqueues and the job ignores it; the result is the same without a queue write |
| Nothing to do: payment mode, no subscription id, an invoice with no subscription | 200, nothing enqueued | none | |
| Nothing to do: no subscriber has the payer's email | 200, nothing enqueued | one `warning` line: event id and type, **never the email** | someone paid and nobody can be granted access; the operator needs a line |
| The subscriber lookup or the enqueue throws (MongoDB down) | 500, from Vapor's error middleware | Vapor's line | the event was not stored, so Stripe must retry |
| Stored | 200 | one `info` line: event id and type | |

The action returns `HTTPStatus` for its own answers, as
`SendGridWebhooksController` does, so no `Abort` reason reaches a JSON body.

**D3. Half-configured is a 503.** With the webhook secret set and either
Stripe key missing, an event verifies but the job cannot read Stripe. The
queue would give up after its attempts while Stripe had been told 200, and
the event would be lost. A 503 keeps the event with Stripe, which retries
and shows the failure. The check comes right after the signature and
before any parsing. It refuses every event type, which keeps the rule
simple. Rejected: answering 200 and dropping; and running with the secret
key alone, which would make "payments configured" mean two things.

**D4. Which job failures retry and which end quietly.**

- **End quietly** (the job succeeds and is deleted): no membership for the
  subscription on `updated`, `deleted` or `payment_failed`; the subscriber
  no longer exists; no tier has the subscription's price (one `warning`
  line); a duplicate key on create, which is read as "exists" and followed
  by a sync.
- **Retry** (the error propagates): any `StripeError` (Stripe down, 429,
  5xx, also a 4xx such as a wrong key); any MongoDB error; a lost
  compare-and-set (OD1). All of these print without a secret:
  `StripeError.description` holds only the status, `type` and `code`.
- **No `UnretryableError`.** A 404 from Stripe for a subscription means the
  keys and the endpoint belong to different accounts or modes. It would
  fail either way; retrying it costs a few requests.
- After the last attempt the job is parked as failed. Its payload holds the
  event id, so the operator can run `stripe events resend <event id>`
  (possible for 30 days, Stripe docs). Every handler accepts a resend.
- `payments not configured` at run time (a key removed after the enqueue)
  throws `StripeError.notConfigured`. It is not swallowed.

**D5. Who gets the membership.** As in Prose: the subscriber whose stored
email equals the payer's email after `Subscriber.normalize` (trim and
lowercase; Prose lowercases only). Confirmed or not, unsubscribed or not,
as in Prose. An unconfirmed subscriber cannot have started a Checkout
(`MembershipsController` requires `Current.subscriber`), so this only
arises for a subscription the owner made by hand in Stripe. The membership
is stored; reading a paid post still needs a subscriber session.

**D6. The tier match keeps other Stripe products out.** The endpoint
receives every enabled event on the account. A subscription whose price
matches no tier creates nothing, and an `updated` or `deleted` for an
unknown subscription changes nothing.

## Milestone

M5, track D (wave 4, "money"). The Prose need is
`Webhooks::StripeController`, `StripeWebhookJob`, `Membership::StripeSyncable`
and `SyncStripeSubscriptionJob`. Track D's exit line, "a test-mode Stripe
checkout grants a membership that unlocks a paid post", cannot pass without
them. Blocked-by issues #441, #435 and #459 are all merged.

## ADR Coverage

**No new app-developer-facing API in cumulus.** Everything is prose-swift
app code on accepted records:

- **ADR 0072**: `req.verifiedWebhookBody(req.application.webhookSignatures.stripe)`,
  the `stripe` member of `WebhookSignatures`, the pair in
  `configureWebhooks`, 400 on a refusal, the request-test shape.
- **ADR 0044 and 0048**: `PostRoute` inside `Group(formToken: .skip)`.
- **ADR 0083**: Stripe is app code; `StripeClient.reads(eventVersion:)` and
  decision 3 (log, 400, enqueue nothing); the invoice path; the periods on
  the item; tests through `stubStripe`. The client's surface does not
  change: the plan calls only `subscription(_:)`.
- **ADR 0040** (and #435's `.daily`): `Job`, at-least-once delivery,
  per-type `maxAttempts`, recurring registration.
- **ADR 0046**: `updateAll` and `FieldUpdate.set`, which unsets on `nil`.
- **ADR 0034, 0026, 0030**: the sparse unique index; `create(on:)` throws
  `ValidationFailed` for a duplicate key under a single-field unique index.
- **ADR 0047 and 0049**: `performEnqueued(at:)`, `runRecurring(at:)`,
  `queue.reset()`.
- **ADR 0077**: not used here. No redirect.

No ADR is amended and no number is taken (the next free one is 0092 by
`ls docs/adr` on 2026-12-21). OD2 covers the one sentence in ADR 0072 that
the issue contradicts.

## Framework gaps

**None found.** Checked in the cumulus worktree:

- `PostRoute` takes an action returning `HTTPStatus` and has `path()`
  (`Sources/CumulusCore/Routing/PostRoute.swift`).
- The verifier returns the raw bytes and refuses an unset secret.
- `Recurring.daily` exists. UTC is what Prose runs.
- `Query.updateAll` can set several fields in one atomic write and unset an
  optional.
- `@Model` leaves a `nil` optional out of the document (ADR 0034 decision
  2; the macro encodes optionals with `encodeIfPresent`,
  `Sources/CumulusDataMacros/StoredProperties.swift:269`), so a sparse
  index skips complimentary memberships.
- `create(on:)` maps a duplicate key to `ValidationFailed`
  (`Sources/CumulusData/Model+Write.swift:247-266`).
- `Job.maxAttempts` is a protocol requirement an app type can override.
- `JobContext.application.client` reaches the stubbed `Client`.

**One hazard that is not a gap:** the queue logs and stores
`String(describing:)` of whatever a job throws, and keeps a failed job's
payload. The app keeps both safe by carrying ids only and throwing only
errors whose text has no secret. Worth a line in the PR body; no cumulus
issue is needed for this port.

## Interleavings

The column "As Prose" is a straight port: the payload is trusted and the
membership is read, changed and saved (`save` replaces the whole
document). The column "Planned" is OD1's recommended answer: the handler
re-reads the subscription from Stripe, and writes only if the membership
has not changed since it was read. All of this is **inferred** from the
code; none was run. Stripe's own guidance (Stripe docs, `webhooks.md`,
"Event ordering") is that delivery order is not guaranteed, that `created`
must not be used for ordering, and that the API can be used to fetch the
current object.

| # | Case | As Prose | Planned | What is left |
| --- | --- | --- | --- | --- |
| 1 | A stale `updated` (status `active`) is handled after `deleted` | `canceled`, then back to `active` with `canceledAt` cleared. **Access wrongly granted** until the next daily sync, up to 24 h | The handler re-reads Stripe: `canceled`, a terminal state (Stripe docs). Stays `canceled`. `canceledAt` becomes Stripe's time | nothing |
| 2 | `invoice.payment_failed` is delivered after the payment recovered | `past_due` while Stripe says `active`. **Access wrongly withheld.** The daily sync skips it (not current). It heals only at the next `updated` event, which can be a month or a year away | The handler re-reads Stripe: `active`. Stays `active` | nothing |
| 3 | `checkout.session.completed` is retried after the subscription was cancelled | The handler retrieves the subscription, finds the membership and syncs it: `canceled`. If no membership existed, it creates a `canceled` one, which grants nothing | the same | nothing |
| 4 | `updated` or `deleted` arrives before `checkout.session.completed` | No membership, so the handler ends quietly. Checkout then creates from a fresh read | the same | If `deleted` lands between checkout's Stripe read and its insert, the row is `active` for a dead subscription. Granted for up to 24 h, until the daily sync |
| 5 | Two workers run two events for one subscription at once | Last `save` wins with its own payload, and replaces the other's whole document. Either direction can be wrong, and nothing heals a non-current result | Each re-reads Stripe after reading the membership, and writes only where `updatedAt` is still the value it read. The loser throws and the queue runs it again in 3 s, on fresh data | Three writes to one membership inside one or two milliseconds |
| 6 | `deleted` races `updated` | as 5 | `deleted` writes without a condition (it is terminal) and moves `updatedAt`, so the other handler loses, retries and reads `canceled` | nothing |
| 7 | A webhook lands while the daily sync is between its Stripe read and its write | The sync saves what it read: `active` over `canceled`. Granted for up to 24 h | The sync uses the same conditional write. It loses, logs one line and moves on | nothing |
| 8 | The same event twice, in turn or at once; a replay inside 300 s | Checkout: Prose raises after creating the row (defect 1). Others: same state twice | Checkout: one membership (find first, then the unique index, a duplicate read as "exists"). Others: same state twice | nothing |
| 9 | An event is lost (endpoint down for over three days, or refused during a misconfiguration) | Current memberships heal at the next daily sync. Non-current ones do not | the same | OD3 |

So the straight port leaves paid access wrongly granted in cases 1, 5 and 7
and wrongly withheld in cases 2 and 5. Every wrongly granted state heals
within a day, because the daily sync covers current memberships. A wrongly
withheld state does not heal by itself. OD1's recommended answer closes
1, 2, 5, 6 and 7.

## #619: how this issue meets it, and the order

#619: `/memberships` offers "Subscribe" to a reader whose membership is
`past_due`, `canceled` or `incomplete`, and checkout then opens a second
subscription. It stays a separate issue. This plan does not change
`MembershipsController`, the pricing page or `Subscriber+Billable`.

- **This issue is what makes #619 reachable.** Before it, no membership
  exists unless stored by hand. After it, a failed renewal makes a
  `past_due` membership, and that reader sees "Subscribe".
- **The webhook records what Stripe did; it does not refuse a second
  subscription.** A second `checkout.session.completed` for the same
  subscriber makes a second membership, as in Prose. The model allows it
  (the unique key is the subscription id). Refusing belongs at checkout,
  which is #619.
- **#619 will make non-current statuses matter more.** Today a stale
  `past_due` only withholds reading. If #619 refuses checkout for a
  `past_due` reader, a stale `past_due` also blocks them from subscribing
  again. Case 9 above is how a status goes stale, and the daily sync does
  not repair a non-current one. #619's plan should take that as an input:
  either widen the daily sync to every membership that is not `canceled`,
  or re-read Stripe at checkout before refusing (OD3).
- **No file conflict.** #619 touches `MembershipsController.swift`,
  `app/views/memberships/index.html`, `Subscriber+Billable.swift` and
  `MembershipsTests.swift`. This issue touches none of them except a doc
  comment in `Subscriber+Billable.swift`.

**Recommended order (OD5): #619 first, or at the latest before any
live-mode key is set.** #619 is small, needs nothing from this issue (its
tests store memberships by hand, as #459's do) and closes the double
billing before the switch that opens it. If #619 is not ready, this issue
can still merge, because the owner's check runs in test mode and no real
money moves. In that case the README's "Memberships" section says in bold
that live keys wait for #619, and the PR body repeats it.

## Owner Decisions

Each has a recommendation, and the plan is written for it. **The owner accepted
every recommendation on 2026-12-21.**

- **OD1. Trust the payload, or re-read Stripe?**
  - **A. As Prose:** `updated` and `payment_failed` use the event's own
    data. Smallest. Leaves interleavings 1, 2, 5 and 7.
  - **B. Re-read:** the event names the subscription; the handler calls
    `GET /v1/subscriptions/<id>` and stores what Stripe says now. One extra
    Stripe read per event. Closes 1 and 2; narrows 5 and 7 to the gap
    between the read and the write.
  - **C. Re-read, and write only if unchanged:** B, plus the write is
    conditional on the `updatedAt` that was read. About fifteen more lines
    in one function. Closes 5, 6 and 7.
  - **Recommended: C.** It stays inside every acceptance criterion as
    worded: `updated` "maps status, updates periods from the item, and sets
    or clears `canceledAt`"; `deleted` still "cancels with `canceledAt`
    now" with no Stripe call; `payment_failed` still "finds the membership
    through `parent.subscription_details.subscription`". It departs from
    one sentence of the #457 comment (finding 7) and from Prose's
    `payment_failed`, which always writes `past_due`: the port writes what
    Stripe says, which is `past_due` unless the payment has recovered.
    It is also what Stripe's documentation suggests.
  - If A is chosen: the job also carries the status, both periods and
    `canceledAt` (no personal data), `Membership.syncFromStripe` takes
    those values, step 3's Stripe read is dropped from `updated` and
    `payment_failed`, and the interleavings table goes in the README's
    "Where it differs" list as known behaviour.
- **OD2. Event-id deduplication.** ADR 0072 decision 4 says "#460's job
  keys on the event id". The issue says deduplication is out of scope.
  - **Recommended: no deduplication.** The job carries the event id for the
    log and for `stripe events resend`, and nothing is keyed on it. With
    OD1-C a duplicate re-reads Stripe and writes the same state, and the
    unique index stops a second membership. A table of seen event ids
    would be a new model and an expiry rule that protect nothing more.
  - The PR body records that ADR 0072's sentence is read as "carries", and
    the ADR is not edited (docs/adr/README.md: accepted records are not
    reworded). If the owner wants deduplication, that is a new issue with
    its own design.
- **OD3. Which memberships the daily sync reads.** The criterion says only
  current ones with a subscription id, as Prose does. That cannot repair a
  membership wrongly left `past_due` or `incomplete` (case 9).
  - **Recommended: keep the criterion here**, and hand the question to
    #619's plan, because #619 is what makes those statuses gate checkout.
    Widening is a one-line change to the query when the owner wants it.
- **OD4. How long the webhook job keeps trying.** With the default five
  attempts a job gives up after about six minutes. If Stripe is unreachable
  for longer when a checkout event is handled, Stripe has been answered
  200, the job is parked, and a reader has paid and has no membership.
  Nothing repairs that except a manual resend.
  - **Recommended: `maxAttempts` of 10 for `StripeWebhookJob` only**, with
    the default waits: 3, 18, 83, 258, 627, 1298, 2403, 4098 and 6563
    seconds, about 4.3 hours. One line. The daily job keeps the default.
  - The alternative is the default, with the recovery written in the
    README.
- **OD5. Order against #619.** See the section above. **Recommended: #619
  first, or before live keys.**

## Files to Touch

### prose-swift (`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-460`)

New:

- `app/services/Stripe/StripeEvent.swift` — the `Decodable` event envelope
  (`id`, `type`, `apiVersion`), the three object shapes the action reads
  (a Checkout Session's `mode`, `subscription`, `customerDetails.email`,
  `customerEmail`; a subscription's `id`; an invoice's
  `parent.subscriptionDetails.subscription`), and the reduction of a body
  to "enqueue this job", "nothing to do" or "refuse". Rails analogue:
  `Stripe::Event`.
- `app/controllers/StripeWebhooksController.swift` — `create`: verify,
  configured check, decode, version check, reduce, enqueue. Rails:
  `Webhooks::StripeController`.
- `app/jobs/StripeWebhookJob.swift` — the four fields, the `Kind` enum,
  `maxAttempts` (OD4), `perform`. Rails: `StripeWebhookJob`.
- `app/jobs/SyncStripeSubscriptionJob.swift` — the daily job. Rails:
  `SyncStripeSubscriptionJob`.
- `app/models/Membership+StripeSyncable.swift` — the status map, the
  conditional write, sync, activate and cancel, and the
  `MembershipChangedDuringSync` error. Rails:
  `Membership::StripeSyncable`.
- `app/config/webhook_routes.swift` — `extension Routes { static let
  stripeWebhook = PostRoute("webhooks/stripe", StripeWebhooksController.create) }`,
  as the other per-resource route files do, so the settings page can build
  the URL from the route.
- `Tests/AppTests/StripeWebhookTests.swift` — the request suite.
- `Tests/AppTests/StripeWebhookJobTests.swift` — the job and the model.
- `Tests/AppTests/SyncStripeSubscriptionJobTests.swift` — the daily job.
- `Tests/AppTests/Support/StripeWebhookTestDatabase.swift` — the three
  suites' databases, the app helper (payments stubbed, a known webhook
  secret, a `RecordingLog`), event bodies and the signed POST.
- `Tests/AppTests/Fixtures/stripe/subscription_past_due.json` — a copy of
  `subscription.json` with `status` `past_due`. Other statuses are made in
  the test by replacing the status text in a fixture.

Changed:

- `app/config/routes.swift` — **shared conflict spot.** One added line,
  `stripeWebhook`, inside the existing `Group(formToken: .skip)` at
  `:252-254`, **above** the SendGrid line. Nothing else in the file.
- `app/config/configure.swift` — **shared conflict spot**, three places,
  added lines except where said:
  - `:47-53`, the `recurring` literal: one added line,
    `.daily(hour: 3, SyncStripeSubscriptionJob()),`, with a comment naming
    `recurring.yml:25-27`.
  - `:55-59`, the `jobs` literal: one added line before the closing
    bracket, `StripeWebhookJob.self,`. The parallel PRs (prose-swift#84,
    #86, #87) add at the same spot; a conflict there is resolved by
    keeping every line.
  - `:171-195`, `configureWebhooks`: the `stripe:` member read through
    `setting("STRIPE_WEBHOOK_SECRET", in: environment)`, its pair in the
    loop, and the doc comment. These lines are edited, not added; no
    parallel PR is known to touch them.
  - `:224-225`, `configureStripe`'s doc comment: drop "(cumulus#460)".
- `app/config/WebhookSignatures.swift` — the `stripe` member; the doc
  comment.
- `app/controllers/admin/SettingsController.swift` — `:62-63`: remove the
  `TODO`, build the URL as `baseURL.origin + Routes.stripeWebhook.path().description`.
- `app/models/Membership.swift`, `app/models/Subscriber.swift`,
  `app/models/Subscriber+Billable.swift` — doc comments only: the
  "cumulus#460" sentences name what now exists.
- `.env.example` — a `STRIPE_WEBHOOK_SECRET` block after the Stripe keys
  (`:67-73`).
- `compose.yaml` — `STRIPE_WEBHOOK_SECRET: ${STRIPE_WEBHOOK_SECRET:-}`
  after `:59`.
- `config/deploy.yml` — `- STRIPE_WEBHOOK_SECRET` under `env.secret`,
  after `:73`.
- `.kamal/secrets` — `STRIPE_WEBHOOK_SECRET=$STRIPE_WEBHOOK_SECRET` after
  `:22`. A reference only; the file holds no values.
- `README.md` — **shared conflict spot.** The environment table (`:206`
  area, a new row); the "Stripe" paragraph (`:226-234`), completed; the
  settings sentence (`:546-549`); the "Memberships" section's bold
  paragraph (`:782-786`); the secrets table row (`:1511`); a new
  "Stripe webhook" subsection with the answers table, the recovery by
  resend, what differs from Prose, and the #619 warning if OD5 needs it.
- `Tests/AppTests/WebhookSettingsTests.swift` — the Stripe cases the
  issue's comments ask for; **existing tests change** (Test Strategy).
- `Tests/AppTests/AdminSettingsTests.swift` — `webhookURLIsShown` (`:455`)
  also checks the route table has that path.
- `Tests/AppTests/ProductionSettingsTests.swift` — `:179`: add
  `STRIPE_WEBHOOK_SECRET` to `composePassesTheStripeKeys`'s arguments;
  `:28-29`: the "not read yet" comment.
- `Tests/AppTests/AdminPostsTests.swift` — **shared conflict spot.** The
  write-route pin (`:797-`): one added line, `"POST /webhooks/stripe",`,
  directly above line `:839` (`"POST /webhooks/sendgrid", "POST
  /activitypub/inbox",`). It is above because the route is registered
  above SendGrid's.
- `Tests/AppTests/PublishScheduledPostsJobTests.swift` — **shared conflict
  spot.** `:69` `recurring.count == 4` becomes 5; the exact `jobs` list at
  `:71-75` gains `StripeWebhookJob.name` on an added last line; the comment
  above names cumulus#460.
- `Tests/AppTests/NewslettersTests.swift:355`,
  `Tests/AppTests/DigestsTests.swift:522` — `recurring.count == 4` becomes
  5.

### cumulus (docs only)

- `docs/plans/issue-460.md` — this plan, with the owner's answers added.
- `docs/issues/m5/README.md` — tick #460 (`:525`); add a box for each
  follow-up the owner agrees to file.

## Order of Operations

Run every build and test through the gate script.

0. **Before code.** Get the owner's answers to OD1 to OD5. Fetch and merge
   `origin/master` in the prose-swift worktree. Confirm the shared cumulus
   checkout is at or after `426c7c41` (the build fails on a missing symbol
   otherwise; tell the coordinator, do not move it yourself).

1. **Probes, as the first tests written** (each is a real test that stays):
   - P1. `Membership.where(\.id == m.id, \.updatedAt == m.updatedAt).updateAll(…)`
     matches a membership just read back from MongoDB. This is the
     conditional write's footing: a `Date` must compare equal after a BSON
     round trip.
   - P2. With the test database prepared, a second `create(on:)` with the
     same `stripeSubscriptionID` throws `ValidationFailed<Membership>` whose
     `errors[\.stripeSubscriptionID]` is not empty. If it throws something
     else, use `insert(on:)` and read `InsertFailed.failures` for code
     11000, and set both timestamps by hand.
   - P3. Two memberships with no `stripeSubscriptionID` both store
     (complimentary memberships and the sparse index).
   If P1 fails, stop and report: OD1-C needs another footing.

2. **`StripeEvent.swift`.** Decode with `StripeClient.decoder`
   (snake case, unix seconds). Decode twice from the same verified `Data`:
   first the envelope, then `data.object` as the shape for the type,
   through a small generic wrapper. Every field of the Checkout Session and
   invoice shapes is optional, so a `null` `parent` or
   `subscription_details` is "nothing to do", not a failure. A blank id
   counts as none. **Never look a membership up with a missing id.**
   Make `StripeClient.path(of:)` usable from here (drop `private`) for the
   coding path in the log line; log the path only, never
   `DecodingError`'s description.

3. **`Membership+StripeSyncable.swift`.**
   - `static func status(fromStripe:)`: `Status(rawValue:) ?? .incomplete`.
     The five raw values are Stripe's own.
   - `func applyStripe(_ subscription:, now:, on:) async throws -> Bool`:
     one `updateAll` on `\.id == id, \.updatedAt == updatedAt` that sets
     `status`, `canceledAt` (set or unset, always, as Prose `:60-61`), both
     periods **when `items.data` has a first element** (Prose `:52-58`
     leaves them otherwise) and `updatedAt`. It returns whether one
     document matched. The new `updatedAt` is `max(now, updatedAt + 2 ms)`,
     so a successful write always changes it; 2 ms and not 1 because BSON
     truncates to the millisecond.
   - `static func syncFromStripe(subscriptionID:using:now:on:)`: read the
     membership (none: return `nil`), **then** read Stripe, then
     `applyStripe`. `false` throws `MembershipChangedDuringSync`. The order
     matters: the Stripe read must come after the membership read, so a
     write that is not detected is always older than the data being
     written.
   - `static func activateFromCheckout(subscriptionID:subscriberID:using:now:on:)`:
     if a membership has the subscription, `syncFromStripe` and return.
     Otherwise read Stripe; find the tier with
     `MembershipTier.where(\.stripePriceID == price)` (none: return "no
     tier"); check the subscriber still exists; `create` the membership
     with the subscriber, the tier, the subscription's `customer`, the
     mapped status, both periods and `canceledAt`. A duplicate key means
     another worker created it: call `syncFromStripe` and return.
   - `static func cancelFromStripe(subscriptionID:now:on:)`: read the
     membership (none: `nil`), then one `updateAll` on `\.id` alone that
     sets `canceled`, `canceledAt` to `now` and `updatedAt` as above. No
     Stripe call.
   - `MembershipChangedDuringSync`: holds the membership's id; its
     description names the id and nothing else.

4. **`StripeWebhookJob.swift`.**
   `var eventID: String`, `var kind: Kind` (a `String` enum whose raw
   values are the four event types), `var subscriptionID: String`,
   `var subscriberID: ObjectID?`. `perform` builds the client with
   `job.application.stripe.client(over: job.application.client)` only for
   the kinds that read Stripe, calls the model function with `job.now`, and
   logs one `info` line with the event type, the event id, the
   membership's id and its status, or one line saying why nothing changed.
   `payment_failed` calls `syncFromStripe` (OD1). No `catch` that swallows.

5. **`StripeWebhooksController.swift`**, in the order of D2's table. The
   subscriber lookup is `Subscriber.where(\.email == Subscriber.normalize(email))`.
   No line logs the body, a header, the email or the secret.

6. **Boot and routes.** `WebhookSignatures.stripe`; `configureWebhooks`;
   `webhook_routes.swift`; the one line in `routes.swift`; the two lines in
   `configure.swift`; the settings controller.

7. **`SyncStripeSubscriptionJob.swift`.** Return unless
   `application.stripe.isConfigured`. Read
   `Membership.current.where(\.stripeSubscriptionID != nil)`. **Build the
   client only when that list is not empty**: other suites tick every
   schedule (`runRecurring` on an empty database enqueues every declared
   job), and this job must make no request there. For each membership:
   `try Task.checkCancellation()`; skip a blank id; read Stripe; write with
   `applyStripe`; a lost write is one `info` line. `catch let error as
   StripeError` logs one `error` line with the membership's id and
   `error.description`, and continues. Any other error propagates. Prose
   logs `e.message`; the port does not.

8. **Deploy files and README** (Files to Touch).

9. **Pins**: the five shared spots under "Changed".

10. **Gates on the final head**, each through the gate script: macOS
    `bin/check`, Linux `bin/linux-check --app <the worktree>`, and
    `bin/demo-m1`. State all three in the PR body with the head they ran
    on.

11. **The owner's manual check** (below). Its result goes in the PR body.
    It gates the merge, as #459's did.

12. **Ledger PR in cumulus**, merged after the prose-swift PR.

## Test Strategy

Swift Testing, real MongoDB, one database per suite, each suite `.serialized`
with the `.enabled` Mongo gate and `.testDatabases` (the
`everyMongoSuiteIsScoped` pin requires it). Every app is built with
`stubStripe` and with `configureWebhooks(app) { … }` given a known secret,
so neither the developer's Stripe keys nor a real webhook secret is read.
Bodies are signed in the test with `WebhookTestSignature.stripe`. Stripe's
answers come from `Fixtures/stripe/`. A stub with an empty queue fails the
request, so a stray call fails the test.

**Suite `StripeWebhookTests`** (`prose_swift_stripe_webhook_test`):

| Criterion | Test |
| --- | --- |
| A valid signed event answers 200 and enqueues exactly one job | `signedEventEnqueuesOneJob`, over the four types: 200, `queue.enqueued(StripeWebhookJob.self)` has one job with the expected fields, no `Set-Cookie` |
| The route takes no form token | `routeIsOutsideEveryGroup`: the route-table row has `checksFormToken == false` and no filters; the POST carries no token |
| Missing header | `refused(.noHeader)` |
| No `v1` | `refused(.noV1)` |
| Wrong secret | `refused(.otherSecret)` |
| A body changed by one byte | `refused(.changedBody)` |
| A timestamp older than 300 s | `refused(.oldTimestamp)`, signed `at:` 301 s ago; and `.futureTimestamp`, 301 s ahead (ADR 0072 decision 4) |
| Malformed JSON | `malformedBodyIs400`, over text that is not JSON, JSON with no `id`, JSON with no `type`; each correctly signed |
| `STRIPE_WEBHOOK_SECRET` unset | `unconfiguredRefusesEverything`: a correctly signed event is 400 and the app booted |
| The compare is the framework's | covered by cumulus `WebhookSignatureTests`; here `refused` checks the framework's `webhook refused` line appears once |
| Each refusal: 400, nothing enqueued | every `refused` case asserts the status, an empty `enqueued`, no membership written, and a body without "signature", "secret" or "timestamp" |
| Version mismatch | `versionMismatchIs400`, over `2026-08-26.dahlia`, `null`, absent and a version with no `.`: 400, nothing enqueued, one `error` line holding the event id, the type, the event's version and `StripeClient.apiVersion`, and not the body. `sameMajorIsRead`: `2026-12-16.endive` is accepted |
| Payment mode creates nothing | `checkoutInPaymentModeEnqueuesNothing` |
| An unknown email creates nothing | `checkoutForUnknownEmailEnqueuesNothing`: 200, no job, one warning without the email |
| Email case | `checkoutMatchesEmailInAnyCase`: `Reader@Example.COM` finds `reader@example.com`; `customer_email` is used when `customer_details` is absent |
| An invoice with no subscription changes nothing | `invoiceWithoutSubscriptionEnqueuesNothing`, over `parent` null, `subscription_details` null, the id null and the id blank |
| Types beyond the four | `otherTypesAreIgnored`: 200, no job |
| Half-configured (D3) | `paymentsNotConfiguredIs503`, over neither key, only the secret key, only the publishable key: 503, nothing enqueued, one `error` line |
| Enqueue failure (D2) | `storeFailureIsNot200`: with `StripeWebhookJob` removed from `queue.jobs`, a valid event is answered 500 and nothing is stored |
| Log lines never carry the secret, the signature or the email | `logsHoldNoSecrets`: runs one of each accepted event and one of each refusal, drains the queue, then checks every recorded message and metadata value against the webhook secret, the header's `v1` hex, the email and its local part, both stub keys and a marker placed in the body |

**Suite `StripeWebhookJobTests`** (`prose_swift_stripe_webhook_job_test`):

| Criterion | Test |
| --- | --- |
| Checkout creates one membership with subscriber, tier, customer id, status and both periods from the item | `checkoutCreatesTheMembership`: every field compared with `subscription.json`'s values; the one Stripe request is `GET /v1/subscriptions/sub_TestReader` with the pin header |
| An unknown price creates nothing | `checkoutForUnknownPriceCreatesNothing` |
| The subscriber was deleted since | `checkoutForMissingSubscriberCreatesNothing` |
| Two deliveries leave one membership | `checkoutTwiceLeavesOne`: the same job enqueued and drained twice |
| Two at once leave one membership | `checkoutRaceLeavesOne`: the stub answers the subscription with `.during { insert the membership }`, so the job's `create` meets the duplicate key and syncs instead. And `concurrentActivationsLeaveOne`: eight concurrent `Membership.activateFromCheckout` calls in a task group, one membership after |
| `updated` maps status, updates periods, sets and clears `canceledAt` | `updatedSyncsFromStripe`, over `active`, `past_due`, `canceled`, `incomplete`, `trialing`; `updatedSetsThenClearsCanceledAt` |
| Unknown status maps to `incomplete` | `unknownStatusIsIncomplete`, over `unpaid`, `incomplete_expired`, `paused` and an invented word |
| `deleted` cancels with `canceledAt` now | `deletedCancelsNow`: drained `at:` a chosen instant; `canceledAt` equals it; no Stripe request |
| `payment_failed` finds the membership by the subscription | `paymentFailedMarksPastDue`, with the `past_due` fixture |
| A complimentary membership is never touched | `complimentaryIsNeverTouched`: one complimentary and one paid membership stored; every one of the four jobs is run for another subscription id; the complimentary document is byte-equal before and after. This is the regression for Prose defect 2 |
| Interleaving 1 | `staleUpdatedAfterDeletedStaysCanceled` |
| Interleaving 2 | `paymentFailedAfterRecoveryStaysActive` |
| Interleaving 3 | `checkoutRetriedAfterCancellationIsCanceled` |
| Interleaving 4 | `updatedBeforeCheckoutEndsQuietly`: the job succeeds, makes no request and leaves no failed job |
| Interleavings 5 and 6 | `lostWriteIsRetried`: the stub's `.during` cancels the membership while the Stripe answer is in flight; the first drain throws `MembershipChangedDuringSync`, leaves `canceled` in place and leaves the job to retry; a drain at the retry instant ends with Stripe's state |
| Retries (D4) | `stripeFailureIsRetried`: a 503 answer; the drain throws `StripeError`; the job is still enqueued; `lastError` (read from `cumulus_jobs` by its name) holds no key and no email. `maxAttempts` is pinned if OD4 is accepted |
| The stored job holds ids only | `storedJobHoldsIdsOnly`: the `cumulus_jobs` document's payload has no key beyond the four (`subscriberID` is absent when `nil`) |
| Log lines carry the event type and the membership id | `successLineNamesTypeAndMembership` |

**Suite `SyncStripeSubscriptionJobTests`**
(`prose_swift_stripe_subscription_sync_test`):

| Criterion | Test |
| --- | --- |
| Registered at 03:00 | `scheduledDailyAtThree`: after `queue.reset()`, `runRecurring(at:)` at 02:59 UTC and at 03:00 UTC; `enqueued(SyncStripeSubscriptionJob.self)` gains its job at the 03:00 tick only. Follow `DigestsTests.schedulesFireAtTheirTicks` for draining the first call |
| Syncs only current memberships with a subscription id | `syncsOnlyCurrentPaid`: active, trialing, past_due, canceled, incomplete and complimentary memberships stored; the stub records exactly the two requests for the active and trialing ones |
| One failure is logged and the rest sync | `oneFailureDoesNotStopTheRest`: three memberships, the second answer a 500; the first and third are updated, one `error` line names the second membership's id, and the job succeeds |
| With payments not configured it does nothing | `doesNothingWhenNotConfigured`: `app.stripe` set to no keys after the stub is installed; no request, nothing written |
| No request when there is nothing to sync | `noMembershipsMeansNoRequest` |
| Interleaving 7 | `lostWriteIsSkipped`: `.during` cancels the membership mid-read; it stays `canceled`; the job succeeds |

**Changed suites:**

- `WebhookSettingsTests` gains the cases from the issue's comments: (a) an
  unset or blank `STRIPE_WEBHOOK_SECRET` boots, warns once naming it, and
  `.stripe` refuses a correctly signed event with `.notConfigured`; (b) a
  secret with a trailing newline verifies an event signed with the clean
  secret; a malformed SendGrid key still refuses boot with the Stripe
  secret set. **Existing tests change and this is not a regression:** the
  function now reads two variables, so `unsetKeyBootsWarnsOnceAndRefuses`
  counts the warnings naming its own variable instead of
  `warnings.count == 1`, and the two "no warning" tests pass a Stripe
  secret too.
- `AdminSettingsTests.webhookURLIsShown`: also asserts the route table has
  `POST /webhooks/stripe`, so the page and the route cannot drift.
- The pins listed under Files to Touch. They move because a route and a
  schedule were added.

**Mutants the implementer should check are caught:** the version check
removed; the configured check removed; the signature check moved after the
decode; `find_by` with a missing id allowed; `updatedAt` left out of the
conditional filter; the Stripe read moved before the membership read (only
`lostWriteIsRetried` can catch this one, so check it does); `canceledAt`
not cleared; the daily query without `current`; the email written to a log
line.

**Not provable in tests:** the real shapes of Stripe's events (the fixtures
are written from ADR 0083's path table, not captured), and Stripe's
behaviour. The manual check covers them.

## Owner's manual check (Stripe test mode)

Use a sandbox and `sk_test_`/`pk_test_` keys only. Record each result in
the PR body.

1. **The endpoint, through the API, at the pin.** For a server Stripe can
   reach:
   `curl https://api.stripe.com/v1/webhook_endpoints -u "$STRIPE_SECRET_KEY:" -d url=https://<host>/webhooks/stripe -d api_version=2026-11-18.endive -d "enabled_events[]=checkout.session.completed" -d "enabled_events[]=customer.subscription.updated" -d "enabled_events[]=customer.subscription.deleted" -d "enabled_events[]=invoice.payment_failed"`.
   The answer's `secret` is `STRIPE_WEBHOOK_SECRET`. The Dashboard can only
   make an endpoint at Stripe's latest version (Stripe docs,
   `webhooks/versioning.md`).
2. **Local, with the Stripe CLI.**
   `stripe listen --forward-to localhost:8080/webhooks/stripe --events checkout.session.completed,customer.subscription.updated,customer.subscription.deleted,invoice.payment_failed`.
   Put the `whsec_…` it prints in `STRIPE_WEBHOOK_SECRET` and restart the
   dev server. **The CLI does not deliver at the pin.** It delivers at the
   account's default API version, or at Stripe's latest with `--latest`
   (Stripe docs, `cli/listen.md`). Look at the first event's `api_version`
   (`stripe listen --format JSON`). It must end in `.endive`. If it does
   not, the app answers 400 and logs the version line: note that as a
   passed check of ADR 0083 decision 3, then add or remove `--latest`.
   Whether `--load-from-webhooks-api` delivers at the endpoint's version
   is not stated in Stripe's docs; do not rely on it.
3. Sync a tier. As a confirmed subscriber, subscribe and pay with
   `4242 4242 4242 4242`. Expect a 200 in the CLI, one membership in
   `memberships` with the subscriber, the tier, `cus_…`, `sub_…`, `active`
   and both period dates, "Manage subscription" on `/memberships`, and a
   `paid_only` post that opens. **This is track D's demo.**
4. `stripe events resend <the checkout event id>`. Expect 200 and still
   one membership.
5. Cancel in the portal, or `stripe subscriptions cancel sub_…`. Expect the
   membership `canceled` with `canceledAt`, and the paywall back.
6. Store a complimentary membership by hand (no `stripeSubscriptionID`),
   then `stripe trigger invoice.payment_failed`. Expect 200 and the
   complimentary membership unchanged.
7. `stripe trigger checkout.session.completed` (a payment-mode session).
   Expect 200 and no new membership.
8. Set a wrong `STRIPE_WEBHOOK_SECRET` and restart. Expect 400 in the CLI
   and `webhook refused` in the log. Remove `STRIPE_PUBLISHABLE_KEY`
   instead: expect 503.
9. Read the server log from steps 3 to 8. Expect no email address, no
   `whsec_`, no `sk_test_` and no `Stripe-Signature` value.
10. **ADR 0083's owner-run check**, where a reachable endpoint exists: make
    a second endpoint in the pinned major, resend an event made before it
    existed with `stripe events resend <id> --webhook-endpoint=<new id>`,
    and note the `api_version` it arrives with.
11. Do not press "Subscribe" as a `past_due` reader: that is #619.

## Non-Goals

- **#619** (what a `past_due`, `canceled` or `incomplete` reader is
  offered, and refusing a second checkout) and **#620** (rate limits).
  Separate issues. Do not touch `MembershipsController` or its views.
- Event-id deduplication, a table of processed events, or ordering by
  `created` (OD2). Stripe's docs say not to order by `created`.
- Events beyond Prose's four. No `invoice.paid`, no
  `customer.subscription.created`.
- Mail on a failed payment. Prose sends none.
- A new `StripeClient` method, an idempotency key or a change to ADR
  0083's surface. Re-reading uses `subscription(_:)`.
- Changing how Checkout identifies the reader (`client_reference_id`, or
  matching by Stripe customer). See Risks; it is a follow-up.
- Widening the daily sync (OD3), a circuit breaker in it, or batching.
- A rate limit, an IP allow-list or a per-route body limit on the webhook.
  ADR 0072 leaves the first two out; 1 MiB is far above a Stripe event.
- A boot warning for the half-configured state, or showing on the settings
  page whether the webhook secret is set. The 503 and its log line are the
  signal.
- An admin view of failed jobs, or a retry command.
- Any change in cumulus beyond the plan and the ledger. No framework code,
  no ADR edit.
- Refactoring `configureWebhooks` beyond adding the pair, or reordering
  `routes.swift` or the `jobs` list.
- Committing a real Stripe event as a fixture: real events hold an email.

## Risks

- **The fixtures are hand-written.** The event shapes come from ADR 0083's
  path table (stripe-ruby v21.1.0's classes), not from Stripe. A wrong
  shape shows as a 400 with a coding path in the log during the manual
  check. That is the design working, but it means a second round.
- **A reader whose Stripe email differs from their subscriber email pays
  and gets nothing.** A first Checkout locks the email to the
  subscriber's. A returning reader's Checkout names their Stripe customer,
  whose email they may have changed in the portal or the owner may have
  edited. Then no subscriber matches, the port logs the warning and grants
  nothing; or the changed email matches another subscriber, who gets the
  membership. This is Prose's behaviour and the criterion's ("an unknown
  email creates nothing"). **Recommended follow-up issue:** send
  `client_reference_id` at Checkout, or fall back to the subscriber of an
  earlier membership with the same Stripe customer. Not in this issue: the
  first changes #459's request and ADR 0083's form table.
- **The conditional write stands on `Date` equality through BSON** (probe
  P1). The framework's stamps are whole milliseconds. A membership written
  by another tool with sub-millisecond precision could never match;
  `mongosh`'s `new Date()` is millisecond precise, so the hand-made rows
  from #459's check are fine.
- **A lost write uses one of the job's attempts** and logs the queue's
  `job failed, retrying` line at `error`. It should be rare. If the log
  shows it often, the fix is a short loop inside the job.
- **The daily job can run long when Stripe is down:** one request per
  current paid membership, each up to 30 s, one after another, holding one
  of three worker slots. Prose behaves the same. A deploy cancels it after
  the 8-second grace and it starts again from the top on the next boot,
  which is harmless.
- **Every schedule tick in other suites now runs this job.** It must make
  no request without memberships (step 7 and its test). A suite that
  stores a current paid membership and ticks schedules with real keys in
  the developer's environment would reach Stripe; today only the
  membership suites store them, and they stub.
- **Test apps log one more boot warning** (`STRIPE_WEBHOOK_SECRET is not
  set`). A test that counts boot warnings may move; `WebhookSettingsTests`
  is the known one. Check `ProductionSettingsTests` and `StripeClientTests`
  if a count fails.
- **The unique index.**
  - It is sparse and `nil` is stored as an absent key, so complimentary
    memberships never collide (probe P3). A document that holds an
    explicit `stripeSubscriptionID: null` **would** be indexed, and two of
    them would collide: only a hand-written or imported document could
    have that.
  - It reaches a deployed database through the entrypoint's `App db
    prepare` on every start (`bin/docker-entrypoint`), and has since #458.
    A development database last prepared before #458 has no index, and two
    deliveries at once could then make two memberships: the README says to
    run `swift run App db prepare`.
  - Imported Rails data: prose-swift has no importer (read: none in `app/`,
    `bin/` or `script/`), and ADR 0083 records that Prose never ran in
    production. Prose's own index is unique, so its rows could only
    collide on a blank string, which Prose treats as complimentary. If an
    importer is ever written it must drop blank ids.
- **Parallel PRs** (prose-swift#84, #86, #87) add lines at the same spots
  in `configure.swift`'s `jobs`, `routes.swift`, the write-route pin and
  the job-name pin. Expect textual conflicts that are resolved by keeping
  every line; re-run the gates after the merge.
- **Stripe's sandbox retries only three times over a few hours**, so a
  refused event in the manual check is not redelivered for days as in live
  mode. Use `stripe events resend`.
- **`invoice.payment_failed` may be handled before Stripe has moved the
  subscription to `past_due`** (inferred; not checked). The re-read would
  then store `active`, and the `customer.subscription.updated` that follows
  stores `past_due`. The end state is right as long as that event arrives.
- **Between this merge and #619**, a live-mode deploy can double bill a
  `past_due` reader. See OD5.

## Complexity Assessment

**high** — a public endpoint that grants paid access, two jobs, writes that
must be safe under reordering and concurrency, three new suites, pins at
five shared spots while three PRs are open on the same files, and a manual
Stripe check that gates the merge. No framework work.

## Amendment, 2026-12-21: review fixes

The review of prose-swift#88 at 36181f2 had no blocking finding. The owner
approved four small fixes from it:

1. `StripeWebhookJob.perform` does nothing, with one warning, when its
   subscription id is blank. The controller never enqueues one. Test:
   `blankSubscriptionChangesNothing`, all four kinds.
2. Tests: `successLineNamesTypeAndMembership` covers the checkout too, and
   `concurrentActivationsLeaveOne` holds Stripe's answers until all eight
   have asked, so it proves seven refused inserts each synced.
3. The comment on `Membership+StripeSyncable.swift` says what workers with
   different clocks could do to a cancellation, and that the daily sync
   corrects it.
4. The PR lists one more known limit: a tier's price replaced during a
   checkout leaves a reader who paid without a membership, as in Prose.

## Amendment, 2026-12-21: the follow-on edits from #619

#619 (prose-swift#89) lands first, so prose-swift#88 makes the edits its
approved plan hands to whichever merges second.

- **E1 amends an acceptance criterion.** "Unknown status maps to
  `incomplete`" now reads: Stripe's `incomplete_expired` maps to `canceled`,
  and every other unknown status to `incomplete`. Stripe calls
  `incomplete_expired` terminal, and since #619 a membership that is not
  ended keeps its reader from subscribing again. Test:
  `incompleteExpiredIsCanceled`.
- **E2 amends OD3 and the daily job's criterion.** The sync covers every
  membership with a subscription id that is not `canceled`
  (`Membership.notEnded`), not only current ones. Tests:
  `syncsEveryPaidNotEnded` (was `syncsOnlyCurrentPaid`) and
  `recoveredPastDueIsActive`.
- **E3.** The README's "no live keys until #619" becomes: turn on Stripe's
  "Limit customers to one subscription" in live mode first.
- The doc comments on `Subscriber+Billable.swift` and
  `Membership+Ended.swift` follow.
