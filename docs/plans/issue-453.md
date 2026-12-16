# Issue #453: Port: post visibility and the paywall — choose it in the admin, gate the page for members and staff, and stop the RSS and search leaks

## Understanding

Prose posts have a visibility: public, members-only or paid-only. prose-swift
stores and imports it, and already renders the teaser and the paywall for a
gated post. Three things are missing or wrong:

1. The admin cannot set it. `Post.Draft` has no `visibility`, and
   `Post.apply(_:)` never writes it, so a post keeps whatever it was imported
   or seeded with and a new post is always public.
2. The post page decides with `post.visibility == .public`. A signed-in admin,
   writer or confirmed subscriber sees the paywall too.
3. Two leaks. The RSS feed prints the full body of every live post in
   `content:encoded`. Search snippets are cut from the whole plain body, so a
   search shows up to 32 words from anywhere in a gated post.

The owner decided on 2026-12-15 to fix the paywall leaks rather than port
them. This issue owns the feed and the search snippets.

**Where the code goes.** This is a port issue. All Swift lands in the
prose-swift app, worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-453` (branch
`issue-453-visibility`). Nothing changes under cumulus `Sources/`. The cumulus
side is this plan and the ledger tick.

**The base moved while this was planned.** The branch was cut from prose-swift
`f3a9753` (#483). `origin/master` is now `2d91dbf`, which merges #454 (page
views, PR #43). Step 0 rebases. Everything below is written against
`2d91dbf`. #454 changed the tail of `PostsController.show` (it awaits the
reads into a `loaded` tuple and calls `PostView.record` whatever `canView`
is), the type's doc comment (lines 8-9), one test in `PostsControllerTests`,
`PostsTestDatabase`, `SeedsTests` and the seeds. This plan stays out of all of
those lines; see Risks.

**The rule, from the Rails source.**

- `post/accessible.rb:8-15`, `accessible_by?(subscriber)`: public yes; no
  subscriber no; members-only needs `subscriber.confirmed?`; paid-only needs
  `subscriber.paid_member?`.
- `concerns/membership_access.rb:6-12`, `can_view_post?`: public, or any
  signed-in user (admin or writer), or `accessible_by?(current_subscriber)`.
- `concerns/subscriber_authentication.rb:19-27`: `Current.subscriber` is
  looked up through `Subscriber.confirmed` (confirmed and not unsubscribed),
  and a cookie naming anyone else is deleted. So an unconfirmed or
  unsubscribed subscriber is never a `current_subscriber`.
- `posts/show.html.erb:43-103`: inside `@can_view` are the body, the table of
  contents, the tags, the love button, the share buttons, previous/next,
  related posts and the comments. Outside are the header, the featured image,
  the teaser (`excerpt`, 300 characters of the plain body) and `_paywall`.
  prose-swift's `posts/show.html` already has exactly this split.

**What was checked against the code** (prose-swift `2d91dbf`, cumulus master
`22c495e`, prose-rails).

| Claim in the issue | What the code says |
|---|---|
| `Post.visibility` at `app/models/Post.swift:19,44` | True. |
| `Post.Draft` has no `visibility`, `Post+Draft.swift:15-29` | True. |
| "so every saved post resets to public" | **Not what happens.** `apply(_:)` does not touch `visibility`, so a saved post keeps its stored value, and a new post gets the model default, public. The defect is that the admin cannot change it. The fix is the same. |
| `canView` at `PostsController.swift:72-74,85` | True, same lines after #454. |
| Feed leak at `FeedsController.swift:13-15` and `feeds/index.rss:16` | True. Lines 13-15 are the doc comment; the leak itself is the template line. |
| Snippets at `helpers/SearchSnippets.swift:38` | True. |
| Session resumed in `ResumeIdentity.swift:22` | True. |
| Comments open on gated posts, `CommentsController.swift:17-20` | True. That doc comment already says so. |
| `RequestLocal` and `Current` exist as the sketch assumes | True. `RequestLocal<Value: Sendable>` is public in cumulus `Sources/CumulusCore/Routing/RequestLocal.swift`. `Current` is the app's own enum (`app/models/Current.swift`, `Current+Subscriber.swift`). |
| `seoDescription` is at most 155 characters of the body | True (`Post+View.swift:8-12`), or the author's own meta description or subtitle. |
| The paywall and its texts need building | **Already built.** `app/views/components/paywall.html` has both branches with Prose's texts, and no upgrade link. `PostsViewTests.paywallBothVisibilities` and `PostsControllerTests.membersOnlyRendersTheTeaserAndPaywallNeverTheBody` pin it for an anonymous reader. |
| Rails line references (`accessible.rb`, `billable.rb:8-14`, `membership_access.rb`, `_paywall.html.erb:5-15`, `_settings_fields.html.erb:57-63`, `admin/posts_controller.rb:72`, `feeds/index.xml.builder:17`, `post/searchable.rb:17-32`) | All true. |
| Tests go in `PostsControllerTests`, `FeedsControllerTests`, `AdminPostsFormTests` | Partly. `PostsTestDatabase` does not drop users, sessions or subscribers and has no mail outbox, so the viewer matrix cannot run there. The plan adds a suite on its own database. See Test Strategy. |

**Three places where the plan differs from the issue's sketch.** All three
fail closed. Each is an open question for the owner, not a blocker.

1. *Paid-only needs a subscriber.* The sketch has `case .paidOnly:
   viewer.isPaidMember`. Rails returns false when there is no subscriber
   (`accessible.rb:10`). The plan writes `viewer.subscriber != nil &&
   viewer.isPaidMember`.
2. *Members-only also checks "not unsubscribed".* Rails' `accessible_by?`
   checks only `confirmed?`, and relies on the cookie filter never handing it
   an unsubscribed subscriber. The plan checks `isConfirmed &&
   !isUnsubscribed` in the model. No request can tell the difference today.
   It matters when #463 (REST API) and #464 (MCP) build a `Viewer` some other
   way.
3. *A form that leaves `visibility` out is refused.* `Draft.visibility` is a
   required `Post.Visibility`, as `status` is a required `Status`. A missing
   or unknown value is `FormError.missing` or `.invalid`, which cumulus
   answers 400 and saves nothing. The alternative, an optional that resets to
   public (ADR 0027 decision 3's rule for optional fields), would let a
   client that forgets the field publish a paid post.

**How the feed and search are fixed.**

- *Feed.* The feed is served outside the session filters (no cookie is read),
  so its reader is always anonymous. An item gets `content:encoded` only when
  `post.isViewable(by: .anonymous)`, which is the public posts. Gated items
  keep title, description, link, guid, date, author and categories.
- *Search.* A post the viewer cannot view has its snippet cut from
  `post.teaser` instead of `post.bodyPlain`. The teaser is what the gated
  page already shows. The post is still listed (Prose's match, and the issue
  says so). A staff user or an entitled subscriber gets the full-body
  snippet, by the same rule the page uses.

**A known limit, by the owner's decision.** A search still matches words past
the teaser, so a reader can test whether a word is in a paid body. The issue
puts "hiding gated posts from search results" out of scope. The PR body
records it.

## Milestone

M5, track B. The Prose need: `Post::Accessible` and `MembershipAccess` are
what paid memberships (#459, draft 32) stand on, and owner decision 2 of
2026-12-15 says the paywall leaks are fixed, not ported. #459 lists #453 as
a dependency in `docs/issues/m5/README.md`.

## ADR Coverage

No new API surface. `Viewer`, `Post.isViewable(by:)` and `Current.viewer` are
app code in prose-swift. They are built from cumulus API that accepted ADRs
cover and master ships: `RequestLocal` and `BeforeFilter` (ADR 0010),
`req.form` with required fields answering 400 (ADR 0027), plain-HTML forms
and `RenderedForm` (ADR 0028), sessions and signed cookies (ADR 0029, ADR
0041), XML templates (ADR 0012), text search (ADR 0016). No `/design-api` run
is needed.

**Framework gaps: none found.** If the implementer meets one, the rule in
prose-swift `CLAUDE.md` applies: stop, file it in `nwwatson/cumulus`, do not
work around it.

## Files to Touch

All paths but the last two are in the prose-swift worktree,
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-453`.

