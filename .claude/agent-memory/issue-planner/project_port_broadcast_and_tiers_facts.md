---
name: cumulus-port-broadcast-and-tiers-facts
description: Facts from planning #458 (membership tiers, first ADR 0071 broadcast in prose-swift) that #459-#461, #466, #467, #470 reuse - an app test must never open an admitted stream in the in-memory tester, a staff user replaying a signed token is admitted by design, broadcast components cannot read Current, Prose sidebar and tier facts issue bodies omit, env-dependent Stripe state in tests
metadata:
  type: project
---

Planned 2026-12-17 (cumulus 6b657ae, prose-swift 42164bb, prose-rails c176ff7). Nothing was built; re-check before citing.

- **An app test cannot observe an admitted SSE subscription.** `streams.close()` and
  `subscriberCount` are `package`, and the in-memory tester collects the whole body, so a GET of
  `/admin/streams?s=<valid token>` by a signed-in staff user never returns. App tests pin only the
  refusals (answered before a stream opens) and use `streams.record` for content. ADR 0071
  decision 10 makes this deliberate, so it is not a gap.
- **"Only admins may subscribe" is true only through the page that signs.** ADR 0071 decision 6
  mounts `Routes.adminStreams` under `RequireAuthentication` alone (writers need the AI chat) and
  rejects binding a token to its viewer: a writer replaying an admin's token is admitted for a
  day. Tokens are bound to their route (2026-12-16 amendment), so a second `Broadcasts` route under
  `RequireAdmin` would enforce it with no new API, but that departs from the ADR's sample: flag
  it for the owner, do not plan it silently.
- **A broadcast component must not read `Current.*`.** A job has no request scope, and an unset
  `RequestLocal` traps the process. Pass request-derived facts (payments configured) as props.
- Before #458 prose-swift had no `Broadcasts` route, no `app/streams/`, no `StreamName`
  extension: the first broadcast port creates `admin_streams_routes.swift` and
  `StreamName+Prose.swift`, later ones add a member.
- **Prose facts the #458 body omits:** tiers have no delete button anywhere (destroy is
  route-only); `stripe_product_id` has a unique index too; `restrict_with_error` counts
  memberships of every status; the sidebar's Memberships section shows only when payments are
  configured, and its three icons (`collection`, `user-group`, `currency-dollar`) are missing
  from `AdminHelper::ICONS`, so the links render without an icon; `currency` is validated for
  presence only; `ApplicationJob` has no `retry_on` (Cumulus jobs retry 5 times by default);
  Prose's seeds create no tiers.
- **Stripe state in tests follows the developer's environment** unless the suite's database
  helper calls `configureStripe(app) { _ in nil }` (as `AdminSettingsTestDatabase` does) or
  `stubStripe`. Anything rendered from `app.stripe.isConfigured` needs one of the two.
- Adding a model to `app.cumulus.models` moves three strings: `SeedsTests.seededLine`,
  `productionSeededLine`, and `EXPECTED` in `bin/demo-m1`.
- Template shapes that compile (probed with a sibling worktree's `cumulus-template-compiler`):
  a component whose root is `<tr>`, `@if let x { <TurboStreamSource subscription={ x } /> }`
  above the page markup, `value={ n > 0 ? String(n) : "" }`.
- The shared cumulus checkout can lag origin/master; diff `Sources` between the two SHAs to see
  whether the lag matters before asking for a pull.

**Why:** each shaped a test, a file or a flagged question in the #458 plan.

**How to apply:** #459-#461 (memberships), #466/#467/#470 (the other three broadcasts). Related:
[[cumulus-port-stripe-facts]], [[cumulus-port-admin-twin-facts]], [[cumulus-streaming-response-facts]],
[[cumulus-port-admin-layout-facts]].
