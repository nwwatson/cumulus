---
name: cumulus-fresh-db-default-probes
description: Review of cumulus #388 (prose-swift PR #37 + ledger PR #491, no Blocking, 2026-12-16) — a one-expression app fix with a two-PR shape; the checks that settle it quickly and the shared-machine test rules for M5 parallel sessions
metadata:
  type: project
---

#388 (public pages 500 on a fresh database) was fixed in prose-swift only:
`LoadSiteContext` reads `SiteSetting.first ?? unsavedDefault`. The cumulus PR
was a ledger tick plus the plan. No Blocking.

**Checks that settled it in minutes:**
- Grep every `SiteSetting.single|current|first` caller and place each one on
  a request path or a job; the only leftover `single` caller was a job that
  cannot run before an admin exists.
- A test on master that pinned the old fault (`SeedsTests` asserted 500 on
  `/`) is the counterfactual for the new test; no mutant build was needed.
- "Writes nothing" is pinned only by a count before and after on a database
  no other suite names; grep the database name to confirm it is private.
- "Fresh *production* database" was proven in `.testing`; grade it met when
  the request path has no environment branch (grep `app.environment` in
  `app/config`) and say a container run was not made.

**Two-PR trap:** the cumulus ledger PR says `Closes #388` while the fix is in
the prose-swift PR. Always flag the merge order (prose-swift first) as
Non-blocking.

**Why:** small app-only fixes in M5 arrive as a prose-swift PR plus a cumulus
ledger PR, and the review file is asked for at `docs/reviews/issue-N.md`
again (the "never write report files" rule is overridden when the request
names the path).

**How to apply:** M5 runs many sessions on one Mac. Heavy commands go through
`/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <label> …`
against the per-issue Mongo port named in the request. In prose-swift,
`SiteTestDatabase.suffix(of:)` appends the URL's database suffix to every
suite database, so on a private port plain `/prose_swift_test` keeps each
suite on its own database. A filtered run of five suites took under two
minutes with a warm build. Related: [[cumulus-review-workflow]],
[[cumulus-port-page-probes]], [[cumulus-auth-port-probes]].
