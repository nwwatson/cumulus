---
name: cumulus-port-analytics-facts
description: Facts for port issues that build admin analytics pages in prose-swift (read while planning #455, 2026-12-16) — Rails Post.published is the enum scope not live, top-posts join counts unsubscribed, no Mongo command counter in tests, grouped counts have no server-side limit or projection, filled series break "empty?" checks, chart JS has no resize listener, M5 gate script and per-issue Mongo containers
metadata:
  type: project
---

Read 2026-12-16 (cumulus 22c495e, prose-swift 2d91dbf, prose-rails c176ff7). Nothing was built or probed; re-check before citing.

- **Rails `Post.published` is the enum scope** (`status == published`, no `published_at <= now`). prose-swift's `Post.live` is a different set (published or scheduled, and due). Analytics queries (`subscriber_growth_query.rb`, `post_views_query.rb#top_posts_by_engagement`) use `published`.
- **`top_posts_by_subscribers` does not use `Subscriber.confirmed`**: it joins on `confirmed_at IS NOT NULL` only, so unsubscribed subscribers count; `most_recent_post_subscribers` on the same page does use the scope. Issue bodies summarise both as "confirmed".
- **No way to count Mongo commands** in prose-swift tests or CumulusTesting. "Bounded queries" criteria go by code review with a per-page call table in the PR; put every call in one `load` function with no call in a loop.
- **`count(groupedBy:)` has no server-side sort/limit and there is no projection terminal.** "Top N" lists are cut in Swift; joining posts loads whole documents. A second caller (#456) is the point to file a gap.
- **Zero-filled `DateBucketCounts` are never empty** for a bounded range, so Rails' `if @data.empty?` empty-state texts need another condition (total == 0). For `all`, fill from the first bucket (ADR 0076 §3).
- **Chart controllers draw once in `connect()`**; no resize listener. The SVG scales by `viewBox` + `w-full`. The JSON is an object and `Object.entries` order is bar order, so `.sortedKeys` is load-bearing.
- **Unverified at planning time:** whether `count(groupedBy:)` decodes a String-raw-value enum key (`PostView.Source`).
- **Pins a new JS file moves:** `AppTests.swift` import-map key set (near line 116). `pinAll` covers `controllers/` and `lib/`, so `importmap.swift` itself does not change.
- **M5 parallel sessions:** heavy runs go through `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <label> <cmd>` (two slots); each issue has its own Mongo container (`mongo-<n>`, own port) passed as `CUMULUS_TEST_MONGO_URL`. Port worktrees are `prose-swift-<n>`. The coordinator fast-forwards the shared `../cumulus` checkout; do not move it yourself.
- Rails `admin_post_dashboard_path` links appear in growth/dashboard views before #456 exists; the plan linked to the post's edit page with a TODO.

**How to apply:** cite for #456 (dashboards), #461 (revenue) and any other analytics port. Related: [[cumulus-port-request-tracking-facts]], [[cumulus-port-admin-twin-facts]], [[cumulus-macro-and-bson-facts]].
