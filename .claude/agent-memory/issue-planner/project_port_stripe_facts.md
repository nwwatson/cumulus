---
name: cumulus-port-stripe-facts
description: Facts from planning #457 (Stripe integration design for prose-swift) that #458-#461 and any outbound-HTTP port reuse - Stripe version majors and the webhook-endpoint version rule, Vapor Client stubbing through app.clients.use, form-encoding limit, String(reflecting:) error logging, where to read the stripe gem
metadata:
  type: project
---

Planned 2026-12-16 (cumulus dc381ad, prose-swift f46546b). Probed on macOS 6.4.4 only unless said.

- **An issue's "current version" of an external API goes stale in weeks.** #457 called
  `2026-08-26.dahlia` current; stripe-ruby master was already on `2026-11-18.endive` (new major
  2026-09-30). Check `raw.githubusercontent.com/stripe/stripe-ruby/master/lib/stripe/api_version.rb`
  and `docs.stripe.com/changelog/<major>.md` (plain markdown, curl-able, has a "Breaking change?"
  column per entry). Stripe ships a breaking major about twice a year; monthlies are additive.
- **Stripe webhook endpoints:** the Dashboard creates an endpoint only at the latest version;
  any other needs the API's `api_version`. An event's `data` is rendered once and never changes,
  and an endpoint's version cannot be edited, so "answer 400 and Stripe retries after a fix" is
  false: recovery is a new endpoint plus re-sent events. Compare the major (text after the last
  `.`), not the whole string.
- **The stripe gem is not installed locally;** read it at a tag from raw.githubusercontent.com.
  Generated resource classes (`lib/stripe/resources/*.rb`, `attr_reader` lines) are the evidence
  for which JSON paths exist at a version.
- **Stubbing Vapor's `Client`:** a `final class` conforming to `Client` (`eventLoop`,
  `delegating(to:)`, `send(_:)`; the rest default) with a `Mutex` for recorded requests, installed
  by `app.clients.use { _ in stub }`, sits behind both `app.client` and `req.client`. Builds clean
  under warnings-as-errors with typed throws. ADR 0074's stub server is for clients that use
  AsyncHTTPClient directly.
- **Vapor's `URLEncodedFormEncoder` has no indexed arrays** (`line_items[0][price]`); hand-build
  an ordered pair list, which also makes body bytes pinnable.
- **Vapor's ErrorMiddleware logs a non-Abort error with `String(reflecting:)`**
  (`Logger+Report.swift:33`): an enum error with associated values prints all of them unless it
  has `CustomDebugStringConvertible`. Secrets or provider messages in associated values leak.
- **prose-swift layout facts:** no `app/services/` yet (ADR 0074 names `app/services/AI/`);
  optional env vars are listed in `.env.example`, `compose.yaml` (`${VAR:-}`), the README table
  and `ProductionSettingsTests`; `setting(_:in:)` in `configure.swift` trims.
- **Scratch Vapor-only package** (`.package(url: vapor, exact:)`, one executable target) cold-builds
  in about 3 minutes through the M5 gate script; cheaper than copying prose-swift for a pure
  Vapor-API probe.
- A coordinator may redirect a design issue into an ADR mid-plan, and ADR numbers are claimed
  by unmerged work: plans say "take the next free number at commit time".

**Why:** #458-#461 build on this client; #452/#469/#473 make outbound calls with the same choices.

**How to apply:** cite when planning those issues or any port that pins an external API version.
Related: [[cumulus-port-sendgrid-webhook-facts]], [[cumulus-webhook-and-crypto-facts]],
[[cumulus-mail-facts]], [[re-probe-issue-claims]].

## Idempotency (planned #549, 2026-12-18; Stripe docs read, nothing tried live)

- Stripe's docs are curl-able as markdown: `docs.stripe.com/api/idempotent_requests.md` and
  `docs.stripe.com/error-low-level.md`.
- API v1 saves the first answer per key once the endpoint starts, **errors included**: a `500`
  or an in-endpoint `4xx` is replayed to every retry for at least 24 h. Errors before execution
  (validation, bad key, rate limit, `409` same-key-in-flight) are not saved. A replay carries
  `Idempotent-Replayed: true`. Stripe says not to rotate the key after a `500`.
- Same key + different parameters is refused for the key's life, so a key made only of
  "record id + kind" breaks whenever the sent values can change between attempts. Fold a digest
  of the exact body bytes into the key; then key and bytes change together.
- A stable key therefore trades "retry heals a transient 500" for "no duplicate": raise it as an
  owner decision in any plan that adds keys to a queued create.
- `JobContext` exposes `application, db, queue, logger, attempt, now` only: no job id, so a
  per-job key is not available to app code.
- ADR 0083 says "No idempotency key and no retry" in its surface section and lists keys as out
  of scope; a plan that adds one needs a dated in-place `*Amended …*` note (ADR 0040 precedent).
- prose-swift worktrees resolve cumulus at `../cumulus` (the shared checkout); a coordinator may
  forbid reading it, which blocks a build. Say so in the plan instead of building.

## Webhook and queue-safety facts (planned #460, 2026-12-21; code read, nothing built)

- **The queue keeps what a job carries.** `cumulus_jobs.payload` is the job's fields, kept for
  good once a job is parked as failed; `lastError` and the log line are `String(describing:)` of
  what `perform` threw (`JobRunner.swift`). A webhook job therefore carries ids only, and the
  action resolves anything personal (a subscriber by email) before it enqueues.
- **"Idempotent" is not "order-independent".** `save` replaces the whole document, so two jobs
  on one record overwrite each other. The pattern planned: read the record, then re-read the
  provider, then `updateAll` filtered on the `updatedAt` that was read; bump `updatedAt` by at
  least 2 ms (BSON truncates). A wrongly granted state heals at a daily sync of current rows; a
  wrongly withheld one does not.
- **Stripe docs (curl `docs.stripe.com/<page>.md`):** delivery order is not guaranteed and
  `created` must not be used for ordering (`webhooks.md`); retries run three days live but only
  three times in a sandbox; resend works 15 days (Dashboard) or 30 (CLI); `canceled` is terminal
  (`billing/subscriptions/overview.md`); `stripe listen` delivers at the account's default
  version, or the latest with `--latest`, never an endpoint's (`cli/listen.md`).
- **A new recurring job runs in other suites:** `runRecurring` on an empty database enqueues
  every schedule, so the job must do nothing (no outbound call) without its data. Pins that move:
  `recurring.count` in NewslettersTests, DigestsTests and PublishScheduledPostsJobTests, and the
  exact job-name list in PublishScheduledPostsJobTests.
- **"Added lines only" at a pinned route list:** register the new route above its neighbour, so
  the pin gains a whole new line instead of an edit inside a shared one.
- `configureWebhooks` reading a second variable breaks `WebhookSettingsTests`'
  `warnings.count == 1`.
- A recursive `grep` from a repo root reads `.env`; name paths when a coordinator forbids it.
- An ADR aside about a consumer issue ("#460's job keys on the event id", ADR 0072 decision 4)
  can contradict that issue's out-of-scope list: raise it as an owner decision, do not pick.
