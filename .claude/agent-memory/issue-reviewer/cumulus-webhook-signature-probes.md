---
name: cumulus-webhook-signature-probes
description: How PR #489 (issue #441, ADR 0072 WebhookSignature.stripe / .sendGrid) was reviewed — no Blocking; fixture re-derivation with openssl, the plan-vs-PR-body disagreement on the Linux named check, and what #460/#468 inherit
metadata:
  type: project
---

PR #489 (issue #441, 2026-12-16) had no Blocking; three Should Fix, six nits.

**Why:** #460 (Stripe webhook) and #468 (SendGrid webhook) in prose-swift are
the first callers, and #469/#473 will reuse the crypto facts.

- **Read the plan's "named checks" section before grading a named check as
  unrun.** The PR body said the BoringSSL high-S check "has not been run";
  the plan recorded a planner probe in `swift:6.2-noble` that passed. What
  was actually owed was plan step 9, the committed suites on Linux. Grade
  the named check partly met and the owed run as Should Fix, not Blocking,
  when source evidence agrees.
- **Fixture provenance can be re-derived in one command block, no build:**
  `shasum -a 256` against the README table; `{ printf '%s.' $t; cat payload; }
  | openssl dgst -sha256 -hmac $secret` for Stripe; `base64 -d` the key and
  signature then `openssl dgst -sha256 -verify pub.der -keyform DER` for
  ECDSA; `openssl asn1parse` shows whether S is high (both vectors were).
  Grep the diff for `PRIVATE KEY`.
- swift-crypto 4.5.2: `MessageAuthenticationCode.==` and
  `HMAC.isValidAuthenticationCode` both end in `safeCompare`; BoringSSL's
  `crypto/fipsmodule/ecdsa/ecdsa.cc.inc` has no low-S check.
- Unpinned after this PR: first-`t`-wins and duplicated headers
  (`headers.first`); `configureWebhooks` exists only as a test-local copy of
  the ADR sample, so the boot refusal and unset warnings must be tested in
  prose-swift by #460/#468; the Stripe secret is untrimmed by ADR decision 5
  (a trailing newline is "configured" and refuses everything).
- The "disk nearly full" note in a request can be stale: `df` showed 97 GiB
  free. `swift test --skip-build --filter "A|B"` on the existing `.build`
  ran the two suites in seconds.

**How to apply:** for #460/#468 reviews, look for a prose-swift boot test of
`configureWebhooks` (bad key throws, two warnings) and whether the Linux run
of `WebhookSignatureTests|WebhookRequestTests` was ever recorded.

Related: [[cumulus-signed-message-probes]], [[cumulus-form-token-probes]],
[[cumulus-review-workflow]].
