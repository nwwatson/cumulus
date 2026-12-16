# Issue #455: Port: traffic and growth dashboards — views by day, sources, referrers, UTM, subscriber growth by month

## Understanding

A port issue: the code lands in **prose-swift**, not in cumulus. Work in the
worktree `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-455` (branch
`issue-455-traffic-growth`, cut from prose-swift master `2d91dbf`, which has
#454's `PostView`). It consumes Cumulus through `path: "../cumulus"`, the
shared checkout `/Users/nwwatson/Projects/full-stack-vapor/cumulus`, which is
at `origin/master` `22c495e` and has ADR 0076's terminals
(`Sources/CumulusData/DateBucketCounts.swift`, `Query+Terminals.swift`). The
Rails source is `/Users/nwwatson/Projects/full-stack-vapor/prose-rails` at
`c176ff7` (read-only). cumulus itself gets one small PR that ticks the ledger.

What gets built: two admin pages, `GET /admin/traffic` and `GET /admin/growth`,
each with a `?range=` selector, stat cards, one SVG bar chart drawn by a
Stimulus controller, and tables; two sidebar links; and the reusable query
structs under a new `app/queries/` directory that #456 builds on.

**The issue's "Changes from the accepted M5 ADRs" section overrides its body.**
Concretely: days and months with no rows are filled with zero
(`DateBucketCounts.filled(from:through:)`), `byDay`/`byMonth` return
`DateBucketCounts`, unique viewers is `countDistinct(\.ipHash, on:)`, and there
is no `db.mongo` fallback and no `app/queries/DateBuckets.swift`.

### Rails behaviour, read from the files (not the issue summary)

- **Ranges** (`models/analytics_range.rb`): `parse(param, default:, allowed:)`
  is `allowed.include?(param) ? param : default`, so a missing, empty, unknown
  or other page's key (`?range=12mo` on traffic) gives the default. `since` is
  `7.days.ago`, `30.days.ago`, `90.days.ago`, `6.months.ago`, `12.months.ago`,
  `24.months.ago`, `Time.at(0)`. Prose's `Time.zone` is UTC
  (`config/application.rb:30` leaves it commented out). `label` is
  `key.upcase` (`7D`, `12MO`, `ALL`).
- **Traffic** (`traffic_controller.rb:7-25`): allowed `7d 30d 90d all`,
  default `30d`. All eight numbers use the same `since`:
  - total: `scope.since(since).count`; `since` is `created_at >= ?`
    (`post_view.rb:6`), inclusive.
  - unique viewers: `distinct.count(:ip_hash)`.
  - views by day: `DATE(created_at)` groups, ordered by key.
  - sources: `group(:source).order("count_all DESC").count`; the top source is
    the first key, or the string `direct` when there are none. Ties have no
    defined order in Rails.
  - top domains: `where.not(referrer_domain: nil)`, grouped, count descending,
    `limit(15)`.
  - UTM sources (`with_utm` = `where.not(utm_source: nil)`), mediums,
    campaigns: each excludes only its own nil, count descending, no limit.
- **Growth** (`growth_controller.rb:7-19`, `subscriber_growth_query.rb`):
  allowed `6mo 12mo 24mo all`, default `12mo`. The relation is
  `Subscriber.confirmed` (`confirmed_at` not nil and `unsubscribed_at` nil).
  - total: `relation.count` (not bounded by the range).
  - new: `confirmed_at >= since`.
  - by month: `strftime('%Y-%m', confirmed_at)` groups, ordered by key.
  - cumulative: a running total over those months starting from
    `relation.where("confirmed_at < ?", since).count`.
  - top posts (`:32-40`): `Post.published` joined to `attributed_subscribers`
    with `confirmed_at` not nil, count descending, `limit(10)`. Two things the
    issue does not say: (a) `Post.published` is the enum scope
    (`post.rb:12`), `status == published` only, with no `published_at <= now`
    clause, so it is **not** prose-swift's `Post.live` (which also takes due
    `scheduled` posts); (b) the join does **not** use the `confirmed` scope,
    so a subscriber who confirmed and later unsubscribed still counts here.
  - newest post (`:42-48`): `Post.published.order(published_at: :desc).first`,
    and `relation.where(source_post_id: post.id).count`, which **does** use the
    confirmed scope. `nil` when there is no published post; the card then shows
    an em dash.
  - Not bounded by the range: total, top posts, newest post.
