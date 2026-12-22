---
name: cumulus-stripe-webhook-port-probes
description: Review notes for #460 (prose-swift#88, Stripe webhook + StripeWebhookJob + daily sync) — no Blocking, read-only; the checks that settle a compare-and-set on updatedAt, and which stub gaps to look for
metadata:
  type: project
---

#460 (2026-12-21, prose-swift PR 88 at local 36181f2): no Blocking, a few
nits. Read-only, nothing run (the coordinator's `bin/check` was running in
the same worktree); about 25 tool calls.

**Why:** #461 (complimentary grants, `Membership#cancel!`) and #619 add more
writers to `memberships`; the conditional write in
`Membership+StripeSyncable.swift` only holds while every writer moves
`updatedAt`.

**How to apply:**

- **Compare-and-set on `updatedAt`: check three things by reading.** (1) the
  membership is read before Stripe; (2) every writer, the unconditional
  cancel included, moves `updatedAt` to a value that cannot equal the old
  one (`max(now, updatedAt + 2 ms)`, BSON truncates to ms); (3) `now` is
  `JobContext.now`, the claim time, not the wall clock, so two jobs can
  carry equal or reversed `now`s. The mutants that matter (drop the
  condition, read Stripe first, cancel without the bump) are all caught by
  one test that cancels inside the stub's `.during` answer.
- **A new writer that `save`s a membership (#461) replaces the document and
  must be checked against this**: does `save` move `updatedAt`, and does it
  overwrite a webhook's write made since its read.
- **`StubClient` turns an unanswered request into `StripeError.transport`.**
  A job that catches `StripeError` (the daily sync) therefore does not fail
  on an unexpected request; such tests must assert request counts. They did.
- **The framework verifier was not re-reviewed** (#441); what the app owes
  is: nothing parsed before `verifiedWebhookBody`, both decodes use the
  returned `Data`, the secret trimmed at boot (ADR 0072 leaves it
  untrimmed), boot-warning tests in `WebhookSettingsTests`. All present.
- **Unauthenticated requests cost two warning lines each** (`webhook
  refused` plus Vapor's `Bad Request`) and the route has no `RateLimit`,
  as its SendGrid sibling and Prose. Reported as a note, not a finding.
- AC wording that the code reads loosely and the plan justified: "enqueues
  exactly one job" (no-op events enqueue none), "03:00 in the app's time
  zone" (UTC; no setting exists). Grade met, say so.
- Unpinned nits left: the checkout job's success line (membership id) has
  no test; `activateFromCheckout` has no blank-id guard of its own.

Related: [[cumulus-webhook-signature-probes]], [[cumulus-stripe-idempotency-probes]],
[[cumulus-update-all-batches-probes]], [[cumulus-review-workflow]].
