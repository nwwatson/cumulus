---
title: "Port: traffic and growth dashboards — views by day, sources, referrers, UTM, subscriber growth by month"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [27-port-page-view-tracking, 54-odm-date-bucketed-and-distinct-counts]
---
## Milestone & why now
M5, track C: "the dashboard shows real traffic and growth". prose-swift has
neither page. Draft 27 records the views these pages count.

Prose's behaviour:
- **Routes:** `resource :growth` and `resource :traffic`, show only
  (`routes.rb:127-128`); sidebar under Audience
  (`_admin_sidebar_content.html.erb:44-45`). Any signed-in user.
- **Ranges** (`models/analytics_range.rb`, `concerns/admin/analytics_rangeable.rb`):
  `?range=` from an allowed list, else the default; `since` is relative to
  now (`7.days.ago`, `6.months.ago`, `Time.at(0)` for `all`). Traffic
  allows `7d 30d 90d all`, default `30d` (`traffic_controller.rb:5,8`);
  growth allows `6mo 12mo 24mo all`, default `12mo` (`growth_controller.rb:5,9`).
  `admin/shared/_range_selector.html.erb` renders the links.
- **Traffic** (`traffic_controller.rb:12-24`, `queries/post_views_query.rb`,
  `queries/referrer_analytics_query.rb`), all since `since`: total views;
  unique viewers (`COUNT(DISTINCT ip_hash)`); views by day (SQLite
  `DATE(created_at)`, UTC, days with no views absent,
  `concerns/time_bucketing.rb:2-5`); sources by count descending and the
  top one (or `direct`); top 15 referrer domains (non-null); UTM sources,
  mediums and campaigns by count. Chart: `traffic_chart_controller.js` over
  `lib/svg_chart.js` (a hand-rolled SVG bar chart).
- **Growth** (`growth_controller.rb:8-18`, `queries/subscriber_growth_query.rb`),
  over `Subscriber.confirmed` (confirmed and not unsubscribed,
  `subscriber.rb:17`): total; new since `since` (by `confirmed_at`); new per
  month (`strftime('%Y-%m', confirmed_at)`, `time_bucketing.rb:7-14`);
  cumulative per month starting from the count before `since` (`:24-30`);
  top 10 published posts by confirmed subscribers they brought
  (`source_post_id`, `:32-40`); the newest published post and its count
  (`:42-48`). Chart: `growth_chart_controller.js`, monthly and cumulative.
- Computed live on every request; no cache, no roll-up table.

## App-developer API
App code (prose-swift), in `app/queries/`:
```swift
struct PostViewsQuery {
    var views: Query<PostView>                       // PostView.where() or one post's
    func total(since: Date) async throws -> Int                       // count
    func uniqueViewers(since: Date) async throws -> Int               // count(groupedBy: \.ipHash).count
    func byDay(since: Date) async throws -> [(day: String, count: Int)]   // FRAMEWORK GAP, below
    func sources(since: Date) async throws -> [(PostView.Source, Int)]    // count(groupedBy: \.source)
}
struct SubscriberGrowthQuery { func byMonth(since: Date) async throws -> [(month: String, count: Int)] }

enum AnalyticsRange: String { case d7 = "7d", d30 = "30d", d90 = "90d", m6 = "6mo", m12 = "12mo", m24 = "24mo", all }
```

**Framework gap — this draft is blocked on it.** Grouped counts by field
exist (`Query.count(groupedBy:)`, ADR 0013 §9, `Query+Terminals.swift:69`),
and cover sources, domains, UTM, unique viewers (the key count of a group
by `ipHash`) and posts by `sourcePostID`. Counting per UTC day or month of a
date field does not: ADR 0013 §9 kept one pipeline shape and said the
builder "returns when a second pipeline shape is pulled". These pages (and
29) pull it. Recommended: a small CumulusData terminal, an `extends 0013`
record:
```swift
try await PostView.where(\.createdAt >= since).count(groupedBy: \.createdAt, per: .day, on: db)
// [$match, {$group: {_id: {$dateToString: {format: "%Y-%m-%d", date: "$createdAt", timezone: "UTC"}}, count: {$sum: 1}}}, {$sort: {_id: 1}}]
```
with `.day` and `.month`, keys as Prose's strings. It is not in the ledger;
the report asks for a framework draft. Fallback if the owner rejects it:
`db.mongo` (ADR 0013 §12's escape hatch) confined to one file,
`app/queries/DateBuckets.swift`.

**Indexes.** Every traffic query starts with `createdAt >= since`, served
by draft 27's `Index(\.createdAt)`; the groups run on the matched views.
Subscribers need none: the confirmed set is small and is scanned, as
Prose's SQLite does without a `confirmed_at` index.

## Rails analogue / deliberate divergence
SQLite date functions become Mongo `$dateToString` buckets in UTC, the same
keys and the same gaps. `COUNT(DISTINCT)` is the number of groups. The SVG
chart controllers and `svg_chart.js` port verbatim.

## Acceptance Criteria
- [ ] `/admin/traffic` and `/admin/growth` render with the sidebar links
      and the range selector; an unknown `?range=` uses the default. Tests.
- [ ] Traffic numbers on seeded views with known answers: total, unique
      viewers (two views from one hash count once), views by day (a view at
      23:59 UTC and one at 00:01 UTC fall on two days; a day with no views is
      absent), sources sorted by count with the top source, `direct` when
      there are no views, top 15 domains without nulls, UTM lists without
      nulls. Each range bounds them. Tests.
- [ ] Growth numbers: total confirmed (an unsubscribed or unconfirmed
      subscriber is excluded), new since the range, per month (UTC month
      keys), cumulative starting from the pre-range baseline, top 10
      published posts by attributed confirmed subscribers, and the newest
      published post's count. `all` includes the first month. Tests.
- [ ] Each page issues a bounded number of queries, independent of the
      number of views or days (no query per day or per post). Test by
      counting commands, or by code review recorded in the PR.
- [ ] Empty states render with no views and no subscribers. Test.
- [ ] Chart data is JSON in a `data-*-value` attribute, escaped (a referrer
      domain or UTM value with `"><script>` renders as text). Test.
- [ ] Signed out redirects to sign-in. Test.
- [ ] Manual check, recorded in the PR: both charts draw and resize.

## Tests
prose-swift `AppTests` against a real Mongo with seeded views and
subscribers at fixed instants; the framework terminal gets its own Mongo
integration tests in Cumulus.

## Out of scope
- The admin dashboard and per-post dashboard (29).
- `campaign_detail` and `acquisition_channels` outside the dashboard: the
  first is unused (owner decision 3), the second is 29's.
- Timezones other than UTC: Prose buckets in UTC.
- Pre-aggregated roll-ups.