- **Views.** `admin/traffic/show.html.erb` and `admin/growth/show.html.erb`
  are Tailwind utilities only. The stat card is `admin/shared/_stat_card`
  (label, value; `trend` and `note` are unused by these two pages). The range
  selector is `admin/shared/_range_selector` (first link `rounded-l-md`, last
  `-ml-px rounded-r-md`, others `-ml-px`; active `bg-blue-600 … text-white`;
  every link has `data-turbo-action="replace"`). Strings are in
  `config/locales/en.yml:846-882` (`admin.growth.show`, `admin.traffic.show`)
  and `:93-94` (`Growth`, `Traffic`). The traffic title is
  `Traffic Analytics — <site>`; the growth title is the literal
  `Growth — <site>` while its `h1` is `Subscriber Growth`. The growth card
  label is `New Subscribers (%{range})` with the **lowercase** key (`12mo`).
  The source name and the top source are printed as stored with a
  `capitalize` CSS class. The source bar width is
  `(count.to_f / max * 100).round(1)` percent. The growth table links each
  post to `admin_post_dashboard_path(post)`.
- **JavaScript.** `traffic_chart_controller.js` and
  `growth_chart_controller.js` call `renderBarChart` from `lib/svg_chart.js`
  with `Object.entries` of a JSON **object** read from a `data-*-value`
  attribute, so the JSON's key order is the bar order. They draw once, in
  `connect()`. There is no resize listener: the SVG has a `viewBox` and the
  class `w-full`, so it scales with its container.
- **Sidebar** (`layouts/_admin_sidebar_content.html.erb:44-45`): Growth
  (icon `trending-up`) then Traffic (icon `chart-bar`), the last two links of
  the Audience section, after Newsletters and "newsletter settings" (the
  latter is not ported).

### Interpretations this plan makes — flagged for the owner

1. **Empty-state text.** Rails shows "No view data for this period." when the
   by-day hash is empty. A filled series is never empty for a bounded range,
   so the port shows that text when the range's **total is zero**
   (traffic: total views `== 0`; growth: new subscribers `== 0`). The chart
   still receives the filled, all-zero series.
2. **`all`.** `since` is the epoch. The axis is filled from the first bucket,
   as ADR 0076 decision 3 says: `filled(from: counts.first?.start ?? now,
   through: now)`. With no rows that is one zero bucket for the current day
   or month.
3. **Top posts counts unsubscribed subscribers** (Rails behaviour (b) above),
   while the "latest post" card on the same page does not. The plan ports
   both as Rails has them and pins each with a test. If the owner calls the
   mismatch a Prose defect, the fix is one predicate
   (`\.unsubscribedAt == nil`) and one test line.
4. **"Published" is `status == .published`** for top posts and the newest
   post (Rails behaviour (a)), not `Post.live`.
