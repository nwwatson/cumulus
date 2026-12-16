---
title: "Port: admin dashboard (stat cards, sparklines, top posts) and the per-post dashboard"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [27-port-page-view-tracking, 28-port-traffic-and-growth-dashboards, 54-odm-date-bucketed-and-distinct-counts]
---
## Milestone & why now
M5, track C, the track's closing demo: "the dashboard shows real traffic and
growth". prose-swift's dashboard is a stub: a greeting and the five posts
updated last, of any status (`app/controllers/admin/DashboardController.swift:5-18`,
"whose stat cards, charts and traffic summaries are M5"). There is no
per-post dashboard.

Prose's behaviour:
- **Dashboard** (`admin/dashboard_controller.rb:3-27`, view
  `admin/dashboard/show.html.erb`), with `since` = 30 days ago:
  - stat cards: total subscribers and new in 30 days with a month-over-month
    trend; total views in 30 days with its trend; published posts; newsletters
    sent in 30 days. A trend compares the last 30 days with the 30 before
    and rounds the percentage change to one decimal; a previous count of 0
    gives 0.0 when the current is 0, else 100.0
    (`queries/concerns/time_bucketing.rb:16-23,33-48`);
  - sparklines (`chart_controller.js`, `renderSparkline`) of views by day
    and subscriber confirmations by day;
  - top 5 posts by views in 30 days (`post_views_query.rb:26-33`);
  - top 5 engaged published posts: `loves_count / distinct viewers` in 30
    days, highest first, posts with no viewers last (`:45-58`);
  - traffic sources (30 days); acquisition channels: confirmed subscribers
    from a post vs direct (`subscriber_growth_query.rb:54-61`);
  - 5 recent published posts with author; 5 recent sent newsletters.
  - Post titles link to the post dashboard.
- **Post dashboard** (`admin/post_dashboard_controller.rb`,
  `resource :dashboard` nested in posts, `routes.rb:97`, found by slug via
  `Admin::PostScoped`): total views and distinct viewers (all time), loves,
  fediverse likes, engagement rate = (loves + approved comments) / views as
  a percentage to one decimal, 0.0 with no views
  (`queries/post_engagement_query.rb:25-27`, `time_bucketing.rb:25-29`);
  sources and views by day for 30 days; the 10 newest comments with a
  "Pending" badge on unapproved ones and the approved count
  (`post_dashboard/show.html.erb:68-90`); "Edit post" and "View live".

## App-developer API
App code (prose-swift), reusing 28's queries:
```swift
static let adminPostDashboard = NestedResource("dashboard", under: adminPosts,
    show: Admin.PostDashboardController.show)          // ADR 0064

struct Trend: Equatable { var current: Int; var previous: Int; var change: Double }
extension PostViewsQuery {
    func trend(now: Date) async throws -> Trend               // two range counts
    func topPosts(limit: Int, since: Date) async throws -> [(Post, Int)]       // count(groupedBy: \.postID)
    func topEngaged(limit: Int, since: Date) async throws -> [(Post, Double)]  // see below
}
```
Top engaged needs distinct viewers per post. With 28's framework terminal
that is one more shape (distinct `ipHash` per `postID`); without it, one
`count(groupedBy: \.ipHash)` per published post that has views in the
window. The draft for 28's gap should take this shape too (see 28).

## Rails analogue / deliberate divergence
A port of the two controllers and views over 28's query objects. The only
divergences: the dashboard reads an injected clock (`now`) so the 30-day
windows are testable, and fediverse likes show only once draft 47 ports
them (the card is left out until then, not shown as 0).

## Acceptance Criteria
- [ ] The dashboard's numbers on seeded data with known answers: each stat
      card, both trends (including previous = 0 with current 0 and > 0),
      published posts, newsletters sent in 30 days. Tests with a fixed `now`.
- [ ] Sparklines get views by day and confirmations by day for 30 days as
      JSON in `data-chart-data-value`. Test.
- [ ] Top 5 by views and top 5 engaged match hand-computed lists; a post
      with loves but no viewers in the window sorts last; drafts are excluded
      from engaged as Prose's `Post.published` does. Tests.
- [ ] Sources and acquisition channels (post vs direct) render. Recent
      posts are the five newest published (replacing the stub's "updated
      last, any status") with authors; recent newsletters the five newest
      sent. Tests.
- [ ] Empty states render on an empty database. Test.
- [ ] `/admin/posts/:slug/dashboard`: views, distinct viewers, loves,
      engagement rate (0.0 with no views), sources and views by day for 30
      days, the 10 newest comments with "Pending" on unapproved ones, and
      the approved count. Unknown slug 404; signed out redirects. Tests.
- [ ] Titles on the dashboard and the growth page link to the post
      dashboard, as Prose's do (`dashboard/show.html.erb:87,118`,
      `growth/show.html.erb:86`); the admin posts list does not (Prose's
      doesn't). Test.
- [ ] The dashboard issues a bounded number of queries, independent of the
      number of posts, views and days, except the documented per-post
      fallback for top engaged if 28's terminal is not available. Code
      review recorded in the PR.
- [ ] Manual check, recorded in the PR: the sparklines draw.

## Tests
prose-swift `AppTests` against a real Mongo (`AdminDashboardTests`), with a
fixed clock and seeded views, subscribers, comments and newsletters.

## Out of scope
- Fediverse likes (47).
- Revenue and membership cards (34).
- Newsletter open and click analytics (41).