App:

- `app/models/Viewer.swift` — **new.** `struct Viewer: Sendable` with
  `isStaff: Bool`, `subscriber: Subscriber?`, `isPaidMember: Bool`, and
  `static let anonymous` (not staff, no subscriber, not paid). Doc comment:
  who is reading, built once per request; Rails analogue `current_user` and
  `current_subscriber` as `can_view_post?` reads them; `isPaidMember` is
  false for everyone until #459, marked `TODO(M5)`.
- `app/models/Post+Accessible.swift` — **new.** `extension Post { func
  isViewable(by viewer: Viewer) -> Bool }`: public true; staff true;
  members-only needs a subscriber that is confirmed and not unsubscribed;
  paid-only needs a subscriber and `isPaidMember`. Also `func
  searchableText(for viewer: Viewer) -> String`: `bodyPlain` when viewable,
  else `teaser`. Doc comments name `post/accessible.rb` and
  `membership_access.rb` and state the two fail-closed differences.
- `app/models/Post.swift` — `Visibility` gains `CaseIterable`. No other
  change.
- `app/models/Post+View.swift` — `extension Post.Visibility { var label:
  String }`: "Public", "Members only", "Paid members only" (Rails
  `admin.posts.settings_fields.visibility_*`, `config/locales/en.yml:320-322`).