5. **The growth table's post link.** `admin_post_dashboard_path` is #456's
   route. Until then the title links to the post's edit page
   (`Routes.adminPosts.editPath(post.slug)`, as the dashboard stub's rows do),
   with a `TODO(cumulus#456)` comment in the template. #456 repoints it.
6. **Tie order.** Rails leaves ties unordered. The port orders equal counts by
   key ascending (source raw value, domain, UTM value) and equal top posts by
   `id.hexString` ascending, so pages and tests are deterministic.
7. **"Resize" in the manual check** means the SVG scales with the window by
   its `viewBox`. No resize listener is added (the port is verbatim).

## Milestone

**M5** (docs/PRD.md §5), track C: "the dashboard shows real traffic and
growth". The Prose need: `Admin::TrafficController`, `Admin::GrowthController`,
`PostViewsQuery`, `ReferrerAnalyticsQuery`, `SubscriberGrowthQuery`,
`AnalyticsRange` and the two chart controllers. prose-swift has neither page.
Ledger: `docs/issues/m5/README.md` line 460 (draft 28). Both blockers are
merged (#454 as nwwatson/prose-swift#43, #480 as ADR 0076).

## ADR Coverage

**No new app-developer-facing framework API.** Everything the app calls is
covered by an accepted ADR:

| Call | ADR |
|---|---|
| `count(groupedBy:per:on:)` on `Date` and `Date?`, `DateBucketCounts`, `filled(from:through:)`, `countDistinct(_:on:)` | 0076 §1–6 |
| `count(groupedBy:on:)` (sources, domains, UTM, `sourcePostID`), `count(on:)`, `where`, `.in` | 0013 §9 and the query sections |
| `Resource("traffic", in: admin, show:)`, `Group(before:)`, `RoutePath.query(_:)` | 0010 |
| `pinAll` for the new controllers and `lib/svg_chart` | 0011 |

ADR 0076's own sample code is this issue's `PostViewsQuery` and
`SubscriberGrowthQuery`; the plan follows its signatures (`since:`, `now:`,
`on db:`), not the issue body's older sketch.

Not needed and not planned: a server-side "top N groups" terminal (the top 15
domains and top 10 posts are cut in Swift after one grouped count, see Risks),
a projection terminal, and `countDistinct(_:groupedBy:on:)` (that is #456's
`topEngaged`; cumulus #500, its nil-group-key doc gap, does not block this
issue). If the implementer finds that any step cannot be written with the
calls in the table, that is a framework gap: stop, file a cumulus issue, do
not reach for `db.mongo` or `import MongoKitten`.

## Files to Touch

All paths are in **prose-swift** (`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-455`)
unless marked cumulus.

New app files:

- `app/queries/AnalyticsRange.swift` — `enum AnalyticsRange: String, CaseIterable, Sendable`
  (`d7 = "7d"`, `d30 = "30d"`, `d90 = "90d"`, `m6 = "6mo"`, `m12 = "12mo"`,
  `m24 = "24mo"`, `all`); `static func parse(_ param: String?, default:, allowed:) -> AnalyticsRange`;
  `func since(from now: Date) -> Date` (days as `n * 86_400` seconds, months by
  a Gregorian UTC calendar `date(byAdding: .month, value: -n, to: now)`, `all`
  as `Date(timeIntervalSince1970: 0)`); `var label: String` (uppercased raw
  value); `static let traffic: [AnalyticsRange]` and `static let growth`.
  Rails: `models/analytics_range.rb` + `Admin::AnalyticsRangeable`.
- `app/queries/PostViewsQuery.swift` — `struct PostViewsQuery { var views: Query<PostView> = PostView.where() }`
  with `total(since:on:)`, `uniqueViewers(since:on:)`,
  `byDay(since:now:on:) -> DateBucketCounts`, `sources(since:on:) -> [(source: PostView.Source, count: Int)]`.
  Over any `Query<PostView>` so #456 can pass one post's views. `since` is
  `Date?` on `total` and `uniqueViewers` (Rails `since: nil`), `Date` on the
  rest. Rails: `queries/post_views_query.rb:8-24,35-39`.
- `app/queries/ReferrerAnalyticsQuery.swift` — same `views` property;
  `topDomains(limit:since:on:)`, `utmSources(since:on:)`, `utmMediums(since:on:)`,
  `utmCampaigns(since:on:)`, each `[(name: String, count: Int)]`, each one
  `count(groupedBy:)` after `where(\.createdAt >= since, \.<field> != nil)`.
  Rails: `queries/referrer_analytics_query.rb:6-41` (not `campaign_detail`).
- `app/queries/SubscriberGrowthQuery.swift` — `var subscribers: Query<Subscriber> = Subscriber.confirmed`;
  `total(on:)`, `newSubscribers(since:on:)`, `byMonth(since:now:on:) -> DateBucketCounts`,
  `baseline(before:on:)`, a pure `static func cumulative(_ monthly: DateBucketCounts, baseline: Int) -> [(month: String, total: Int)]`
  (so the page runs the monthly aggregation once, not twice as Rails does),
  `topPosts(limit:on:) -> [(post: Post, count: Int)]`,
  `latestPost(on:) -> (post: Post, count: Int)?`. Rails:
  `queries/subscriber_growth_query.rb:8-10,16-48`.
- `app/queries/TrafficReport.swift` — a `Sendable` value holding everything
  the traffic page prints (range, total, unique viewers, by-day counts,
  sources with their bar width strings, top source, domains, three UTM lists,
  `chartJSON`), with `static func load(range:now:on:)` that makes the eight
  calls. The template takes this one value; tests call `load` with a fixed
  `now`.
- `app/queries/GrowthReport.swift` — the same for growth (range, total, new,
  monthly, cumulative, top posts, latest post, `monthlyJSON`, `cumulativeJSON`),
  `static func load(range:now:on:)`.
- `app/helpers/ChartJSON.swift` — `static func object(_ pairs: [(key: String, value: Int)]) -> String`:
  a `[String: Int]` through `JSONEncoder` with `.sortedKeys` (ADR 0076: ISO
  keys sort chronologically). One place, used by both reports.
- `app/controllers/admin/TrafficController.swift` — `extension Admin { struct TrafficController: Controller }`,
  `show`: parse `req.query[String.self, at: "range"]`, `Date()` once,
  `TrafficReport.load`, render. Rails: `admin/traffic_controller.rb`.
- `app/controllers/admin/GrowthController.swift` — the same for growth.
- `app/config/admin_analytics_routes.swift` — `extension Routes` with
  `static let adminGrowth = Resource("growth", in: admin, show: Admin.GrowthController.show)`
  and `adminTraffic`. Rails: `routes.rb:127-128`.
- `app/views/admin/traffic/show.html` — port of `admin/traffic/show.html.erb`;
  `@template(report: TrafficReport)`, `@layout(Layouts.Admin(title: "Traffic Analytics — \(Current.site.value.name)"))`.
- `app/views/admin/growth/show.html` — port of `admin/growth/show.html.erb`;
  title `Growth — <site>`.
- `app/views/components/admin/stat_card.html` — `@template(label: String, value: String)`;
  port of `admin/shared/_stat_card` without `trend`/`note` (#456 adds them
  when it needs them).
- `app/views/components/admin/range_selector.html` — port of
  `admin/shared/_range_selector`. Props are app types and strings only (a
  `RoutePath` cannot be a component prop: pass hrefs as `String`). All class
  strings stay in the `.html` file (Tailwind's scan of `.swift` files is
  unproved), so position and active state are chosen with `@if`/`@switch` in
  the template.
- `app/javascript/lib/svg_chart.js` — verbatim copy of Prose's file,
  `renderSparkline` included (unused until #456; it is one file in Prose).
- `app/javascript/controllers/traffic_chart_controller.js`,
  `app/javascript/controllers/growth_chart_controller.js` — verbatim copies.
  `pinAll` in `app/config/importmap.swift` already covers both directories,
  so `importmap.swift` does not change.

Edited app files:

- `app/config/routes.swift` — list `adminGrowth` and `adminTraffic` in the
  `RequireAuthentication(), LoadAdminLayout()` group, after
  `adminNewsletterPreview`.
- `app/helpers/AdminIcon.swift` — cases `trendingUp` and `chartBar` with the
  paths from `AdminHelper::ICONS` (`admin_helper.rb:10-11`). Add them
  mid-enum (after `envelope`), not at the end: sibling M5 branches append.
- `app/views/components/admin_sidebar.html` — `Growth` then `Traffic` links
  after Newsletters in the Audience section.
- `app/models/Subscriber.swift` — the `sourcePostID` doc comment says its
  analytics are out of scope; point it at `SubscriberGrowthQuery`.
- `README.md` — line ~99 says "Prose's analytics come later"; describe the
  two pages and say the dashboard's own cards are #456.

New and edited test files:

- `Tests/AppTests/Support/AdminAnalyticsTestDatabase.swift` — modelled on
  `AdminAudienceTestDatabase`: `withApp(database:)` and `withSignedIn(database:)`,
  dropping `User`, `App.Session`, `Identity`, `SiteSetting`, `Subscriber`,
  `Post`, `PostView`; runs `db prepare`; plus fixtures `view(of:at:ipHash:source:domain:utm…)`
  and `subscriber(confirmedAt:unsubscribedAt:sourcePostID:)`.
- `Tests/AppTests/AnalyticsRangeTests.swift` — pure.
- `Tests/AppTests/PostViewsQueryTests.swift` — Mongo; also covers
  `ReferrerAnalyticsQuery` and `TrafficReport.load`.
- `Tests/AppTests/SubscriberGrowthQueryTests.swift` — Mongo; also covers
  `GrowthReport.load`.
- `Tests/AppTests/AdminTrafficTests.swift`, `Tests/AppTests/AdminGrowthTests.swift`
  — Mongo, through the routes with `AdminBrowser`.
- `Tests/AppTests/AdminLayoutTests.swift` — the whole-document sidebar pin
  and `sidebarLinksOnlyWhatIsPorted` (hrefs gain `/admin/growth`,
  `/admin/traffic` after `/admin/newsletters`; update its doc comment).
- `Tests/AppTests/AdminPostsViewTests.swift` — its three whole-document
  sidebar pins (near lines 149, 437, 714).
- `Tests/AppTests/AppTests.swift` — the import-map key set (near line 116)
  gains `controllers/traffic_chart_controller`,
  `controllers/growth_chart_controller`, `lib/svg_chart`.

cumulus (separate small PR, after the prose-swift PR merges):

- `docs/issues/m5/README.md` — line 460 becomes
  `- [x] #455 (28-port-traffic-and-growth-dashboards) — nwwatson/prose-swift#<n>`.
- `docs/plans/issue-455.md` — this file.

## Order of Operations

0. In the prose-swift worktree confirm the branch is `issue-455-traffic-growth`
   and that `../cumulus` has `Sources/CumulusData/DateBucketCounts.swift`
   (`git -C ../cumulus log --oneline -1` should be `22c495e` or later). Do
   not change the shared checkout. Confirm the private Mongo answers on port
   27028.
1. `AnalyticsRange` and `AnalyticsRangeTests`. Verifiable alone (no Mongo).
2. `AdminAnalyticsTestDatabase` and its fixtures.
3. `PostViewsQuery`, `ReferrerAnalyticsQuery` and `PostViewsQueryTests`.
   Query shapes:
   - total: `scope.count(on:)`, `scope` being `views.where(\.createdAt >= since)`.
   - unique: `scope.countDistinct(\.ipHash, on:)`.
   - by day: `scope.count(groupedBy: \.createdAt, per: .day, on:)`, then
     `filled(from:through: now)` with `from` = `since`, or the first bucket's
     `start` (else `now`) when the caller says the range is unbounded. Give
     `byDay` a way to say so that #456 can also use (for example
     `since: Date?`, `nil` meaning all time), and have `AnalyticsRange.all`
     map to it in the report; do not fill from 1970.
   - sources: `scope.count(groupedBy: \.source, on:)`, sorted count
     descending then raw value ascending.
   - domains/UTM: `views.where(\.createdAt >= since, \.referrerDomain != nil).count(groupedBy: \.referrerDomain, on:)`
     (key type `String?`; drop a nil key defensively), sorted count descending
     then name ascending, `prefix(limit)` for domains.
   **Named check:** that `count(groupedBy: \.source, on:)` decodes the
   `String`-raw-value enum `PostView.Source` as the group key. If it does not
   compile or does not decode, stop and file a cumulus gap; do not group on a
   string by hand.
4. `SubscriberGrowthQuery` and `SubscriberGrowthQueryTests`. Shapes:
   - by month: `subscribers.where(\.confirmedAt >= since).count(groupedBy: \.confirmedAt, per: .month, on:)`
     then `filled`, same unbounded rule as step 3.
   - baseline: `subscribers.where(\.confirmedAt < since).count(on:)` (0 for
     `all`: nothing is before the epoch).
   - top posts: one
     `Subscriber.where(\.confirmedAt != nil, \.sourcePostID != nil).count(groupedBy: \.sourcePostID, on:)`
     (note: **not** `subscribers`; interpretation 3), then one
     `Post.where(\.status == .published, .in(\.id, ids)).all(on:)`, joined,
     sorted count descending then `id.hexString` ascending, `prefix(limit)`.
     When there are no ids, skip the second query.
   - latest post: `Post.where(\.status == .published).sort(\.publishedAt, .descending).first(on:)`,
     then `subscribers.where(\.sourcePostID == post.id).count(on:)`.
5. `ChartJSON`, `TrafficReport`, `GrowthReport` with their `load` functions;
   extend the two query suites with `load` tests at a fixed `now`.
6. `AdminIcon` cases, the routes file, the two controllers, the two
   components, the two page templates, `routes.swift`. Build. Add
   `AdminTrafficTests` and `AdminGrowthTests`.
7. The three JavaScript files; update the import-map pin in `AppTests.swift`.
8. Sidebar links; regenerate the four whole-document sidebar pins **from the
   rendered output** (component calls add blank lines) and the href list.
9. README and the `Subscriber.swift` comment.
10. Run the gate (Test Strategy). Do the manual chart check and write down
    what was seen. Open the prose-swift PR with: the gate result, the
    bounded-queries table (Test Strategy), the manual check, and the seven
    interpretations above. Rebase late: `routes.swift`, `admin_sidebar.html`,
    `AdminIcon.swift` and the sidebar pins are where parallel M5 sessions
    conflict; keep both sides' lines and regenerate the pins.
11. After that PR merges: the cumulus PR that ticks line 460 and adds this
    plan; `bin/check` in cumulus, result in the PR body.

## Test Strategy

Swift Testing in prose-swift `AppTests`, against a real MongoDB, never a
mocked driver. Mongo suites carry
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }`
and use one database name per suite. Run everything through the gate script
against the private container `mongo-455` on port 27028:

```
/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh issue-455 \
  env CUMULUS_TEST_MONGO_URL=mongodb://localhost:27028/prose_swift_test bin/check
```

(`bin/check` is format lint, `swift build --build-tests`, `swift test`. The
script allows two heavy runs at once across all worktrees and waits for a
slot. Use the same wrapper for a filtered `swift test --filter <Suite>`.)

Numbers are tested on the query structs and `load` functions with **fixed
instants** (`now` is a parameter); page tests seed relative to the real clock
and assert only what cannot move at midnight.

- **`AnalyticsRangeTests`** (pure): every key parses; `nil`, `""`, `"bogus"`,
  `"12mo"` on the traffic list and `"7d"` on the growth list give the
  default; `since` for each case from a fixed `now` (days exact to the
  second; `6mo` from 2026-08-31T12:00Z is 2026-02-28T12:00Z; `all` is the
  epoch); labels are uppercased.
- **`PostViewsQueryTests`** (Mongo):
  - total and unique: two views with one hash count as 2 views, 1 viewer.
  - by day: views at 2026-11-30T23:59Z and 2026-12-01T00:01Z are two
    buckets `2026-11-30` and `2026-12-01`; a day between two viewed days is
    **present with 0** (the flipped criterion); the first key is `since`'s
    day and the last is `now`'s day; with no views every bucket is 0.
  - unbounded: fills from the first view's day, not 1970; with no views,
    one zero bucket for `now`'s day.
  - sources: sorted by count, ties by raw value; the report's top source;
    `direct` when there are no views.
  - domains: 16 distinct domains give 15; a nil domain is never a row.
  - UTM lists: each drops only its own nil (a view with a medium and no
    source is in mediums and not in sources).
  - each range bounds them: a view one second before `since` is in none of
    the eight numbers, one exactly at `since` is in all (inclusive `>=`);
    run through `TrafficReport.load` for `d7`, `d30`, `d90`, `all`.
  - a `PostViewsQuery` over `PostView.where(\.postID == id)` counts only
    that post (the reuse #456 depends on).
- **`SubscriberGrowthQueryTests`** (Mongo): total excludes an unconfirmed
  and an unsubscribed subscriber; new since the range; months keyed in UTC
  (2026-10-31T23:59Z and 2026-11-01T00:01Z are `2026-10` and `2026-11`), a
  month with none present as 0; cumulative starts from the pre-range
  baseline and never decreases; `all` includes the first month and its
  baseline is 0; top posts: 11 published posts with attributions give 10 in
  count order, a draft post with attributions is absent, an unconfirmed
  subscriber does not count, a confirmed-then-unsubscribed one **does**
  (interpretation 3, named in the test), a subscriber with no source post is
  no row; latest post: newest `publishedAt` among `status == .published`,
  its count excludes the unsubscribed subscriber, `nil` with no published
  post; `GrowthReport.load` for `m6`, `m12`, `m24`, `all`.
- **`AdminTrafficTests`, `AdminGrowthTests`** (Mongo, `AdminBrowser`):
  - 200 with the title, the `h1`, the stat-card labels, and the four range
    links with their hrefs (`/admin/traffic?range=7d` …); the default range's
    link has the active classes; `?range=bogus` renders the default as
    active; `?range=7d` renders `7D` active and excludes a view seeded 10
    days ago from the total while the default includes it.
  - the growth card reads `New Subscribers (12mo)` (lowercase key).
  - empty states: with no views and no subscribers both pages answer 200
    and show each "No … data" string, `direct` as the top source, and the em
    dash in the latest-post card.
  - chart attribute: with `?range=all` and one view at a fixed past instant
    the body contains the attribute beginning with the escaped JSON
    (`data-traffic-chart-data-value="{&quot;2026-01-15&quot;:1,&quot;2026-01-16&quot;:0,`
    — write the exact bytes from the rendered output); the growth page
    carries `data-growth-chart-monthly-value` and
    `data-growth-chart-cumulative-value` likewise. No raw `"` appears inside
    the attribute value.
  - escaping: a view whose `referrerDomain`, `utmSource`, `utmMedium` and
    `utmCampaign` are `"><script>alert(1)</script>` renders
    `&quot;&gt;&lt;script&gt;` in each table and the body has no
    `<script>alert(1)`; a post titled the same way in the growth table
    likewise. (The chart JSON itself holds only framework-made date keys and
    integers; the attribute interpolation escapes it.)
  - signed out: `GET /admin/traffic` and `/admin/growth` answer 303 to
    `/admin/session/new` (the shape `AuthTests` pins near line 224).
  - sidebar: both links are present and the current page's link has the
    active classes, also with `?range=` in the URL.
