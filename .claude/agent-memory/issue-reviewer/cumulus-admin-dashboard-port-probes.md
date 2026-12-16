---
name: cumulus-admin-dashboard-port-probes
description: Review of cumulus #456 (prose-swift PR #50, admin dashboard and per-post dashboard, no Blocking, 2026-12-16) — the checks for a read-only analytics port with a writer scope, and the two gaps it left
metadata:
  type: project
---

#456 ported Prose's dashboard and post dashboard as app code
(`DashboardReport`, `PostDashboardReport`, `Trend`, `Percent`,
`Query<Post>.live`). No Blocking, two Should fix. About 20 tool calls: read
everything, one focused gate run (67 tests, 6 suites, 24 s), no mutants.

**Checks that produced findings:**
- **A scope named by the issue but not pinned.** Top engaged uses
  `posts.live`; the test seeds only a draft and past-dated posts, so
  `where(\.status == .published)` would pass. For any `live` criterion ask
  for two rows: scheduled with a past date (in), published with a future
  date (out).
- **A new link into a nested route under a slug-keyed `Resources`.**
  `/admin/posts/new/dashboard` is unreachable (literal `new` wins, ADR 0037;
  only `new/edit` has an alias; `NestedMember.swift` says so for nested
  routes). Post slugs do not reserve `new`. No cumulus issue existed on
  2026-12-16. Reasoned, not run. Raise it whenever a port links titles to a
  nested route.

**Checks that came back clean (cite, do not redo):**
- Count database calls by reading `load`: 22 and 8+1 matched the PR body.
- `Percent.rounded` matches Ruby's `round(1)`; `-0.0` is printed `0.0` on
  purpose. Rails' previous window is inclusive at both ends, so a row
  exactly 30 days old counts twice.
- Rails `Post.published` is the enum status scope; `Post#user` maps to the
  author `Identity` in the port.
- No route in the signed-in admin group is admin-only, so newsletter and
  traffic links are fine for writers.
- `chart_controller.js`: `cmp` against prose-rails.

**Why:** #450, #466, #467 and the REST API ports call the same
`Post.editable(by:)` scope and link into the same nested routes.

**How to apply:** owner-approved interpretations arrive in the review
request; grade them met. The growth page's "latest post" card (from #455)
still prints a site-wide title to writers, unlinked. Related:
[[cumulus-post-ownership-port-probes]], [[cumulus-page-view-port-probes]],
[[cumulus-admin-posts-port-probes]], [[cumulus-hidden-route-probes]].