- `app/models/Current+Subscriber.swift` — add `static let viewer =
  RequestLocal<Viewer>()`, documented as set by `ResumeIdentity` on every
  public HTML request and read by `PostsController` only.
- `app/filters/ResumeIdentity.swift` — set `Current.viewer.value` from the
  one `Session.resume` call it already makes: `isStaff` is "a session and its
  user were found", `subscriber` is `Current.subscriber.value`,
  `isPaidMember` is false. It must be set on every path, **before** the
  `guard let identityID else { return }`: reading an unset `RequestLocal`
  traps. Update the doc comment. No extra query.
- `app/models/Post+Draft.swift` — `Draft` gains `var visibility: Visibility`
  after `featured`; `apply(_:)` copies it. Update the doc comment's list of
  permitted fields.
- `app/views/components/admin/post_fields.html` — a `visibility` select
  directly after the Featured checkbox (where Prose has it), copying the
  status select's markup: label "Visibility", one `<option>` per
  `Post.Visibility.allCases` with `value={ rawValue }`, `selected` on the
  post's, and the help line "Control who can read this post." It is inside
  `#post_form`, so the autosave script's `FormData` sends it with no script
  change.
- `app/controllers/PostsController.swift` — two lines and one doc comment.
  Line 85: `let canView = post.isViewable(by: Current.viewer.value)`. Line
  52: pass `viewer: Current.viewer.value` to `SearchSnippets.snippets`.
  Rewrite the `show` doc comment (lines 72-74) to state the rule and name
  `can_view_post?`; add one sentence to `index`'s about gated snippets. Do
  not touch the type's doc comment (lines 5-9) or anything from the `loved`
  line down: #454 owns those.
- `app/helpers/SearchSnippets.swift` — `snippets(for:query:viewer:)`, with
  `viewer` required (no default, so no caller can forget it); it cuts from
  `post.searchableText(for: viewer)`. `snippet(of:tokens:)` is unchanged.
  Update the type's doc comment.
- `app/helpers/FeedItem.swift` — add `let content: String?`, set in
  `items(...)` to `post.bodyHTML.value` when `post.isViewable(by:
  .anonymous)`, else `nil`.
- `app/views/feeds/index.rss` — line 16 becomes an `@if let content =
  item.content { … }` around `<content:encoded>`, written like the
  `@if let categoryName` block below it so a public item's bytes do not
  change.
- `app/controllers/FeedsController.swift` — doc comment only: gated posts
  are listed without their body, and why the reader is always anonymous.