- **Bounded queries: by code review, recorded in the PR.** Neither
  prose-swift's tests nor CumulusTesting can count Mongo commands (no
  command monitor or counter exists in either repo; building one would be a
  framework feature with no ADR). The PR body carries a table of every
  database call per page: traffic is 8 (one count, one `countDistinct`, one
  date-bucket count, five grouped counts), growth is at most 8 (total, new,
  monthly, baseline, grouped `sourcePostID` count, posts by id, newest post,
  its count), plus the filters' session, user, identity and site reads that
  every admin page makes. The structure that makes it reviewable: every
  call is in `TrafficReport.load` or `GrowthReport.load`, and neither has a
  database call inside a loop.
- **Existing tests that change, and why that is not a regression:** the
  four whole-document sidebar pins and the href list (two new links, by
  design), and the import-map key set (three new modules). Nothing else
  should move; `onlyThePostsRoutesWrite` lists non-GET routes only and both
  new routes are GET. `SeedsTests` and the seeded-line pins do not move (no
  model and no seed is added).
- **Manual check, recorded in the PR:** `bin/setup` (or the existing dev
  flow) with the #454 seeds, sign in, open `/admin/traffic` and
  `/admin/growth`; both charts draw bars with axis labels; switching ranges
  redraws; Monthly/Cumulative toggles; narrowing the window scales the SVG.
  The dev seeds have one confirmed subscriber, so the growth chart shows one
  bar among zeros; say so rather than adding seeds.
