---
name: cumulus-membership-tiers-port-probes
description: Review notes for #458 (prose-swift PR #60 + ledger #552, membership tiers admin, Stripe sync job, first ADR 0071 broadcast in the port) — no Blocking; the edit-during-sync hole in the "locked once synced" rule, a dead private Mongo making a re-run vacuous, sidebar now reading Stripe state on every admin page
metadata:
  type: project
---

#458 (2026-12-17): no Blocking, five Non-blocking. Read-only review plus one
test run. About 35 tool calls, a third of them waiting for a gate slot.

**Why:** #459 to #461 build on these models and on the same job shape
(Stripe call, then a conditional `updateAll`); #466, #467 and #470 port the
other three broadcasts onto `Routes.adminStreams`.

**How to apply:**

- **A "locked after the external call" rule has a hole the width of the
  call.** The job reads the tier, calls Stripe, then stores the id with a
  claim that checks only "id still nil". A form save landing during the
  HTTP call changes the price; the id is then stored against the new
  values and the lock makes the mismatch permanent. Ask for the claim to
  also match the values that were sent. Check every job in #459 to #461
  that sends stored fields to Stripe and then stores an id.
- **Check the private Mongo port before trusting a re-run.** `nc -z
  localhost <port>` first. The port named in the request (27045) was down,
  so 892 of 1131 tests skipped and the run still printed "passed" in 5
  seconds. A run that fast is a skipped run. Do not switch to another
  session's port; report the suites as not re-run.
- **Gate slots can take 15 minutes** when Linux container builds hold both.
  Start the run first, read while it waits.
- **A layout that reads environment-derived state makes every admin suite
  follow the developer's environment.** `LoadAdminLayout` now reads
  `app.stripe.isConfigured`; only two of about eighteen test database
  helpers call `configureStripe(app) { _ in nil }`. Probe: run the suite
  with placeholder `STRIPE_SECRET_KEY` and `STRIPE_PUBLISHABLE_KEY` set.
  Any later sidebar section keyed on configuration has the same shape.
- **Stream criteria of the form "only X may subscribe"** are met through
  the signing page, by ADR 0071 decision 6 and an owner choice; a staff
  user replaying a token is admitted and no app test can show it (an
  admitted GET never returns in the in-memory tester). Grade as met, and
  check the PR body and README do not claim more than the tests show.
- **"Retried five times" is usually wrong:** `maxAttempts` is 5 tries, so
  four retries. Grep README and doc comments for the phrase.
- **Manual check owned by the owner:** when the request says not to block
  on it, list it as open, and say the ledger PR (which ticks the box and
  carries `Closes`) should wait for it. Tell whoever runs it about ADR 0071
  decision 8: a sync that finishes before the page's `EventSource`
  connects leaves the badge until a reload, and that is not a wiring bug.
- Fine and not worth repeating: blank form values decode to `nil` for
  optional fields, so a blank price is a 422, not a 400; `create` leaves a
  `nil` optional out of the document, which the sparse unique test proves
  with two unsynced tiers; broadcasts are in-process and the worker runs in
  the web process (ADR 0040, 0071 decision 2).

Related: [[cumulus-sse-broadcast-probes]], [[cumulus-site-settings-port-probes]],
[[cumulus-post-ownership-port-probes]], [[cumulus-update-all-batches-probes]].
