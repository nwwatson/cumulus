# Issue #456: Port: admin dashboard (stat cards, sparklines, top posts) and the per-post dashboard

## Understanding

A port issue: the app code lands in **prose-swift**, not in cumulus. Work in
the worktree `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-456`
(branch `issue-456-admin-dashboard`, cut from prose-swift master `1e10eac`,
which has #451's admin layout and #453's `visibility`). It consumes Cumulus
through `path: "../cumulus"`, the shared checkout
`/Users/nwwatson/Projects/full-stack-vapor/cumulus` (read-only for this
work; it was at `b739534` when this plan was written, the coordinator moves
it). The Rails source is `/Users/nwwatson/Projects/full-stack-vapor/prose-rails`
at `c176ff7` (read-only). cumulus gets one small PR from the worktree
`/Users/nwwatson/Projects/full-stack-vapor/cumulus-456` (branch
`issue-456-ledger`) that ticks the ledger and adds this plan.

What gets built: the real `GET /admin` dashboard in place of today's stub,
a new `GET /admin/posts/:slug/dashboard`, the query methods both need on top
of #455's `app/queries/`, one verbatim Stimulus controller, and the growth
page's post links repointed at the post dashboard.

**The issue's last section ("Changes from the accepted M5 ADRs") overrides
its body**: top engaged is one `countDistinct(\.ipHash, groupedBy: \.postID)`
and one posts read, there is no per-post fallback, and the sparkline series
are zero-filled (`DateBucketCounts.filled`, cumulus ADR 0076).

### Two framework gaps found (file both; neither is worked around)

**Gap A, blocks one step: `NestedResource` has no `show`.** The issue's API
is `NestedResource("dashboard", under: adminPosts, show: …)`. cumulus
`Sources/CumulusCore/Routing/NestedResource.swift` serves only `create` and
`destroy`; its doc comment and ADR 0064 decision 2 both say "`show`,
`update` and the rest are added, as labelled optional arguments, when a port
pulls them". This port pulls `show`. The design is already accepted (ADR
0064), so no `/design-api` run is needed, but the framework change is its
own cumulus issue and PR (see ADR Coverage for the issue text). prose-swift
already has a route of this shape written another way,
`Get("admin/posts/:slug/preview", …)` in `app/config/admin_posts_routes.swift`;
using `Get` here too would work and would be a workaround. **The plan does
not use it.** Steps 1 to 7 below do not need the route; step 8 does and
waits for the gap fix. If the owner would rather not wait, the `Get`
spelling is their call to make, not the implementer's (Open questions).