- No JavaScript unit tests: prose-swift has no JS test runner, and the files
  are verbatim copies.

## Non-Goals

- **No cumulus source change** and no new terminal, protocol or helper in
  any framework target. No `db.mongo`, no `import MongoKitten` in the new
  files, no `app/queries/DateBuckets.swift`.
- The admin dashboard's stat cards, sparklines and top posts, the per-post
  dashboard and its route, `topEngaged`, `top_posts`, `trend_comparison`,
  `growth_by_day`, `acquisition_channels`, `campaign_detail` — #456, or
  unused. Do not add them "while here". `DashboardController` is untouched.
- No `trend`/`note` props on the stat card, no generic chart component.
- No time zone other than UTC, no week/hour buckets, no roll-up collection,
  no cache.
- No new indexes. `PostView`'s `createdAt` index serves every traffic
  `$match`; subscribers are scanned, as in Prose. Do not add `source`,
  `referrerDomain`, `utm*`, `confirmedAt` or `sourcePostID` indexes.
- No change to seeds, `DevData`, `SeedsTests`, `bin/demo-m1` or the
  `seeded:` line.
- No resize listener, no edits to the three JavaScript files beyond what a
  verbatim copy needs (none expected).
- No "newsletter settings" sidebar link, no mobile slide-over sidebar.
- No command-counting test harness.
- Do not edit ADR 0076 or any accepted ADR; do not fix cumulus #500 here.
- Do not "fix" interpretation 3 or 4 without the owner's word.

