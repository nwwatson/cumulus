---
name: cumulus-public-memberships-port-probes
description: Review notes for #459 (prose-swift#83 + ledger #616, public memberships, Stripe Checkout and portal) — no code Blocking; the owed manual Stripe check, unfiled plan follow-ups, what #460/#461 inherit
metadata:
  type: project
---

#459 (2026-12-18, head 8c11f26): no Blocking in code; one process gate (the
owner's Stripe test-mode check, which the issue places in the PR, was "not
yet done"); six Non-blocking. Read-only, about fifteen tool calls, no test
run (three gates already recorded on the head).

**Why:** #460 (webhook) and #461 (admin) build on this controller, the
`Viewer.isPaidMember` wiring and `public/502.html`.

**How to apply:**

- **A manual check the issue assigns to the PR is a merge gate, not a code
  finding.** Report "no blocking code findings" plainly and list the gate
  separately, with the steps. Same shape as #503 and #447.
- **Plan risk lines that say "worth an issue" or "a follow-up could" are
  usually unfiled.** Here: second subscription for a `past_due`/`canceled`
  reader (double billing once #460 lands) and no rate limit on the checkout
  POST. `gh issue list --search` showed neither.
- **`OffSiteRedirectRefused` holds the URL in a public field** and Vapor
  logs an uncaught error with `String(reflecting:)`. The app catches it;
  the ADR 0077 sample does not. Check each new `.redirect(toExternal:)`
  caller for the catch until cumulus redacts it.
- **Filter-order claims in doc comments need their own test row.** "Token
  check runs before the gate" survived: the gate test posts a valid token
  and the token test runs with payments on.
- Facts worth not re-deriving: signed cookies are `SameSite=Lax`, so the
  GET back from Stripe stays signed in; Turbo 8 prefetch skips
  `data-turbo="false"` links; `ErrorPagesMiddleware` serves any
  `public/<status>.html`, so a new status page needs no framework change;
  `StubClient` fails an unqueued request, which is what makes
  `stub.requests.isEmpty` a real "no Stripe call" check.
- For #460: `public/502.html` says "Nothing was charged", true only for
  session creates. Flag any charging call that reuses the 502.

Related: [[cumulus-stripe-idempotency-probes]], [[cumulus-webhook-signature-probes]],
[[cumulus-review-workflow]].