- `app/controllers/CommentsController.swift` — doc comment only, lines
  17-20: drop "Gating comments on access is TODO(M5)" and say that Prose
  does not gate them and neither does the port (#453).
- `app/views/components/paywall.html` — comment only, line 12: the upgrade
  link arrives with #459. No markup change.
- `README.md` — lines 76-83: snippets of a gated post come from its teaser
  unless the reader may view it; who sees the body. Line 189: remove
  "visibility" from "Not here yet". One sentence in the feed's description.

Tests:

- `Tests/AppTests/PostAccessibleTests.swift` — **new**, no database.
- `Tests/AppTests/PostVisibilityTests.swift` — **new** suite on its own
  database.
- `Tests/AppTests/AdminPostsVisibilityTests.swift` — **new**, an `extension
  AdminPostsTests` (as `AdminPostsOwnershipTests.swift` is).
- `Tests/AppTests/SeedsVisibilityTests.swift` — **new**, an `extension
  SeedsTests`, so `SeedsTests.swift` (which #454 edited) is not touched.
- `Tests/AppTests/AdminPostsFormTests.swift` — new cases.
- `Tests/AppTests/FeedsControllerTests.swift` — new cases; the comment at
  lines 57-58 ("Pinned, not fixed") is rewritten and one assertion added.
- `Tests/AppTests/FeedTests.swift` — new `FeedItem.content` case.
- `Tests/AppTests/SchemaTests.swift` — lines 165 and 168 pass `viewer:
  .anonymous`; new snippet cases.
- `Tests/AppTests/AdminPostsTests.swift` — `formFieldNames` (line 847) gains
  `"visibility"` after `"featured"`.
- `Tests/AppTests/AdminPostsOwnershipTests.swift` — the two hand-built field
  lists (`patchFields`, `autosave`, lines 276 and 291) gain `("visibility",
  "public")`.
- `Tests/AppTests/AdminPostsViewTests.swift` — the whole-document pins of the
  new and edit pages gain the select's lines after the Featured block (near
  lines 578 and 856).

Cumulus:

- cumulus `docs/issues/m5/README.md` — tick `- [ ] #453
  (26-port-post-visibility-and-paywall)` (line 442) with the prose-swift PR
  number.
- cumulus `docs/plans/issue-453.md` — this file, in the same cumulus PR.

## Order of Operations

0. In the prose-swift worktree: `git fetch origin && git rebase
   origin/master` (brings in #454). Confirm `../cumulus` (the main cumulus
   checkout) is on current master; it was at `22c495e` when this was
   written. Start the private Mongo and export the URL (see Test Strategy).
   Run `swift build --build-tests` once to prove the base is green.
1. Add `Viewer.swift` and `Post+Accessible.swift`; write
   `PostAccessibleTests`. Verify: `swift test --filter PostAccessibleTests`.
2. Add `Current.viewer` and set it in `ResumeIdentity`. Verify: `swift
   build`; `swift test --filter CommentsTests` and `--filter LovesTests`
   still pass (they run behind the same filter).
3. `PostsController.show` line 85 and its doc comment. Verify: `swift test
   --filter PostsControllerTests` passes unchanged. Every existing request
   there is anonymous, and an anonymous reader's answer does not change.
4. Write the page half of `PostVisibilityTests`: the matrix, the paywall
   texts, the head test, the forged and expired credentials. Verify: `swift
   test --filter PostVisibilityTests`.
5. Search: `SearchSnippets.snippets(for:query:viewer:)`, the controller's
   line 52, the two `SchemaTests` call sites, the new snippet unit tests and
   the search request tests. Verify: `--filter SchemaTests`, `--filter
   PostsControllerTests`, `--filter PostVisibilityTests`.
6. Feed: `FeedItem.content`, the template, the controller's doc comment, the
   feed tests. Verify: `swift test --filter FeedTests` and `--filter
   FeedsControllerTests`. The existing byte-for-byte test
   (`FeedsControllerTests`, "the sample export's three documents, byte for
   byte") must pass **unchanged**: it is the proof that public items did not
   move.
7. Admin: `Visibility: CaseIterable` and `label`, `Draft.visibility`,
   `apply`, the select. Then the test fallout in the same step:
   `formFieldNames`, the two ownership field lists, the two view pins. Then
   the new form and request tests. Verify: `--filter AdminPostsFormTests`,
   `--filter AdminPostsViewTests`, `--filter AdminPostsTests`, `--filter
   PostVersionsTests`, `--filter PostNotificationsTests`.
8. The leak sweep and `SeedsVisibilityTests`. Verify: `--filter
   PostVisibilityTests`, `--filter SeedsTests`.
9. Mutant check, by hand, one at a time, restoring each: (a) `isViewable`
   returns true; (b) the staff arm removed; (c) the members-only arm made
   true for any subscriber; (d) the paid-only arm made the members-only
   rule; (e) `show` line 85 put back; (f) `snippets` cutting from
   `bodyPlain` again; (g) the feed's `@if let` removed; (h) `apply` not
   copying `visibility`; (i) `ResumeIdentity` setting `isStaff: false`. Each
   must fail at least one new test. One that survives means a test is
   missing.
10. Doc comments (`CommentsController`, `paywall.html`) and `README.md`.
11. `bin/check` through the gate wrapper, with Mongo up so the suites run
    rather than skip. Open the prose-swift PR. Its body states the `bin/check`
    result, the three fail-closed differences, the search-match limit, and
    that comments and loves on gated posts stay as Prose has them (any
    identity can write to a live post).
12. After it merges: a small cumulus PR that ticks #453 in
    `docs/issues/m5/README.md` and commits this plan, after cumulus
    `bin/check`. The commit message says it serves M5. Remove the Mongo
    container.

## Test Strategy

**How prose-swift tests find Mongo.** `CUMULUS_TEST_MONGO_URL`, else
`mongodb://localhost:27017/prose_swift_test`. Each suite takes that URL and
swaps the database name for its own (`SiteTestDatabase.url(named:)`), adding
the suffix of the URL's database, so a run on `…/prose_swift_test_453` uses
`prose_swift_visibility_test_453` and cannot collide with another session.
Every Mongo suite is gated with `.enabled("MongoDB unreachable …") { await
TestDatabase.isReachable() }` and skips cleanly without it.

```
docker run -d --name mongo-453 -p 27027:27017 mongo:8 --wiredTigerCacheSizeGB 0.25
export CUMULUS_TEST_MONGO_URL=mongodb://localhost:27027/prose_swift_test_453
/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 453-check bin/check
docker rm -f mongo-453        # when done
```

The gate is prose-swift `bin/check`: `swift format lint --strict`, `swift
build --build-tests`, `swift test --skip-build`. Wrap it, and any full `swift
test`, in `run-gated.sh`. Filtered runs during development need no wrapper.
Swift Testing only; real Mongo, never a mocked driver.

### `PostAccessibleTests` (new, no database)

One parameterised case over every visibility and every viewer shape:
anonymous; a subscriber value that is unconfirmed; confirmed; confirmed and
unsubscribed; staff with no subscriber; staff with a subscriber; a confirmed
subscriber with `isPaidMember` true; `isPaidMember` true with no subscriber.
The expected table is written out in the test, not computed. Also
`searchableText(for:)`: the whole body when viewable, the teaser when not.

### `PostVisibilityTests` (new suite, real Mongo)

`@Suite(.serialized, .enabled(…))`, database
`prose_swift_visibility_test`, through
`CommentsTestDatabase.withApp(database:)`. That helper already drops users,
sessions, subscribers and comments, runs `db prepare` (the text index) and
gives a recording outbox, which a subscriber's magic link needs.
`PostsTestDatabase` is not changed.

The fixture post: published, a plain body over 300 characters ending in a
sentinel sentence, a `bodyHTML` holding the same sentinel, `showTOC` with
three entries whose text is distinctive, a tag, a category, an author with a
handle, one approved comment with distinctive text.

- **The matrix: 18 cells, one test case each**, `@Test(arguments:)` over
  three visibilities and six readers.

  | Reader | public | members-only | paid-only |
  |---|---|---|---|
  | anonymous | body | paywall | paywall |
  | subscribed, link never followed | body | paywall | paywall |
  | confirmed subscriber | body | body | paywall |
  | confirmed, then unsubscribed | body | paywall | paywall |
  | signed-in admin | body | body | body |
  | signed-in writer | body | body | body |

  How each reader is made: the unconfirmed one posts the subscribe form and
  does not follow the link (the test also expects no `subscriber_id` cookie
  was set); the confirmed one uses `SubscriberBrowser.signIn`; the
  unsubscribed one signs in, then `Subscriber.unsubscribe(_:on:)`
  (`app/models/UnsubscribeLink.swift:59`) is called, and the next answer
  must also delete the cookie; staff use `AdminBrowser.signIn(role:)` and
  then GET the public page with the same browser.

  "Body" means all of: the body sentinel, `data-controller="toc"` and a TOC
  entry's text, `post-detail__comments-section` and the comment's text, the
  tags footer, and no `<div class="paywall">`. "Paywall" means the teaser
  paragraph and `<div class="paywall">`, and none of the body sentinel, the
  TOC marker, a TOC entry's text, the comment's text or the comments
  section. Both directions are asserted in every cell, so a cell cannot pass
  by rendering both or neither.
- **The paywall's words.** Members-only: "Subscribe to read" linking to `/`.
  Paid-only: no `paywall__cta` at all. For an anonymous reader and for a
  confirmed subscriber on the paid post.
- **Forged and stale credentials see the paywall.** A raw, unsigned
  `subscriber_id=<a confirmed subscriber's id>` cookie; a `session_token`
  whose session has expired; a session whose user was deleted. Each on a
  members-only post.
- **The `<head>`.** For each gated visibility, anonymous reader, a post with
  no meta description and no subtitle: the text up to `</head>` does not
  contain the sentinel, and the meta description, `og:description`,
  `twitter:description` and the JSON-LD `description` are the first 155
  characters of the plain body.
- **Search.** A gated post with a unique token only past character 300, and
  a public post with the same token. `/?q=<token>` as an anonymous reader:
  both cards are listed; the public card marks the token; the gated card's
  excerpt has no `<mark>`, does not contain the token or the sentinel, and
  starts with the body's first words. Repeated for members-only and
  paid-only. Then the same query as a confirmed subscriber (members-only
  card marked, paid-only card not) and as an admin (both marked). A token
  inside the teaser of a gated post is marked for an anonymous reader. The
  Turbo Frame answer (`Turbo-Frame: posts_page_1`) for the same query does
  not contain the sentinel.
- **The leak sweep.** One gated, featured post with a category, a tag and an
  author handle. As an anonymous reader, every one of `/`, `/posts`,
  `/?q=<a sentinel word>`, `/posts/<slug>`, `/categories/<slug>`,
  `/tags/<slug>`, `/authors`, `/authors/<handle>`, `/feed`, `/feed.xml`,
  `/sitemap`, `/sitemap.xml` answers 200 without the sentinel. Run for
  members-only and paid-only. A positive control runs the same sweep for a
  public post and requires the sentinel on the page, in the feed and in the
  search result, so the sweep can fail.
- **The feed is never personalised.** `/feed.xml` fetched with an admin's
  cookies and with a confirmed subscriber's cookies is byte-identical to the
  anonymous answer, and no gated body is in it.

### `FeedsControllerTests` and `FeedTests`

- New: three live posts, one per visibility, each with a description, a
  category and a tag. Each gated `<item>` has `<title>`, `<description>`,
  `<link>`, `<guid>`, `<pubDate>`, `<dc:creator>` and both `<category>`
  elements and no `<content:encoded>`; the public item has its
  `content:encoded` as before; the count of `<content:encoded>` equals the
  number of public posts; the body sentinel is absent; `XML.wellFormed`
  holds; `/feed` and `/feed.xml` agree.
- New: the sitemap lists a members-only and a paid-only post's URL (hiding
  them is out of scope) and contains no body text.
- Changed, not a regression: the first test's comment at lines 57-58 says
  the members-only post is in the feed "pinned, not fixed". It is still
  listed, so every existing assertion holds. The comment is rewritten and
  one assertion added: that item has no `content:encoded`.
- Unchanged and load-bearing: the byte-for-byte sample-export test. The
  export's two gated posts are a future scheduled post and a draft, so
  neither is in the feed.
- `FeedTests` (no database): `FeedItem.items` gives `content` for a public
  post and `nil` for each gated one.

### `SchemaTests` (snippet unit tests)

The two existing `snippets(for:query:)` calls gain `viewer: .anonymous`;
their posts are public, so the expectations do not move. New: a gated post
with the hit past the teaser gives an unmarked snippet from the teaser for
`.anonymous`, and the marked full-body snippet for a staff viewer.

### Admin

- `AdminPostsFormTests` (no database): the select is in `post_form` with
  three options in Prose's order and labels and the help text; for each
  visibility the edit form marks it `selected` and decodes to it. The
  round-trip is written so it can fail: decode the form of a record with
  visibility V, apply the draft to a copy whose visibility was first set to
  a different value, and expect V. (The existing round-trip tests apply the
  draft to the record it came from, which cannot catch an `apply` that skips
  a field.) `unsetFields(of:)` stays empty.
- `AdminPostsVisibilityTests` (`extension AdminPostsTests`, real Mongo):
  create with Members only stores `membersOnly`; update to Paid members only
  stores `paidOnly`; saving the edit form untouched keeps it; an autosave
  (`PATCH`, `Accept: application/json`) stores a changed visibility and
  answers 200; `visibility=secret` answers 400 and the stored post is
  unchanged, for the form post and for the autosave; a submission with no
  `visibility` answers 400 and changes nothing; a writer changes their own
  post's visibility (through `Post.editable(by:)`, #483) and gets 404 on
  another writer's.
- Changed, not regressions: `formFieldNames` gains `"visibility"` (the
  helper submits only the names it lists, so without this every existing
  create and update test would post a form no browser sends and get 400).
  The two hand-built lists in `AdminPostsOwnershipTests` gain the field for
  the same reason. The two whole-document pins in `AdminPostsViewTests` gain
  the select's lines. The hand-built lists in `AdminPostsTests` (lines 619,
  645) and `AdminPostsAutosaveTests` (line 143) are refused before the form
  is decoded (signed out, or no token), so they stay as they are.