## Risks

- **`PostView.Source` as a group key** (step 3's named check) is the one
  framework behaviour this plan has not seen compiled. Also: a stored source
  outside the enum would make the grouped decode throw; #454 only ever
  writes enum values and the importer does not import views, so no guard is
  planned.
- **App-side limits.** `count(groupedBy:)` has no server-side sort or
  limit, so the top-15 domains and top-10 posts are cut in Swift after one
  aggregation that returns one row per distinct domain, or per attributed
  post. The posts read then loads whole `Post` documents (bodies included)
  for every published post that ever brought a subscriber, since there is no
  projection terminal. Fine at Prose's size; if it shows up in the manual
  check, file a cumulus issue (a real second caller is #456's top posts)
  rather than working around it.
- **Clock in page tests.** Controllers call `Date()`. Page tests must not
  assert a bucket key derived from "today" (a run across UTC midnight would
  flake); the fixed-instant `load` tests carry the numbers.
- **Unset `RequestLocal` ends the test process.** The new templates read
  `Current.site`; test them through the routes (filters set the values), not
  by rendering the template struct directly.
- **Template limits.** A `RoutePath` cannot be a component prop; a
  `@template` signature should take app types (`TrafficReport`), not
  CumulusData or Foundation ones. Interpolation inside `style="width: …%"`
  is an ordinary attribute; the percent string is made in Swift
  (one decimal, as Ruby's `round(1)` prints).
- **JSON key order is the bar order.** `Object.entries` keeps insertion
  order for these keys, so `.sortedKeys` is load-bearing; the chart test
  pins the first two keys in order.
- **Shared lines.** `routes.swift`, `admin_sidebar.html`, `AdminIcon.swift`,
  the sidebar pins and the import-map pin are edited by other M5 sessions.
- **Tailwind.** The pages use utilities Prose's stylesheet already
  generates from its own templates, but the port's stylesheet is built from
  the port's files (`min-h-[200px]`, `capitalize`, `ring-inset`, `bg-blue-600`
  may be new here). There is no runnable Tailwind v4 locally; the manual
  check in a built dev app is the only proof the classes exist.
- **Shared `../cumulus` checkout.** It is at `22c495e` now; if another
  session moves it, the build may change under this branch. Re-check in
  step 0 and before the gate.

## Complexity Assessment

**medium** — agreed with the label. No framework work and no new model: four
small query structs over terminals that already exist, two read-only pages,
three verbatim JavaScript files. What keeps it from low is the number of
distinct numbers with exact Rails semantics to pin (sixteen across two pages,
two of them subtly different from the issue's summary), the fill and `all`
rules, and four whole-document sidebar pins plus shared files that parallel
sessions also edit.
