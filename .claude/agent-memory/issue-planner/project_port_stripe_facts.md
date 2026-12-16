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