### Seeds

`SeedsVisibilityTests` (`extension SeedsTests`, using `withSeededApp`): on
the seeded data, `DevPosts.membersOnlySentinel` is absent from `/feed.xml`,
from `/sitemap.xml`, and from `/?q=closing`, and that search lists exactly
the members-only post ("closing" appears in the seeds only in the sentinel).
The seeds themselves are not changed.

## Non-Goals

- Memberships, `paid_member?`, setting `Viewer.isPaidMember`, the
  `/memberships` upgrade link, `payments_configured?` (#458, #459).
- The REST API, MCP `get_post` and the exports (#463, #464, the export
  issue). They do not exist in prose-swift yet. Each must call
  `Post.isViewable(by:)`; this issue builds none of them.
- Gating comments or loves by visibility. Prose does not. Only the doc
  comment changes.
- Hiding gated posts from the listing, category, tag and author pages, the
  sitemap, the feed's item list, or search results. Stopping search from
  matching past the teaser is in this group.
- A new seed post (for example a paid-only one). It would move the seed
  counts that `SeedsTests`, the README and #454's `DevViews` pin.
- A visibility badge or filter in the admin post list. Prose has none.
- Porting Rails' `shared/custom_select`. The port's selects are plain
  `<select>`s; this one copies the status select.
- Changing `PostsTestDatabase`, the existing gated-page test in
  `PostsControllerTests`, or #454's `PostView.record` call and its test.
- Changing `ResumeSubscriberSession`. It already loads only confirmed, not
  unsubscribed subscribers and deletes any other cookie.
- Moving the view to a `Current.viewer` read inside templates. The
  controller decides and passes `canView` and the snippets, as today, so no
  template and no view test needs the request local.
- Any cumulus `Sources/` change.

## Risks

- **An unset `RequestLocal` traps and takes the test process with it.**
  `Current.viewer` is set only by `ResumeIdentity`, which runs on the public
  HTML group. The feed, sitemap and robots routes are outside it and must
  never read it: the feed uses `Viewer.anonymous`. Inside the filter, the
  value must be set before the early return.
- **Required `visibility` breaks hand-built submissions.** Anything that
  posts the post form without the field now gets 400. The known sites are
  listed under Files to Touch. A sibling M5 branch that adds a hand-built
  post submission will need the field after it rebases; say so in the PR.
  #463 (REST API) will decode its own body and must decide its own default.
- **#454 overlap.** Merged. The plan's two controller edits are at lines 52
  and 85 and one doc comment at 72-74; #454's are lines 8-9 and from line 95
  down. New tests go in new files. If the rebase in step 0 conflicts anyway,
  keep #454's `loaded` tuple and `PostView.record` call exactly as they are:
  a view is recorded when the paywall shows too, as Rails does.
- **Whitespace in the feed template.** Wrapping line 16 in `@if let` must
  not add or remove a byte for public items. The byte-for-byte test decides;
  do not edit its expected documents to make it pass.
- **The teaser as snippet source.** `teaser` ends in `...` when the body is
  longer than 300 characters and may cut a word. A snippet whose window
  reaches the teaser's end shows that cut word. This is the same text the
  gated page prints, so nothing new is revealed; pin the exact string in one
  test so a later change is deliberate.
- **Suite cost.** The matrix boots an app and runs `db prepare` per cell (18
  cells) plus the other cases. Expect it to be one of the slower suites. Do
  not share an app across cells to save time: cookies and subscribers would
  carry over between readers.
- **Parallel sessions.** `Current+Subscriber.swift`, `routes.swift`
  neighbours and `README.md` are edited by other M5 branches. Keep edits to
  the lines named here.

## Complexity Assessment

medium — the rule is ten lines and the paywall, teaser and gated page already
exist, so the code change is small and needs no framework work; what is large
is the test surface (18 matrix cells, four leak paths, the admin form), which
is where the time goes. The issue's `high` overstates the code but is fair
for review care, since this is access control.
