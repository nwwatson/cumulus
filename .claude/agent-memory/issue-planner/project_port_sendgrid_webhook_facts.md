---
name: cumulus-port-sendgrid-webhook-facts
description: Facts from planning #468 (SendGrid event webhook port in prose-swift) that later webhook, analytics and segment ports reuse - configureServices reads the real environment in tests, Ruby round(1) vs Swift %.1f, shared route pin, resolver is sync, ADR 0078 overrides issue text, staged configureWebhooks
metadata:
  type: project
---

Planned 2026-12-16 (cumulus 22c495e, prose-swift f3a9753, prose-rails c176ff7). Read, not built; re-check before citing.

- **Ruby `Float#round(1)` is not Swift `%.1f`.** Probed: 1 of 400 as a percentage is `0.3` in Ruby and
  `0.2` with `String(format: "%.1f", …)`. Round first
  (`(x * 10).rounded(.toNearestOrAwayFromZero) / 10`), then format. Any port of Prose's
  `TimeBucketing#percentage` / `percentage_change` needs a 1/400 pin.
- **prose-swift test apps call `configureServices`, which reads the process environment** (and Vapor
  loads `.env`). Anything configured from an env var must be re-installed by the test through the
  function's `environment:` closure; never rely on the default app being "unset".
- **`Segment.resolve` was sync** (labels and dates are plain conditions). A criterion that needs another
  collection (engagement reads deliveries) forces an async resolver; ids come from
  `count(groupedBy: \.subscriberID).keys`, then `.in` / `.notIn` on `\.id`. Conditions on the same
  field are ANDed under `$and`, so a second `\.id` condition is safe.
- **Issue bodies lag the ADRs for the same feature.** #468's "test with the file delivery" contradicts
  ADR 0078 decision 3 (FileDelivery writes no metadata); its `unique_args` reading contradicts ADR 0078
  (top level only); the issue never mentions `Mail.tracking`, without which opens and clicks never
  arrive. Read the ADR's Consequences section for the issue before its acceptance criteria.
- **ADR sample app code can cover more than the issue at hand.** ADR 0072's `configureWebhooks` reads
  the Stripe and SendGrid variables; prose-swift had no Stripe route. The plan staged it (SendGrid
  member only, loop over pairs) and carried the Stripe test cases to #460 by comment, because a boot
  warning about a route that does not exist is a false message.
- **ADRs leave "named checks" for consumer issues** (0072 decision 10 names #468 for the 768 KB batch
  size). Grep the ADR for the issue number before planning.
- Prose's `l(time, format: :short)` is `"%b %d, %H:%M"`; the port's delivery log prints `shortDate`
  (date only), a divergence that predates #468.
- Prose facts: `webhook_processor.rb` returns unless a delivery row exists, even for
  spamreport/unsubscribe; `bounced_at` moves on every bounce; times are `Time.current`, not the event's
  timestamp; no index on `newsletter_deliveries.sent_at`.
- Owner-only checks (a live SendGrid account, a public URL) are planned as a local openssl+curl
  rehearsal in-session plus a pending box, with a follow-up issue only on the owner's agreement.

**Why:** #460 (Stripe webhook), #469 (outgoing webhooks) and any analytics port hit the same pins.

**How to apply:** cite when planning #460, #469 or another query-object port. Related:
[[cumulus-webhook-and-crypto-facts]], [[cumulus-mail-facts]], [[cumulus-port-admin-twin-facts]],
[[cumulus-response-header-gap]], [[re-probe-issue-claims]].
