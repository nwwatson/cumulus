---
name: cumulus-stripe-idempotency-probes
description: Review notes for #549 (prose-swift#78 + ledger #610, Idempotency-Key on Stripe product/price creates) — no Blocking; per-request recovery text, the third ADR spot, the unpinned second call site
metadata:
  type: project
---

#549 (2026-12-18): no Blocking, three Non-blocking. Read-only; about ten
tool calls. Key is `<scope>-<sha256 of "POST <path>\n<form body>">`, built
in `StripeClient`, scope `membership-tier-<id hex>`.

**Why:** #459 to #461 add more Stripe calls (checkout, portal, webhook) and
will decide their own keys; the same checks apply.

**How to apply:**

- **Re-derive pinned digests with `shasum -a 256`** from the pinned form
  body (`printf 'POST /products\nname=Gold' | shasum -a 256`; double the
  `%` in printf). A literal that matches proves key bytes = sent bytes.
- **Recovery text must be checked per request, not per record.** A key made
  from a body digest changes only when *that* body changes. The README said
  "change the name or description" to get past a saved `500`; the price
  body holds neither. Read each create's form before accepting such a line.
- **When a plan lists N places an ADR contradicts the change, count the
  amendment notes.** Plan named three in ADR 0083 (surface bullet, decision
  6, out-of-scope list); the ledger amended two.
- **Two call sites passing the same argument: check each is pinned.** Only
  the product retry test checked the scope prefix; a constant scope on the
  price call survives every test.
- Mutants were judged by reading (edits are off-limits and a scratch copy
  breaks prose-swift's `../cumulus` path). `expectOne`'s default of "header
  absent" is what pins the calls that must send no key.
- Fine and not worth repeating: no path clears a stored Stripe id
  (`readonlyFields`), so a replayed product id cannot be stale; an edit
  back to old values inside 24 h reuses the first price, which is correct.

Related: [[cumulus-membership-tiers-port-probes]], [[cumulus-webhook-signature-probes]],
[[cumulus-review-workflow]].
