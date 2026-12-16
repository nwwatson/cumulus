---
title: "Port: page-view tracking — record each post view with a hashed IP, referrer source and UTM tags"
labels: [complexity:medium, area:port, kind:feature]
depends_on: []
---
## Milestone & why now
M5, track C (analytics). Every number on Prose's dashboard, traffic page
and per-post dashboard (28, 29) is counted from `post_views`. prose-swift
records nothing: "Rails' `Trackable#track_post_view` (a write per GET)
arrives with analytics in M5" (`app/controllers/PostsController.swift:8-9`).

Prose's behaviour:
- **When:** `PostsController#show` calls `track_post_view(@post)` after
  loading a live post (`posts_controller.rb:27`), for every reader:
  anonymous, member, staff, bots, and on a paywalled post too. Nothing else
  is tracked (not the index, pages or feeds).
- **How** (`concerns/trackable.rb:6-13`, `jobs/track_post_view_job.rb`):
  `TrackPostViewJob.perform_later(post_id, remote_ip, user_agent,
  referrer)`; the job parses the referrer and creates one row.
- **Row** (`db/structure.sql:38`, `post_view.rb`): `post_id`, `ip_hash`
  (required), `user_agent` (truncated to 500), `referrer` (2000),
  `source`, `referrer_domain`, `utm_source`, `utm_medium`, `utm_campaign`
  (each 255), timestamps.
- **IP hash** (`post_view.rb:12-14`): SHA-256 hex of
  `"<ip>-<first 16 chars of secret_key_base>"`. The raw IP is never stored.
- **Referrer** (`services/referrer_parser.rb`): blank is `direct`; otherwise
  the host (lowercased, `www.` stripped) is the domain, and the source is
  `google`, `twitter` (`twitter|x.com`), `facebook`, `linkedin`, `reddit`,
  `hackernews` (`hn|hacker-news|news.ycombinator`) by substring, else
  `other`; UTM values come from the referrer's own query string; an
  unparsable URL is `other` with no domain.
- **Indexes:** `post_id`, `created_at`, `(post_id, created_at)`,
  `referrer_domain`, `utm_source`, `utm_campaign`
  (`db/structure.sql:42-44,169-171`).
- **Deleting a post** deletes its views (`post.rb:21`, `dependent: :destroy`).
- `remote_ip` is Rails' proxy-aware client IP (`X-Forwarded-For` from a
  trusted, private-address proxy).

## App-developer API
App code (prose-swift):
```swift
@Model("post_views")
struct PostView {
    var id: ObjectID; var postID: ObjectID; var ipHash: String
    var userAgent: String?; var referrer: String?
    var source: Source; var referrerDomain: String?
    var utmSource: String?; var utmMedium: String?; var utmCampaign: String?
    var createdAt: Date
    enum Source: String, Codable, Sendable { case direct, google, twitter, facebook, linkedin, reddit, hackernews, other }
    static var indexes: [Index<PostView>] { [Index(\.createdAt), Index(\.postID, \.createdAt)] }
}

// PostsController.show, after the post is found
try await PostView.record(post: post, request: req)   // never fails the page
```

## Rails analogue / deliberate divergence
`Trackable` + `TrackPostViewJob` + `ReferrerParser`. Divergences:
- **No job.** The job defers one insert; a CumulusQueue job would cost an
  insert to enqueue plus a claim and the insert (ADR 0040). The port
  inserts directly, after the page's reads; a failed insert is logged and
  the page still answers 200.
- **IP hash:** HMAC-SHA256 of the IP keyed by a key derived from the app's
  own `SECRET_KEY_BASE`. Prose never ran in production, so nothing needs to
  match Rails' hashes.
- **Indexes:** only `createdAt` and `(postID, createdAt)`, which serve
  every query in 28 and 29 (each starts with a range on `createdAt`, per
  post or site-wide) and the delete by post. Prose's three single-field
  indexes on `referrer_domain`, `utm_source` and `utm_campaign` serve no
  lookup there: those are grouped after the date match.
- **Client IP:** a small `ClientIP` helper in the app reads the last
  `X-Forwarded-For` hop only when the peer is a loopback or private
  address (Rails' default trusted proxies), else `req.remoteAddress`.
  Draft 51's TLS proxy is such a peer. If a second consumer appears
  (`Session.swift:40` records the peer address today), it can move to the
  framework then.

## Acceptance Criteria
- [ ] Viewing a live post stores one `PostView` with the post's id, an IP
      hash, the user agent (truncated to 500) and the referrer (2000). Test.
- [ ] A 404 (draft, future, unknown slug) stores nothing; the index, pages
      and feed store nothing. Tests.
- [ ] A gated post's view is stored even when the paywall shows. Test.
- [ ] The raw IP appears in no stored field; two views from one IP share a
      hash, two IPs differ, and changing `SECRET_KEY_BASE` changes it. Test.
- [ ] `ReferrerParser` table test covering every row of `referrer_parser.rb`:
      blank, each named source, `www.` stripping, UTM from the referrer's
      query, an unparsable referrer, and a 300-character UTM truncated to 255.
- [ ] `ClientIP`: with a private peer, the last `X-Forwarded-For` hop is
      used; with a public peer, the header is ignored (a spoofed header
      cannot choose the hashed IP). Tests.
- [ ] A failing insert (collection made unwritable in the test, or an
      injected error) still answers the post page 200 and logs. Test.
- [ ] Deleting a post deletes its views (`Post+Destroy.swift`). Test.
- [ ] Indexes are declared and created by `db prepare`. Schema test.
- [ ] Seeds add a spread of views over the last 90 days with mixed sources
      and UTM tags, so 28 and 29 have something to show.

## Tests
prose-swift `AppTests` against a real Mongo (`PostsControllerTests`,
`SchemaTests`); `ReferrerParser` and `ClientIP` as unit tests.

## Out of scope
- Bot filtering, de-duplication or sampling: Prose has none.
- Retention or roll-ups of old views: Prose keeps every row.
- The dashboards that read the views (28, 29).