**Gap B, does not block: grouped counts have no server-side order or limit,
and there is no projection.** "Top 5 by views" is one `count(groupedBy:
\.postID)` that returns a row for every post viewed in 30 days, then a posts
read that loads the **whole document** (body HTML included) of each of them,
to keep five. The same holds for top engaged and for #455's growth table.
The number of queries is bounded; the bytes are not. #455's plan named a
second caller as the point to file this. File it as a cumulus issue ("ODM: a
top-N form of `count(groupedBy:)` and/or a field projection for reads";
callers: #455 growth top posts, #456 top posts and top engaged). Do not
reach for `db.mongo` in the app.

### Rails behaviour, read from the files (not the issue summary)

**Dashboard** (`admin/dashboard_controller.rb`, `admin/dashboard/show.html.erb`,
strings in `config/locales/en.yml:264-295`). `since` is `30.days.ago`.

- Cards, in order: "Total Subscribers" = `Subscriber.confirmed.count`, with
  the subscriber trend; "New Subscribers (30d)" = confirmed at or after
  `since`; "Total Views (30d)" with the views trend; "Published Posts" =
  `Post.published.count`; "Newsletters Sent (30d)" =
  `Newsletter.sent.where("sent_at >= ?", since).count` (this fifth card is
  written inline, with `col-span-2 … sm:col-span-1`). The grid is
  `grid-cols-2 gap-3 sm:gap-5 lg:grid-cols-5`.
- Trend (`queries/concerns/time_bucketing.rb:16-23,33-48`): current =
  rows with `column >= 30.days.ago`; previous = rows with `column` in
  `60.days.ago..30.days.ago`, **both ends inclusive**, so a row exactly 30
  days old is in both. Change is
  `((current - previous).to_f / previous * 100).round(1)`; with previous 0
  it is `0.0` when current is 0, else `100.0`. Views use `created_at`;
  subscribers use `confirmed_at` on `Subscriber.confirmed`.
- Trend line (`helpers/admin_helper.rb:26-46`): nothing when the change is 0
  **and** previous is 0. Otherwise
  `<p class="mt-1 text-xs COLOR">ARROW SIGNchange% vs last month</p>`:
  change > 0 is `text-green-600`, `▲` (`&#x25B2;`), sign `+`; change < 0 is
  `text-red-600`, `▼` (`&#x25BC;`), no sign (the number carries `-`);
  change 0 with previous > 0 is `text-gray-500`, `▬` (`&#x25AC;`). The number
  prints as a Ruby Float: `12.5`, `100.0`, `-33.3`, `0.0`.
- Sparklines: two `<div class="mt-4 w-full" data-controller="chart"
  data-chart-target="canvas" data-chart-data-value="…" style="height: 200px;">`
  (the controller element is its own target), "Views (Last 30 Days)" from
  `views_by_day(since:)` and "Subscriber Growth (Last 30 Days)" from
  `growth_by_day(since:)` (`subscriber_growth_query.rb:12-14`: confirmed
  subscribers by `DATE(confirmed_at)`). `chart_controller.js` draws
  `Object.values(data)` with `renderSparkline` from `lib/svg_chart.js`, once,
  in `connect()`. Below each, "No view data yet." / "No subscriber data yet."
  when the hash is empty.
- Traffic sources: `traffic_sources(since:)`, the **first five**, each bar
  `(count / max * 100).round(1)` percent of the largest source (the max is
  over all sources, not the five), `capitalize` class, a "View details"
  link to `/admin/traffic`; "No traffic data yet." when empty.
- Top posts (`post_views_query.rb:26-33`): `Post.joins(:post_views)` with
  views since `since`, grouped, most views first, limit 5. **Any status**: no
  `published` filter. Title links to the post dashboard (`:118`).
- Top engaged (`:45-58`): `Post.published` **inner-joined** to views since
  `since`; score = `loves_count / COUNT(DISTINCT ip_hash)`, highest first,
  limit 5. The table prints the title (link to the post dashboard, `:87`),
  the views in the window and `loves_count`, never the score. Because the
  join is inner, a post with no view in the window is **absent**; the
  `NULLS LAST` can never apply. ADR 0076 says the same.
- Recent posts: `Post.published.by_publication_date.limit(5)` with authors;
  each row is the title linking to the **edit page** (not the dashboard),
  `<short date of published_at> · <author display name>`, and
  `<loves_count> loves` on the right. "No published posts yet."
- Subscriber acquisition (`subscriber_growth_query.rb:54-61`):
  `Subscriber.confirmed` grouped into `post` (`source_post_id` not null,
  whether or not that post still exists) and `direct`; only groups that have
  rows print, labelled "From posts" and "Direct signup". "No subscriber data
  yet." when there are none. SQLite returns the groups in key order,
  `direct` first.
- Recent newsletters: `Newsletter.sent.order(sent_at: :desc).limit(5)`:
  title linking to the newsletter's admin page, `recipients_count`, short
  date of `sent_at`. "No newsletters sent yet."
- `Post.published` and `Newsletter.sent` are enum scopes (`status ==`), with
  no date clause.

**Post dashboard** (`admin/post_dashboard_controller.rb`,
`queries/post_engagement_query.rb`, `admin/post_dashboard/show.html.erb`,
strings `en.yml:883-898`, route `routes.rb:97`).

- `Admin::PostScoped` is `Post.find_by!(slug:)`, **not scoped by user**: in
  Prose any signed-in writer can open any post's dashboard. The issue's
  first criterion closes that in the port (see below).
- Title `<post title> Analytics — <site>`; `h1` the post title; under it
  `Published <short date>` when `status == published`, else the status
  capitalised (`Draft`, `Scheduled`), then ` · <author display name>`.
  Buttons "Edit Post" (edit page) and "View Live" (`/posts/<slug>`,
  `target="_blank"`), shown whatever the status.
- Cards (`grid-cols-2 gap-3 sm:gap-5 lg:grid-cols-4`): "Total Views" and
  "Unique Viewers", both **all time** (`since: nil`); "Loves" =
  `loves_count`; "Engagement Rate" =
  `((loves_count + approved comments) / all-time views * 100).round(1)`,
  `0.0` with no views, printed with `%`. The fediverse card is out (#47's
  draft).
- "Views (Last 30 Days)": the same `chart` sparkline over this post's views;
  "No view data yet." when empty.
- "Traffic Sources" (30 days): each source, `<count> views`, and a bar
  `(count / all-time views * 100).round` percent: an **integer**, and of the
  all-time total, not of the largest source. "No traffic data yet."
- "Comments (N)": N is the **approved** count (replies and soft-deleted
  comments included; a soft delete keeps `approved`). The list is the 10
  newest comments of any kind, newest first: author as
  `identity.handle || identity.name`, short date, a "Pending" badge
  (`bg-yellow-100 text-yellow-800`) when not approved, and the body as plain
  escaped text (not Markdown). "No comments yet."

### Interpretations this plan makes — flagged for the owner

1. **Who sees which post links (the authorization criterion).** Every list
   whose rows link to a post's edit page or dashboard reads its posts
   through `Post.editable(by: Current.user.value)`: top posts, top engaged,
   recent posts, and the growth page's top posts. An admin sees what Prose
   shows. A writer sees those four lists restricted to their own posts. The
   numbers that link nowhere (the five cards, both sparklines, sources,
   acquisition, newsletters, the growth page's cards and chart) stay
   site-wide. The alternative the issue allows, "or link elsewhere" (keep
   site-wide lists and print another writer's title without a link), needs a
   second statement of the ownership rule as a predicate; the plan prefers
   one rule in one place.
2. **The growth page is scoped too.** The criterion names the admin
   dashboard, but this issue is what turns the growth table's titles into
   post-dashboard links, and an unscoped table would hand a writer links
   that answer 404. `GrowthReport.load` gains a posts scope.
3. **"A post with loves but no viewers in the window sorts last" is not
   what Rails does**: the inner join drops it (above), and ADR 0076 says no
   `NULLS LAST` case exists. The plan tests that such a post is **absent**
   from top engaged, and says so in the PR against that criterion.
4. **Top engaged uses `Post.live`**, as the issue's override section and
   ADR 0076's sample say, although Rails uses the `published` enum scope
   and #455 ported the growth table's `Post.published` as
   `status == .published`. The two differ only for a scheduled post that is
   due and not yet flipped (live, not published) and a published post dated
   in the future (published, not live). Drafts are excluded either way.
   Recent posts and the "Published Posts" card use `status == .published`
   (Rails' scope; the override does not mention them).
5. **Empty-state texts with filled series.** A zero-filled series is never
   empty, so "No view data yet." / "No subscriber data yet." show when the
   series **sums to zero**. The chart still gets the all-zero series and
   draws a flat line (Rails draws nothing). Same rule on the post dashboard.
6. **Recent posts link to the edit page**, as Prose's do. The criterion
   "titles on the dashboard … link to the post dashboard" cites lines 87 and
   118, which are the two top-posts tables.
7. **Tie order.** Rails leaves ties unordered. Equal view counts and equal
   engagement scores order by `id.hexString` ascending, as #455 did.
8. **Negative zero.** Ruby prints a change of `-0.04` as `-0.0%` with the
   grey marker. The port prints `0.0%` with the grey marker.
9. **The clock.** Controllers call `Date()` once; `now` is a parameter of
   the two `load` functions, as in #455. Numbers are tested there.

### Open questions for the owner

1. Gap A: wait for `NestedResource(show:)` (the plan's default), or allow
   the `Get` spelling now and repoint later?
2. Interpretation 1: scope the four post lists for writers (planned), or
   keep them site-wide and print unlinked titles?
3. Interpretation 3: agree that a post with no viewers in the window is
   absent from top engaged, against the criterion's "sorts last"?
4. Interpretation 4: `Post.live` for top engaged (planned, per the override
   section), or `status == .published` as Rails and #455 have it?
5. Interpretation 5: is a flat zero sparkline plus the "No … data yet." text
   wanted, or should the chart be left out when the series sums to zero?

## Milestone

**M5** (docs/PRD.md §5), track C, the track's closing demo: "the dashboard
shows real traffic and growth". The Prose need: `Admin::DashboardController`,
`Admin::PostDashboardController`, `PostEngagementQuery`,
`TimeBucketing#trend_comparison`, `chart_controller.js`. prose-swift's
dashboard is a stub and it has no post dashboard. Ledger:
`docs/issues/m5/README.md`, the line `- [ ] #456 (29-port-admin-dashboard-and-post-dashboard)`
(line 462 at `9969ab1`). Blockers #454, #455 and #480 are merged; #483
(`Post.editable(by:)`) is merged.

## ADR Coverage

**No new API is designed here.** Everything the app calls is covered by an
accepted ADR; one covered piece is not built yet (Gap A).

| Call | ADR | State |
|---|---|---|
| `countDistinct(_:groupedBy:on:)`, `countDistinct(_:on:)`, `count(groupedBy:per:on:)`, `DateBucketCounts.filled` | 0076 | built (#480) |
| `count(groupedBy:on:)`, `count(on:)`, `where`, `.in`, `sort`, `limit`, `find` | 0013 | built |
| `NestedResource(_:under:show:)` and its `path(_:)` | 0064 decision 2 ("added … when a port pulls them") | **not built: Gap A** |
| `Resource`, `Resources`, `Group(before:)` | 0010 | built |
| `pinAll` covering the new Stimulus controller | 0011 | built |

Gap A needs a cumulus issue, not `/design-api`. Suggested text: "Routes:
`NestedResource` gains `show` (ADR 0064 decision 2), pulled by #456.
`show:` is a labelled optional argument, `(Request, Q) -> some
AsyncResponseEncodable`, served at `GET <parent base>/:<parent param>/<name>`;
`path(_:)`'s debug assertion accepts a resource with only `show`; the route
table row and the doc comment's 'Only `create` and `destroy` exist' sentence
are updated; tests beside the existing `NestedResource` ones." Note for
whoever plans it: `Get` and `Resources` each keep a `some` and an `any`
initializer apart on purpose (Swift 6.2 on Linux hangs compiling one shape
passed to the other); follow that file's comment.

cumulus #500 (a doc gap on the nil group key of `countDistinct(_:groupedBy:)`)
does not affect this issue: `PostView.postID` is not optional.

## Files to Touch

All paths are in **prose-swift**
(`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-456`) unless marked
cumulus.

New app files:

- `app/queries/Trend.swift` — `struct Trend: Equatable, Sendable { var current: Int; var previous: Int; var change: Double }`
  with `init(current:previous:)` computing `change` (Rails
  `percentage_change`; negative zero stored as `0`), `enum Direction { up, down, flat }`,
  `var direction`, `var isShown: Bool` (false when change is 0 and previous
  is 0), `var changeText: String` (`+12.5`, `-33.3`, `0.0`), and
  `static func window(now:) -> (current: Date, previousStart: Date, previousEnd: Date)`
  (30 and 60 days back). Rails: `TimeBucketing#trend_comparison`,
  `period_bounds(:month)`, `AdminHelper#render_trend`.
- `app/helpers/Percent.swift` — `static func rounded(_:) -> Double` (one
  decimal, half away from zero, rounded before formatting) and
  `static func string(_:) -> String` (always one decimal, correct for
  negative values). One place for Ruby's `Float#round(1)` printing.
- `app/queries/DashboardReport.swift` — a `Sendable` value holding
  everything the dashboard prints, and
  `static func load(posts: Query<Post>, now: Date, on db: Database)`, which
  makes every database call for the page, none inside a loop. Nested row
  types: `PostRow` (post, views), `EngagedRow` (post, views, loves),
  `RecentPostRow` (post, author name), `ChannelRow` (label, count).
  Computed: `viewsJSON`, `subscribersJSON` (through `ChartJSON.object`),
  `hasViewData`, `hasSubscriberData` (series sum > 0), `sources`
  (first five `TrafficReport.SourceBar`s).
- `app/queries/PostDashboardReport.swift` — the same for one post:
  `static func load(post: Post, now: Date, on db: Database)`; views and
  unique viewers (all time), `engagementRate: String`, 30-day sources with
  integer bar widths, 30-day by-day series and `chartJSON`, approved comment
  count, the 10 newest comments each with its author's `displayHandle`, the
  post's author name. Rails: `PostEngagementQuery` plus the queries
  `post_dashboard/show.html.erb` makes itself.
- `app/controllers/admin/PostDashboardController.swift` —
  `extension Admin { struct PostDashboardController: Controller }` with
  `show(_ req: Request, slug: String)`: the post is
  `try await Post.editable(by: Current.user.value).find(\.slug, slug, on: req.db)`
  (a missing slug and another writer's post both throw `ModelNotFound`, a
  404), then `PostDashboardReport.load`, then render. No other way to the
  post exists in this file.
- `app/views/admin/post_dashboard/show.html` — port of
  `admin/post_dashboard/show.html.erb`, `@template(report: PostDashboardReport)`,
  `@layout(Layouts.Admin(title: "\(report.post.title) Analytics — \(Current.site.value.name)"))`.
- `app/views/components/admin/trend.html` — `@template(trend: Trend)`: the
  `<p class="mt-1 text-xs …">` line, the three colour classes written as
  literals in the template (chosen with `@if`/`@switch` on
  `trend.direction`), nothing when `!trend.isShown`.
- `app/javascript/controllers/chart_controller.js` — verbatim copy of
  Prose's file. `lib/svg_chart.js` already holds `renderSparkline` (#455
  copied the whole file); it does not change. `pinAll` covers the new file,
  so `app/config/importmap.swift` does not change.

Edited app files:

- `app/queries/PostViewsQuery.swift` — add `trend(now:on:) -> Trend` (two
  counts), `topPosts(limit:since:among:on:) -> [(post: Post, views: Int)]`,
  `topEngaged(limit:since:among:on:) -> [(post: Post, views: Int, score: Double)]`.
  `among` is a `Query<Post>`. Existing methods are untouched.
- `app/queries/SubscriberGrowthQuery.swift` — add
  `byDay(since:now:on:) -> DateBucketCounts` (Rails `growth_by_day`),
  `trend(now:on:) -> Trend`,
  `acquisitionChannels(on:) -> (fromPosts: Int, direct: Int)`; give
  `topPosts` an `among posts: Query<Post>` parameter used in its posts read.
- `app/queries/GrowthReport.swift` — `load(range:posts:now:on:)`, passing
  `posts` to `topPosts`. The parameter has no default.
- `app/queries/TrafficReport.swift` — `percent(_:)` delegates to
  `Percent.string` (same output for the non-negative values it gets; its
  tests stay).
- `app/models/Post.swift` — add
  `extension Query where M == Post { var live: Query<Post> }` holding the
  two conditions, and make `static var live` return `Post.where().live`, so
  a scope can be narrowed to live posts (`posts.live`) without repeating the
  rule. `Query` has no merge of two queries; this is plain Swift, not a gap.
- `app/controllers/admin/DashboardController.swift` — `show` becomes
  `DashboardReport.load(posts: Post.editable(by: Current.user.value), now: Date(), on: req.db)`
  and renders it; rewrite the doc comment (the "stub" and "M5" wording goes).
- `app/controllers/admin/GrowthController.swift` — pass
  `posts: Post.editable(by: Current.user.value)`.
- `app/views/admin/dashboard/show.html` — port of
  `admin/dashboard/show.html.erb`, `@template(report: DashboardReport)`. The
  two cards with a trend are written inline with `<AdminTrend>` inside (as
  the traffic and growth pages write their special cards inline); the plain
  ones use `<AdminStatCard>`. `stat_card.html` does not change.
- `app/views/admin/growth/show.html` — the title link becomes
  `Routes.adminPostDashboard.path(row.post.slug)`; delete the
  `TODO(cumulus#456)` comment. (Step 8, after Gap A.)
- `app/config/admin_posts_routes.swift` —
  `static let adminPostDashboard = NestedResource("dashboard", under: adminPosts, show: Admin.PostDashboardController.show)`
  with a doc comment naming `resource :dashboard, only: [:show], controller: "post_dashboard"`
  and `admin_post_dashboard_path(post)`. (Step 8.)
- `app/config/routes.swift` — list `adminPostDashboard` after
  `adminPostPreview` in the `RequireAuthentication(), LoadAdminLayout()`
  group. (Step 8.)
- `README.md` — lines 104-111: describe the dashboard and the post
  dashboard; drop "The dashboard's own cards and charts are cumulus#456".

New and edited test files (`Tests/AppTests/`):

- `Support/AdminAnalyticsTestDatabase.swift` — add `Newsletter.self` and
  `App.Comment.self` to the dropped models; add
  `AnalyticsFixtures.newsletter(_:status:sentAt:recipientsCount:on:)`, and
  `authorID:`, `lovesCount:` and `slug:` parameters on
  `AnalyticsFixtures.post`. Comments use the existing
  `CommentsTestDatabase.comment(on:by:body:createdAt:approved:on:)`.
- `TrendTests.swift` — new, pure.
- `DashboardReportTests.swift` — new, Mongo, database
  `prose_swift_dashboard_report_test`: both `load` functions and the new
  query methods at a fixed `now`.
- `AdminDashboardTests.swift` — rewritten around the new page; moves from
  `AdminTestDatabase` (which six other files share and which drops neither
  views nor subscribers) to
  `AdminAnalyticsTestDatabase.withApp(database: "prose_swift_admin_dashboard_test")`.
  The layout, sign-out, flash and orphan-identity tests keep their
  assertions.
- `AdminPostDashboardTests.swift` — new, Mongo, database
  `prose_swift_post_dashboard_test`, through the routes.
- `AdminGrowthTests.swift` — the link pin near line 113 moves from
  `/edit` to `/dashboard`; add the writer case.
- `SubscriberGrowthQueryTests.swift` — pass `posts: Post.where()` to
  `GrowthReport.load` and `among:` to `topPosts`; add a scoped case.
- `AppTests.swift` — the import-map key set (near line 118) gains
  `controllers/chart_controller`.

cumulus (worktree `/Users/nwwatson/Projects/full-stack-vapor/cumulus-456`,
branch `issue-456-ledger`; a separate small PR, after the prose-swift PR
merges):

- `docs/issues/m5/README.md` — the #456 line becomes
  `- [x] #456 (29-port-admin-dashboard-and-post-dashboard) — nwwatson/prose-swift#<n>`;
  add a box under it for each gap issue filed (A and B), ticked or not as
  they stand.
- `docs/plans/issue-456.md` — this file.
- The PR body says `Closes #456`, links the prose-swift PR, and states the
  `bin/check` result.

## Order of Operations

0. Setup. In `prose-swift-456` confirm the branch and that
   `git -C ../cumulus log --oneline -1` is `b739534` or later (do not move
   the shared checkout). Start the private Mongo:
   `docker run -d --name mongo-456 -p 27032:27017 mongo:8 --wiredTigerCacheSizeGB 0.25`.
   **File the two cumulus gap issues** (Understanding; text for A under ADR
   Coverage) and tell the coordinator that step 8 waits on A.
1. `Percent` and `Trend` with `TrendTests`; point `TrafficReport.percent`
   at `Percent.string`. No Mongo.
2. `Query<Post>.live` in `Post.swift`. The existing suites that use
   `Post.live` prove it unchanged.
3. Query methods, with their cases in `DashboardReportTests`:
   - `PostViewsQuery.trend`: `views.where(\.createdAt >= current).count` and
     `views.where(\.createdAt >= previousStart, \.createdAt <= previousEnd).count`.
     **Named check:** two conditions on one field in one `where` must both
     apply (planner notes say they are joined under `$and`); the boundary
     test in Test Strategy proves it. If they do not, stop and file a gap.
   - `topPosts`: `counts = views.where(\.createdAt >= since).count(groupedBy: \.postID, on:)`;
     `posts = among.where(.in(\.id, Array(counts.keys))).all(on:)`; sort by
     views descending then `id.hexString`; `prefix(limit)`. No ids: skip the
     posts read.
   - `topEngaged`: `viewers = views.where(\.createdAt >= since).countDistinct(\.ipHash, groupedBy: \.postID, on:)`;
     `posts = among.live.where(.in(\.id, Array(viewers.keys))).all(on:)`;
     score `Double(lovesCount) / Double(viewers[id])`; sort by score
     descending then `id.hexString`; `prefix(limit)`; then one
     `views.where(\.createdAt >= since, .in(\.postID, winners)).count(groupedBy: \.postID, on:)`
     for the table's Views column. Three calls, whatever the data.
   - `SubscriberGrowthQuery.byDay`: `subscribers.where(\.confirmedAt >= since).count(groupedBy: \.confirmedAt, per: .day, on:)`
     then `.filled(from: since, through: now)`.
   - `SubscriberGrowthQuery.trend`: as the views trend, on `\.confirmedAt`.
   - `acquisitionChannels`: `subscribers.where(\.sourcePostID != nil).count`
     and `subscribers.where(\.sourcePostID == nil).count`.
   - `topPosts(limit:among:on:)`: the posts read becomes
     `posts.where(\.status == .published, .in(\.id, …))`.
4. `DashboardReport.load`. Calls, in order: subscribers total, new, by day,
   trend (2), channels (2); views total, by day, trend (2), sources;
   `topPosts` (2), `topEngaged` (3); recent posts
   (`posts.where(\.status == .published).sort(\.publishedAt, .descending).limit(5)`)
   and their authors (`Identity.where(.in(\.id, …))`, as `AdminPostRow.rows`
   does); `Post.where(\.status == .published).count`; newsletters sent since
   (`Newsletter.where(\.status == .sent, \.sentAt >= since).count`) and the
   five newest sent. `since` is `AnalyticsRange.d30.since(from: now)`. Add
   its `load` tests.
5. `PostDashboardReport.load` over
   `PostViewsQuery(views: PostView.where(\.postID == post.id))`:
   `total(since: nil)`, `uniqueViewers(since: nil)`, `byDay(since:now:)`,
   `sources(since:)`, `Comment.where(\.postID == post.id, \.approved == true).count`,
   the 10 newest comments, their identities in one `.in` read, the author
   identity. Engagement rate is `Percent.string` of
   `(lovesCount + approved) / views * 100`, `"0.0"` with no views. Source
   bar width is the integer `(count / views * 100)` rounded half away from
   zero, `0` with no views. Add its `load` tests.
6. `chart_controller.js`; the import-map pin in `AppTests.swift`.
7. The dashboard: `trend.html`, `dashboard/show.html`, `DashboardController`.
   Top-posts and top-engaged titles need `Routes.adminPostDashboard`; until
   step 8 lands, build and test this step on a local commit that is not
   pushed, or do step 8 first if Gap A is already fixed. Rewrite
   `AdminDashboardTests`. Pin markup from the **rendered output**
   (component calls add blank lines).
8. **Needs Gap A merged and the shared `../cumulus` moved by the
   coordinator.** The route in `admin_posts_routes.swift` and
   `routes.swift`, `PostDashboardController`, `post_dashboard/show.html`,
   `AdminPostDashboardTests`; repoint the growth link and pass the scope in
   `GrowthController`; update `AdminGrowthTests` and
   `SubscriberGrowthQueryTests`. If Gap A is not available when this step is
   reached, stop and report; do not substitute `Get` without the owner's
   word.
9. README.
10. Gate (Test Strategy). Manual sparkline check, written down. Open the
    prose-swift PR with: the gate result, the per-page table of database
    calls, the manual check, the nine interpretations, and the note against
    the "sorts last" criterion. Rebase late: `routes.swift`,
    `admin_posts_routes.swift`, `Post.swift` and the import-map pin are
    lines other M5 sessions edit; keep both sides.
11. After that PR merges: the cumulus PR from `cumulus-456` (rebase on
    `origin/master` first; the branch was cut at `9969ab1`), `bin/check` in
    cumulus, result in the PR body, `Closes #456`.

## Test Strategy

Swift Testing in prose-swift `AppTests`, against a real MongoDB, never a
mocked driver. Mongo suites carry
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }`
and are `.serialized`.

**How the tests find Mongo.** They read `CUMULUS_TEST_MONGO_URL`, else
`mongodb://localhost:27017/prose_swift_test`; never `MONGO_URL`.
`Tests/AppTests/Support/SiteTestDatabase.swift` `url(named:)` keeps that
URL's host and port and replaces the database name with the suite's own, so
each suite needs a database name no other suite uses. The gate:

```
/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh issue-456 \
  env CUMULUS_TEST_MONGO_URL=mongodb://localhost:27032/prose_swift_test bin/check
```

`bin/check` is format lint, `swift build --build-tests`, `swift test`. Use
the same wrapper for a filtered `swift test --filter <Suite>`.

Numbers are tested on the `load` functions with a **fixed `now`** (and
fixture dates before the real today, because `Post.live` reads the real
clock). Page tests seed relative to the real clock and assert only what
cannot move at UTC midnight.

Criteria, in the issue's order:

1. **Authorization.**
   - `AdminPostDashboardTests`: a writer `GET`s another writer's
     `/admin/posts/theirs/dashboard` and gets 404, and the body holds
     neither the post's title nor a comment body; the same writer's own
     post is 200; an admin gets 200 on both. Model the sign-in on
     `AdminPostsOwnershipTests.withWriterAndOther`.
   - `AdminDashboardTests` "a writer is linked to no post they cannot
     open": a writer signed in, another writer's published post with views,
     loves and a recent `publishedAt`, and the writer's own. The body
     contains no `href="/admin/posts/theirs` at all, contains the own
     post's dashboard and edit links, and "Total Views (30d)" still counts
     both posts' views.
   - `AdminGrowthTests`: the same for the growth table.
   - `SubscriberGrowthQueryTests` / `DashboardReportTests`: `topPosts`,
     `topEngaged` and recent posts with `Post.editable(by: writer)` return
     only that writer's posts, and a writer's post ranked sixth site-wide
     is still listed (the scope applies before the cut to five).
   - Code review, recorded in the PR: `PostDashboardController` has one
     post lookup and it starts from `Post.editable(by:)`.
2. **The dashboard's numbers** (`DashboardReportTests`, fixed `now`): total
   subscribers excludes unconfirmed and unsubscribed; new in 30 days;
   total views in 30 days; published posts counts `published` only;
   newsletters sent counts `sent` with `sentAt` in the window, not a draft
   and not one sent 31 days ago. Trends, for views and for subscribers:
   previous 0 and current 0 gives 0.0 and `isShown == false`; previous 0
   and current 3 gives 100.0; 3 against 2 gives 50.0; 1 against 3 gives
   -66.7; equal non-zero gives 0.0 and `isShown == true`; a row exactly 30
   days before `now` counts in **both** periods; one a second older than 60
   days counts in neither. `TrendTests` (pure): `changeText` `+50.0`,
   `-66.7`, `0.0`, `+100.0`; direction; 1999 against 2000 prints `-0.1` and
   2499 against 2500 prints `0.0` (interpretation 8); `Percent.string` for
   1 of 400 is `0.3`.
3. **Sparklines.** `DashboardReportTests`: at a fixed `now`, `viewsJSON` and
   `subscribersJSON` are exact strings with 31 keys in date order, the
   first `since`'s day, the last `now`'s day, zero on days with no rows.
   `AdminDashboardTests`: the page has two elements carrying
   `data-controller="chart" data-chart-target="canvas" data-chart-data-value="{&quot;`,
   no raw `"` inside the value, and each value, unescaped and parsed, has
   31 entries; with one view seeded an hour ago the views entries sum to 1.
   `AdminPostDashboardTests`: the same attribute once, for that post's
   views only.
4. **Top lists** (`DashboardReportTests`): seven posts with hand-chosen
   view counts give the five expected titles in order, a draft with views
   included (Rails joins any status), a view 31 days old not counted, ties
   by id. Top engaged: hand-computed scores (for example 4 loves over 2
   viewers beats 3 loves over 3 viewers; 5 views from one `ipHash` are one
   viewer); the Views column is the view count, not the viewer count; a
   draft with views and loves is absent; a post with loves and no view in
   the window is **absent** (interpretation 3; the criterion says "last");
   six qualifying posts give five.
5. **Sources, channels, recent lists.** `DashboardReportTests`: sources are
   the first five of six with widths relative to the largest;
   `acquisitionChannels` counts confirmed subscribers with and without a
   source post, ignoring unconfirmed and unsubscribed ones; recent posts
   are the five newest `published` by `publishedAt` with author names, a
   newer draft and a newer scheduled post left out (this replaces the
   stub's "updated last, any status"); recent newsletters are the five
   newest `sent` by `sentAt`. `AdminDashboardTests`: the page prints
   "From posts" and "Direct signup" rows, hides a channel with no
   subscribers, prints `<n> loves`, the author and the short date, the
   newsletter title linking to `/admin/newsletters/<id>`, and "View
   details" linking to `/admin/traffic`.
6. **Empty states** (`AdminDashboardTests`, empty database but for the
   signed-in user): 200; every card reads 0; no trend line; "No view data
   yet.", "No subscriber data yet." (twice: sparkline and acquisition),
   "No traffic data yet.", "No views recorded yet." (twice), "No published
   posts yet.", "No newsletters sent yet.".
7. **Post dashboard** (`DashboardReportTests` for the numbers,
   `AdminPostDashboardTests` for the page): views and distinct viewers are
   all time and of this post only (another post's views do not count);
   loves; engagement rate with 1 love, no approved comment and 400 views
   is `0.3%` (the rounding pin), with 2 loves, 1 approved and 1 unapproved
   comment and 8 views is `37.5%`, and with no views is `0.0%`; sources and by-day cover 30 days only; a source bar width
   is an integer of the all-time total; 12 comments give the 10 newest in
   order, an unapproved one carries "Pending", an approved one does not,
   and the heading reads `Comments (<approved count>)` counting all
   approved ones, not the 10 shown; the subline reads `Published <date> ·
   <author>` or `Draft · <author>`; "Edit Post" and "View Live" hrefs.
   Unknown slug 404. Signed out: 303 to `/admin/session/new`. Empty states:
   "No view data yet.", "No traffic data yet.", "No comments yet.".
8. **Links.** `AdminDashboardTests`: top-posts and top-engaged titles are
   `href="/admin/posts/<slug>/dashboard"`; recent posts are `/edit`
   (interpretation 6). `AdminGrowthTests`: the table links to `/dashboard`.
   `AdminPostsTests` (or the dashboard suite): `GET /admin/posts` contains
   no `/dashboard"` href.
9. **Bounded queries: code review, recorded in the PR.** Neither repo can
   count Mongo commands. The PR body carries a table of every database call
   per page: the dashboard makes 22 (step 4's list) and the post dashboard 9
   (the lookup and step 5's eight), plus the filters' session, user,
   identity and site reads every admin page makes; none depends on the
   number of posts, views or days. What makes it reviewable: every call is
   in one of the two `load` functions or the query methods they call, and
   none is inside a loop. The table also says what is **not** bounded: the
   size of the two posts reads (Gap B).
10. **Manual check, recorded in the PR.** `bin/setup` or the usual dev flow
    with the seeds (`DevViews` seeds 300 views over 90 days), sign in, open
    `/admin`: both sparklines draw a line with a filled area; open a post
    dashboard from a top-posts title: its sparkline draws. Write down what
    was seen, including that the subscriber line is nearly flat (the seeds
    have one confirmed subscriber) and that no newsletter is seeded. The
    fresh worktree has no built `app/assets/builds/tailwind.css`; if no
    Tailwind binary is at hand, say the classes were not checked.

Also: escaping. A post titled `"><script>alert(1)</script>`, a comment body
and an identity handle with the same text, and a newsletter title likewise
render escaped on both pages, and the bodies contain no `<script>alert(1)`.

**Existing tests that change, and why that is not a regression:**
`AdminDashboardTests`' stub cases (`listsTheFiveMostRecentlyUpdatedPosts`,
the `/edit` pin and "No posts yet.") go, because the criterion replaces the
stub's list; `AdminGrowthTests`' link pin and the `GrowthReport.load` call
sites change by design; the import-map key set gains one module.
`AuthTests`, `SeedsTests`, `AdminPagesTests` and `AdminCommentsTests` also
fetch `/admin` but assert only the welcome line and the sidebar, which stay.
No model, seed, sidebar link or non-GET route is added, so the seeded-line
pins, the sidebar pins and `onlyThePostsRoutesWrite` do not move.

No JavaScript unit tests: prose-swift has no JS runner and the file is a
verbatim copy.

## Non-Goals

- **No cumulus source change from this issue.** Gap A and Gap B are their
  own issues. No `db.mongo`, no `import MongoKitten` in app code.
- No `Get("admin/posts/:slug/dashboard", …)` in place of the nested
  resource without the owner's word.
- No fediverse likes card (not shown as 0 either), no revenue or membership
  cards (#461), no newsletter open/click analytics.
- No range selector on the dashboard, no injected clock in controllers, no
  cache, no roll-up collection, no `async let` fan-out.
- No new index. `PostView` has `createdAt` and `(postID, createdAt)`;
  `Comment` has `(postID, approved, createdAt)`. Do not add `sentAt`,
  `confirmedAt` or `sourcePostID` indexes (Prose has none on `sent_at`).
- No change to `stat_card.html`, `range_selector.html`, `svg_chart.js`, the
  traffic page, the sidebar, `AdminIcon`, seeds or `SeedsTests`.
- No link from the admin posts list to the post dashboard.
- No per-writer versions of the site-wide numbers, and no hiding of the
  dashboard, traffic or growth pages from writers.
- No change to who may open the newsletter or comments admin pages.
- Do not merge `TrafficReport.SourceBar` and the post dashboard's integer
  bar into one type; they round differently in Prose.
- Do not "fix" interpretations 3, 4 or 6 without the owner's word.

## Risks

- **Gap A's timing.** Step 8 is roughly a third of the work and cannot
  start until a cumulus PR merges and the shared checkout moves. Steps 1 to
  7 can be done and gated first, but step 7's templates name the route.
- **This is authorization code.** One lookup that starts from `Post.where()`
  instead of `Post.editable(by:)` shows a writer another writer's analytics
  and pending comments. The tests pair each 404 with a 200 so a route that
  is simply broken cannot pass as "refused".
- **`Post.live` reads the real clock** (`.now`), not the injected `now`.
  Fixed-`now` tests must use `publishedAt` values in the real past, and
  must not expect a post published "after `now`" to be excluded.
- **Whole-document posts reads** (Gap B): fine at Prose's size; noted in
  the PR, not worked around.
- **`ModelNotFound` must answer 404 on a GET through a nested route** as it
  does for the edit page; the paired request test proves it.
- **Unset `RequestLocal` ends the test process.** The templates read
  `Current.site`; test pages through the routes, not by rendering the
  template struct.
- **Other suites' databases.** Every suite that fetches `/admin` now runs
  the dashboard's reads against its own database, including collections it
  never dropped. Counts and grouped counts decode nothing, but the five
  newest sent newsletters and posts are decoded; a stale document from an
  older schema in a long-lived local Mongo would turn those suites' `/admin`
  into a 500. The private `mongo-456` container starts empty.
- **Tailwind.** `lg:grid-cols-5`, `lg:grid-cols-4`, `col-span-2`,
  `text-green-600`, `text-red-600`, `bg-yellow-100`, `text-yellow-800`,
  `bg-indigo-600`, `w-24`, `last:border-0` may be new to the port's
  stylesheet. Keep every class a literal in an `.html` file. Only a built
  dev app proves they exist.
- **Template limits.** A `RoutePath` cannot be a component prop; pass app
  types. Whether `@template` props can have default values is unknown,
  which is why the trend line is its own component instead of an optional
  prop on the stat card.
- **Shared lines and the shared checkout.** `routes.swift`,
  `admin_posts_routes.swift`, `Post.swift`, the import-map pin and
  `docs/issues/m5/README.md` are edited by other sessions; `../cumulus`
  moved once while this plan was written (`9969ab1` to `b739534`).
- **Fresh worktree.** `prose-swift-456` has no `.build` (a cold build first)
  and no `app/assets/builds/tailwind.css`; if `PagesControllerTests` fails
  for that file alone, it is the worktree, not this change.

## Complexity Assessment

**medium** for the port itself, at the upper end: no new model and no
framework design, but about thirty numbers on two pages with exact Rails
semantics, three of which the issue's summary gets wrong or leaves open
(the inclusive trend bound, "sorts last", published against live), and a
rewrite of an existing suite. Two things the label does not show: the work
is **auth-adjacent** (the post dashboard's lookup and four scoped lists are
the only thing between a writer and another writer's analytics and pending
comments), which argues for the stronger model on steps 7 and 8 and their
review; and it has an unbuilt framework prerequisite (Gap A, itself low),
so it cannot finish in one pass.
