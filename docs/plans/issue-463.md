# Issue #463: Port: REST API v1 — posts (with publish, schedule, unpublish), categories, tags, site and assets, with bearer tokens, pagination headers, a 60/min rate limit and JSON errors

Planned 2026-12-17 against cumulus `origin/master` `1e478ea`, prose-swift
`origin/master` `ace1337` (worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-463`, branch
`issue-463-rest-api-v1`) and the Rails source at
`/Users/nwwatson/Projects/full-stack-vapor/prose-rails`.

**Status: one framework gap (G1) blocks the build as the issue is written.
See "Framework gaps". Everything else is plannable and is planned below.**

## Understanding

Port Prose's token-authenticated JSON API (`config/routes.rb:6-20`,
`app/controllers/api/v1/*.rb`) to prose-swift as app code on ADR 0070's
framework pieces. Eleven routes:

| Verb and path | Action | Success |
|---|---|---|
| `GET /api/v1/posts` | index (filters, pagination headers) | 200 `{"posts":[…]}` |
| `GET /api/v1/posts/:slug` | show (with `content_html`, `content_plain`) | 200 |
| `POST /api/v1/posts` | create a draft from Markdown | 201 |
| `PATCH`/`PUT /api/v1/posts/:slug` | update only the keys sent | 200 |
| `DELETE /api/v1/posts/:slug` | destroy | 204 |
| `POST /api/v1/posts/:slug/publish`, `/schedule`, `/unpublish` | status changes | 200 |
| `GET /api/v1/categories` | index with post counts | 200 |
| `GET /api/v1/tags`, `POST /api/v1/tags` | index; find or create | 200; 201 |
| `GET /api/v1/site` | site summary | 200 |
| `POST /api/v1/assets` | multipart `file` or base64 `data` + `filename` | 201 |

The code lands in **prose-swift**. The cumulus PR carries only this plan,
the ticked ledger box and `Closes #463`. No cumulus `Sources/` file changes.

### What was verified, and where the issue's text is stale

Every framework API the issue assumes exists in the shared checkout
`/Users/nwwatson/Projects/full-stack-vapor/cumulus/Sources` (branch
`m6-guides-milestone`, `36ed0fa`; its `Sources/` is identical to
`origin/master`'s):

| Assumed | Where it is | Note |
|---|---|---|
| `JSONResponse` (`.ok`, `.created`, `.status`, `.noContent`, mutable `headers`) | `CumulusCore/JSON/JSONResponse.swift:54-104` | always encodes `as: .json` |
| `WriteResponse` on every write-action parameter | `JSONResponse.swift:24`, `Routing/Member.swift:52-56`, `Routing/Resource.swift:44-54` | |
| `req.json(T.self)`, `JSONBodyError` | `CumulusCore/JSON/Request+JSON.swift:42,80` | only `application/json`, else 415 |
| `Patch<Value>` and the keyed `decode` overload | `CumulusCore/JSON/Patch.swift:24-47` | |
| `Group(errors: .json)`, `JSONErrorBody` | `CumulusCore/JSON/JSONErrors.swift:12,56` | already used in prose-swift `app/config/routes.swift:179,190-193` |
| `RateLimit(_:per:name:)` | `CumulusData/RateLimit.swift:34-45` | the period is a `Duration`: **`.seconds(60)`**, not the issue's `.minute` |
| `req.clientIP` | `CumulusCore/ClientIP/Request+ClientIP.swift:16` | |
| `.acceptingUploads(upTo:)`, JSON still collected to 1 MiB on such a route | `Routing/Resources.swift:135-167`, `Routing/UploadRoute.swift:43-63` | |
| `req.attachments.store(_:accepting:)` for an upload and for bytes | `CumulusCore/Storage/AttachmentStore.swift:147,159` | `AttachmentRefused` is a 422 in a JSON group (`AttachmentRefused.swift:35-38`) |
| `Attachment.url`, `.filename`, `.contentType`, `.byteSize` | `CumulusCore/Storage/Attachment.swift:25-47` | |
| `RoutePath.query`, `BaseURL.absolute(_:)` | `Routing/RoutePath.swift:26`, `CumulusCore/BaseURL.swift:52` | |
| `Query.count(groupedByElementOf:)` (tag counts) | `CumulusData/Query+Terminals.swift:98` | |
| `TestBrowser.jsonHeaders` | `CumulusTesting/TestBrowser.swift:142` | not needed here: the API reads no cookie |

Stale or wrong spellings in the issue body; the plan uses the right-hand
column:

| Issue says | Use |
|---|---|
| `RateLimit(60, per: .minute)` | `RateLimit(60, per: .seconds(60), name: "api")` |
| `RequireApiToken()` in `filters:` | `Group(before: RateLimit(…), RequireApiToken(), formToken: .skip, errors: .json)` |
| `Current.apiUser` | `Current.user` (ADR 0070 decision 5: the same `RequestLocal` the admin sets; `app/models/Current.swift:35`) |
| `JSONOutcome` | `JSONResponse<Body>` |
| `Post.newDraft(authorID:)` | `Post(authorID:)` (`app/models/Post+Write.swift:12`) |
| `post.apply(input, renderingMarkdownWith: .trusted, on:)` | `post.apply(_ changes: Post.Changes, on:)`, new, below |
| "the size limit is draft 10's … 413" | multipart over 10 MB is 413; a JSON (base64) body over 1 MiB is 413 (ADR 0070 decision 10) |
| ADR 0070's sample `min(max(perPage, 1), 50)` | **wrong for `per_page=0`** (gives 1). Rails and the criterion: cap at 50, then anything below 1 becomes 20 (`base_controller.rb:33-34`) |
| ADR 0075 decision 9 "swift-markdown `HTMLFormatter`" | cmark-gfm, which prose-swift already links (`Package.swift`, `app/helpers/CommentMarkdown.swift`); swift-markdown is not a dependency and its formatter has no autolink |

### Interpretations this plan is written against (flag any you disagree with)

- **I1. Every post query starts from `Post.editable(by: Current.user.value)`**
  (`app/models/Post+Editable.swift:15`): index, show, update, destroy,
  publish, schedule, unpublish, and the counts in categories, tags and
  site. The issue's "show-for-edit" is the API's one `show`. The admin's
  index and dashboard are scoped the same way
  (`AdminPostsController.swift:50`, `DashboardController.swift:17`), so a
  writer's token lists and counts only that writer's posts. For an admin
  token the answers are Prose's.
- **I2. A post is found by id or slug as Prose does** (`content_lookup.rb:7-10`):
  a 24-hex-digit segment that parses as an `ObjectID` is looked up **by id
  only**, anything else by slug. A post whose slug is 24 hex digits cannot
  be reached by slug, as an all-digit slug cannot in Prose.
- **I3. Markdown rendering** was probed against Prose's real renderer
  (Commonmarker 2.10.0 under mise Ruby 4.0.10, with
  `markdown_renderer.rb`'s exact options, 2026-12-17). Its defaults stay on
  beside the two extensions Prose names (`commonmarker/config.rb`), so the
  trusted render has: hard breaks, `table`, `tasklist`, `autolink`,
  `strikethrough`, **`tagfilter`**, `<pre lang="ruby">` for fenced code,
  emoji shortcodes and heading anchors. Raw HTML passes
  (`<img src=x onerror=…>`, `<a href="javascript:…">`, an
  `<action-text-attachment>`), but `tagfilter` turns `<script>` and
  `<iframe>` into text (`&lt;script>alert(1)&lt;/script>`). The port calls
  cmark-gfm with `CMARK_OPT_UNSAFE | CMARK_OPT_HARDBREAKS |
  CMARK_OPT_GITHUB_PRE_LANG` and the `autolink`, `strikethrough`, `table`,
  `tasklist` and `tagfilter` extensions (all five ship in swift-cmark
  0.9.0's `extensions/`). Not carried: shortcodes and heading anchors
  (cmark-gfm has neither; `CommentMarkdown.swift:11-14` records the same
  loss, and a post's anchors are derived on save anyway). So an API writer
  cannot write a YouTube iframe through Markdown, as in Prose.
- **I4. An unclosed `<action-text-attachment>` drops the rest of the body**
  (the note on #463 from the #443 review; ADR 0075 decision 2). ADR 0075
  decision 9 says an API writer may write the element, so refusing it at
  the API boundary would contradict the ADR. This plan **accepts the
  behaviour in writing**: the README's API section says so and a test pins
  it. A follow-up for CumulusView to report one removal is suggested, not
  required (see Risks).
- **I5. `content_html` is the stored body**, with attachment elements as
  stored, not expanded to figures. Nothing else that exports a body expands
  them yet (#546 is open for the feed, pages and mail).
- **I6. `schedule`'s time** is a JSON string holding an ISO 8601 date-time
  with `Z` or a numeric offset, with or without a fraction of a second.
  Anything else, a blank string included, is 422 `Invalid datetime for
  published_at`. Ruby's `Time.iso8601` also takes a zone-less and a
  date-only form; those are 422 here. A missing key is 400 through
  `req.json` ("The JSON key 'published_at' is missing.").
- **I7. Bodies are JSON only** (ADR 0070 decision 3): a form-encoded call
  is 415, where Prose accepted it. `publish` and `unpublish` read no body,
  so they need no content type.
- **I8. Assets store raster images only** (`.images`; ADR 0069, ADR 0075).
  The client's `content_type` is ignored: the type is sniffed. A file that
  is not a JPEG, PNG, GIF or WebP is 422. Prose stored any file.
- **I9. An unknown `status` filter gives an empty list.** Rails'
  `where(status: "bogus")` casts a non-numeric string to NULL for the
  integer enum column (read in ActiveModel's integer type, not run). The
  admin index ignores an unknown value instead; the API follows Prose.
- **I10. The API writes no post version.** In Prose only the admin
  controller calls `create_version_if_needed!`
  (`admin/posts_controller.rb:45`).
- **I11. JSON keys with no value are sent as `null`**, as Ruby's hash
  serializer does (`"subtitle": null`), not left out. Ids are the 24-hex
  `ObjectID` string.

## Milestone

M5 (docs/PRD.md §5), track E. The Prose need: Prose has a REST API and
prose-swift has none; `app/models/Post+Notifiable.swift:12` marks the API's
publish path `TODO(M5)`. #464 (MCP) is blocked on this issue and reuses the
model code it adds. Kept by owner decision 1 (2026-12-15).

## ADR Coverage

- **ADR 0070** (accepted): `JSONResponse`, `req.json`, `Patch`,
  `Group(errors: .json)`, bearer auth as app code (decision 5), `RateLimit`
  (decision 6), pagination as app code (decision 7), the assets route's
  limits (decision 10).
- **ADR 0081** (accepted): the spellings 0070 left open.
- **ADR 0069 / 0079 / 0082** (accepted): `.acceptingUploads`,
  `req.attachments.store`, `.images`.
- **ADR 0075** (accepted): decision 9 (raw HTML kept in API Markdown; the
  body is written through the model's `apply`, so `HTMLSanitizer.post`
  runs) and test T9, assigned to this issue.
- **ADR 0050** (accepted): `Link` URLs are built from
  `app.cumulus.baseURL`, never the request's `Host`.

**This issue adds no app-developer-facing framework API, so coverage is
complete for the port itself.** Gap G1 below would add test-support API to
CumulusTesting; that needs a short record extending ADR 0070 decision 12
(`/design-api`) in the gap's own issue, not here.

## Framework gaps

### G1 (blocking). An app's tests can neither move `RateLimit`'s clock nor clear its windows

Evidence, in `/Users/nwwatson/Projects/full-stack-vapor/cumulus/Sources`:

- `CumulusData/RateLimit.swift:49`: the clock initialiser is
  `package init(_ limit:per:name:now:)`. The only public initialiser
  (`:43`) reads `Date()`.
- `CumulusData/RateLimit.swift:136`: `package static func
  removeWindows(named:on:)`.
- `CumulusData/RateLimitWindow.swift:13`: `package struct RateLimitWindow`.
- `Sources/CumulusTesting/` has no rate-limit helper (the directory holds
  `TestBrowser`, `Outbox`, the `JobQueue` helpers, `RenderedForm`, …).
- ADR 0070 decision 6 chose this: "a `package` initializer takes `now:`
  for CumulusData's tests".

What it breaks here:

1. **Criterion 4 says "Test with an injected clock."** prose-swift cannot
   inject one. The route table holds `RateLimit(60, per: .seconds(60),
   name: "api")`, built with the public initialiser.
2. **Every API request test shares one bucket.** Vapor's in-memory tester
   gives requests no peer address, so the key is `api:unknown:<window>`
   (`RateLimit.swift:67`). The windows live in `cumulus_rate_limits`, which
   no test helper clears. The API suite sends well over 60 requests inside
   one minute, so from request 61 every test would see 429. The limit of 300
   hid this for the inbox (`Tests/AppTests/Support/InboxTestSupport.swift:17-19`:
   "none sends 300 in a minute"); 60 does not.

The only ways round it from app code are a raw driver call on the
framework's collection name (`db.mongo["cumulus_rate_limits"]`) or a
database per test. Both are workarounds, which prose-swift's CLAUDE.md
forbids ("Framework gaps are filed in cumulus, never worked around here").

**To file:** `kind:gap`, `area:testing`, `needs-adr`: "CumulusTesting: let
an app's tests clear rate-limit windows and set the limiter's clock".
CumulusTesting is in the cumulus package, so it can reach the two `package`
members; the design question is the app-facing spelling (for example a
reset on `app.cumulus` beside `JobQueue+Reset.swift`, and a clock an app
test can set). The issue should name #463 and #464 (MCP has its own limit
of 60) as consumers.

**If the owner waives the gap instead:** part 1 has a merged precedent,
`Tests/AppTests/InboxRateLimitTests.swift:34-38` ("first 429 at request
limit + 1, or later if the minute turned over, never earlier"). Part 2 has
none. The waiver would have to say which workaround is allowed. This plan
does not choose one.

### Not gaps (checked, and why)

- **Telling multipart from JSON on the assets route.**
  `Request.hasMultipartForm` is internal (`Forms/Request+Form.swift:88`),
  but `req.form` throws `FormError.unsupportedContentType` for any body that
  is neither multipart nor URL-encoded (`:66-70`), so the action tries the
  form and falls back to `req.json`. Public API only.
- **The base64 413.** `UploadBody.reading` collects a non-multipart body
  with `min(1 MiB, limit)` (`Routing/UploadRoute.swift:51-54`), and the JSON
  group wraps it, so it answers a JSON 413. Vapor's `collect(max:)` checks
  only a streamed body (`Request+Body.swift:41-52`), so **the in-memory
  tester never shows it**: that test runs on a real socket
  (`app.testing(method: .running(port: 0))`). The multipart 413 is a
  `Content-Length` check (`UploadRoute.swift:48-50`) and shows in the
  in-memory tester, as `AdminPostsFeaturedImageTests.swift:216-231` relies on.
- **`lastUsedIP`.** `req.clientIP` is `nil` in the in-memory tester (no
  peer); a real socket gives loopback. Same remedy.
- **`null` keys.** App-side `encode(to:)`.

## Files to Touch

All paths are in **prose-swift** (`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-463`)
unless marked cumulus. New files are marked (new).

App:

- `app/config/api_routes.swift` (new) — `Routes.apiV1 = Namespace("api/v1")`,
  `apiPosts`, the three `Member` routes, `apiCategories`, `apiTags`,
  `apiSite` (`Resource("site", in: apiV1, show:)`), `apiAssets`
  (`Resources(in: apiV1, create:).acceptingUploads(upTo: "10mb")`), and
  `static var api: some RouteContent`, the one group. A file of its own, as
  every route family has (`app/config/admin_*_routes.swift`).
- `app/config/routes.swift` — one line, `api`, in `Routes.body` after the
  ActivityPub inbox group (line 195) and before `Get("up", …)`, with a
  comment: no session is resumed and no form token started; cookies are
  never credentials here.
- `app/filters/RequireApiToken.swift` (new) — Rails
  `Api::TokenAuthenticatable`. Reads `req.headers.bearerAuthorization`,
  calls `ApiToken.authenticate(raw:on:)` (`app/models/ApiToken.swift:115`),
  loads the `User`, calls `touchUsage(ip: req.clientIP, on:)`
  (`ApiToken.swift:137`), sets `Current.user`. Throws `Abort(.unauthorized,
  reason:)` with Prose's two messages.
- `app/controllers/api/ApiV1.swift` (new) — `enum ApiV1 {}` and
  `ApiV1.findPost(_:for:on:)`, the one lookup (I1, I2).
- `app/controllers/api/ApiPostsController.swift` (new) —
  `ApiV1.PostsController`: the eight actions and the pagination headers.
- `app/controllers/api/ApiCategoriesController.swift` (new) — index.
- `app/controllers/api/ApiTagsController.swift` (new) — index, create.
- `app/controllers/api/ApiSiteController.swift` (new) — show.
- `app/controllers/api/ApiAssetsController.swift` (new) — create.
- `app/helpers/PostJSON.swift` (new) — `PostJSON` (`Mcp::PostSerializer`'s
  shape, `post_serializer.rb:4-26`), `PostList`, and the loader that reads
  authors, categories and tags for a page of posts in three queries. Plain
  `Codable`, `CodingKeys` in snake case, a hand-written `encode(to:)` so nil
  is `null` (I11). Named for both the API and MCP (#464).
- `app/helpers/PostMarkdown.swift` (new) — `PostMarkdown.html(_:)`, Prose's
  `Mcp::MarkdownConverter.to_html` (I3). Beside `CommentMarkdown.swift`,
  whose parser set-up it mirrors; the doc comment lists the probed
  differences.
- `app/models/Post+Changes.swift` (new) — `Post.Changes` (a `Decodable`
  body of `Patch` fields: `title`, `subtitle`, `slug`, `meta_description`,
  `featured`, `content`, `category`, `tags`; Prose's `post_params`,
  `posts_controller.rb:94-96`), `mutating func apply(_ changes: Changes, on
  db:)`, `mutating func setTags(named:on:)`, and `Post.UnknownCategory`.
  This is **the** API and MCP path to a stored body: `apply` sets `bodyHTML
  = HTMLSanitizer.post.sanitize(PostMarkdown.html(content))`.
- `app/models/Post+Write.swift` — add `schedule(at:on:)` and
  `revertToDraft(on:)` beside `publish(on:)` (line 87). Rails `schedule!`
  and `revert_to_draft!` (`concerns/publishable.rb:22-28`).
- `app/models/Tag.swift` — add `Tag.findOrCreate(named:on:)` (Rails
  `Tag.find_or_create_by!(name:)`), used by tag create and `setTags`.
- `app/models/Category.swift` — add `Category.named(orSlugged:on:)` and the
  same on `Tag` (Rails `find_category`, `find_tag`:
  name first, then slug; `content_lookup.rb:12-18`).
- `app/models/Post+Notifiable.swift` — replace line 12's `TODO(M5)`
  sentence: the API's publish is now a caller; MCP's stays `TODO(#464)`.
- `app/models/Post+Webhookable.swift` — the same correction at lines 13-14.
- `app/models/Post+Sanitizer.swift` — the comment at lines 11-13 names the
  second caller (`apply(_ changes:)`).
- `README.md` — a new `## API` section after `## Admin`: routes, the
  bearer header, the two 401 bodies, the rate limit and its shared counter,
  pagination headers, the JSON-only bodies, the asset limits, and the
  divergences I2-I8.

Tests:

- `Tests/AppTests/Support/ApiTestSupport.swift` (new) — the suite's
  database (`prose_swift_api_v1_test`), `withApp`, token and user makers,
  `request(...)` returning status, headers and body.
- `Tests/AppTests/ApiV1Tests.swift` (new) — the suite declaration plus
  auth and error cases.
- `Tests/AppTests/ApiV1PostsTests.swift`, `ApiV1PublishingTests.swift`,
  `ApiV1OwnershipTests.swift`, `ApiV1TaxonomyTests.swift`,
  `ApiV1AssetsTests.swift` (new) — `extension ApiV1Tests`, the way
  `AdminPostsOwnershipTests.swift:19` extends `AdminPostsTests`: one
  serialized suite, one database.
- `Tests/AppTests/ApiV1RateLimitTests.swift` (new) — its own suite and
  database (`prose_swift_api_rate_limit_test`).
- `Tests/AppTests/PostMarkdownTests.swift` (new) — no database: the
  renderer and T9.
- `Tests/AppTests/AdminPostsTests.swift` — the exact list in
  `onlyThePostsRoutesWrite` (lines 783-829) gains the API's nine write
  rows after `"POST /activitypub/inbox"`.
- `Tests/AppTests/AdminPostsFeaturedImageTests.swift` — the exact list in
  `routeTableShowsTheUploadLimit` (lines 397-412) gains `"POST
  /api/v1/assets"`; the test's title says so.

cumulus (this repository):

- `docs/plans/issue-463.md` — this plan.
- `docs/issues/m5/README.md` — tick line 496 (`#463 (36-port-rest-api-v1)`)
  with the prose-swift PR, and add a box for G1's issue and any follow-up
  filed.

Not touched: `Package.swift` (cmark-gfm and CumulusTesting are already
there), `app/config/configure.swift`, `app/config/importmap.swift` (no
script is added, so the importmap pins in `AppTests.swift:92` do not move),
the seeds (no model is added, so `SeedsTests`' `seeded:` lines, `bin/demo-m1`
and `ModelDeclarationTests` do not move), the sidebar.

## Order of Operations

0. **Prerequisites.** G1 is filed and either fixed in the shared `../cumulus`
   checkout or waived in writing. Fast-forward the prose-swift worktree to
   `origin/master`. If cumulus #563's prose-swift change has landed, read
   its suite trait and pin test first (see Test Strategy). Run everything
   with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27050/prose_swift_test`
   (this session's private Mongo); heavy runs go through
   `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh`.
1. **`PostMarkdown`** and `PostMarkdownTests` (no database). Verify: the
   probed shapes in I3, and T9 through `HTMLSanitizer.post`.
2. **Model code.** `Post.Changes`, `apply(_:on:)`, `setTags(named:on:)`,
   `schedule(at:on:)`, `revertToDraft(on:)`, `Tag.findOrCreate`, the
   name-or-slug finders. Rules, from the Rails source:
   - `apply` writes only `.set` fields. `title`, `subtitle`,
     `meta_description`, `featured`, `slug` (a `null` or blank slug is `""`,
     which `beforeValidation` refills from the title).
   - `content`: `.set(nil)` or `""` stores an empty body; otherwise
     Markdown → `PostMarkdown.html` → `HTMLSanitizer.post.sanitize`.
   - `category`: `.set(nil)` or blank clears; a name or slug that finds
     nothing throws `UnknownCategory`, an `AbortError` with 422 and
     `Category not found: <value>`.
   - `setTags`: trim each name, drop blanks, `findOrCreate` each in order,
     drop repeats, then write `tagIDs` with
     `Post.where(\.id == id).updateAll(.set(\.tagIDs, to: ids), on:)` and
     set the local copy. It runs **after** the post's `create` or `save`,
     as Rails assigns `post.tags` after `save!` (`posts_controller.rb:38-39,
     52-53`): a post refused by validation creates no tag, and the tags
     write is not a second full save.
   - `schedule(at:)`: `status = .scheduled`, `publishedAt = time`, `save`.
     The existing future rule (`Post+Write.swift:42-46`) answers a past time
     with `ValidationFailed` ("Published at must be in the future").
   - `revertToDraft`: `status = .draft`, `publishedAt = nil`, `save`.
3. **`RequireApiToken`, `ApiV1`, `PostJSON`.** No route yet; builds.
4. **Routes and the posts controller**, then categories, tags, site,
   assets. One group:

   ```swift
   Group(
       before: RateLimit(60, per: .seconds(60), name: "api"), RequireApiToken(),
       formToken: .skip, errors: .json
   ) { apiPosts; publishApiPost; scheduleApiPost; unpublishApiPost
       apiCategories; apiTags; apiSite; apiAssets }
   ```

   Per action:
   - **index**: start from `Post.editable(by:)`; `status` (I9); `category`
     and `tag` by name or slug, an unknown one answering `{"posts":[]}` with
     `X-Total-Count: 0` (use `Post.where(.in(\.id, []))` or return early,
     whichever keeps one code path for the headers); `search` through
     `.text(_:)` when not blank; `sort(\.createdAt, .descending)`.
     Pagination: `per_page` = the integer or 20, capped at 50, then below 1
     becomes 20; `page` = at least 1; `count`, then `skip`/`limit`.
     `X-Total-Count`; `Link` with `rel="next"` when `page * perPage <
     total` and `rel="prev"` when `page > 1`, joined by `, `, each
     `baseURL.absolute(Routes.apiPosts.path().query([...]))` keeping
     `status`, `category`, `tag`, `search` and writing the computed `page`
     and `per_page`. No `Link` header when there is neither.
   - **show**: `findPost`, `PostJSON(includeContent: true)`.
   - **create**: `Post(authorID: Current.user.value.identityID)`,
     `mailingListIDs = Post.defaultMailingListIDs(on:)`
     (`Post+Notifiable.swift:56`; Rails' `after_initialize` runs for the
     API's `Post.new` too), `apply`, `create`, `setTags` when `tags` was
     sent, 201. The status is always draft, so nothing is mailed or
     dispatched.
   - **update**: `findPost`, `previous = post.status`, `apply`, `save`
     (always), `setTags` when `tags` was sent, then
     `emitWebhooks(from: previous, autosave: false, …)`
     (`Post+Webhookable.swift:45`), which sends `post.updated` for a
     published post. No version (I10).
   - **destroy**: `findPost`, `destroy(on:purging: req.attachments)`
     (`Post+Destroy.swift:42`), `emitDeletedWebhook`, `.noContent`.
   - **publish / schedule / unpublish**: `findPost`, `previous`, the model
     method, then `notifySubscribersIfNewlyPublished(from: previous, on:,
     queue: req.queue)` (`Post+Notifiable.swift:30`) and `emitWebhooks`, in
     that order, as the admin's update does
     (`AdminPostsController.swift:139-147`).
   - **categories**: `Category.ordered`, counts from
     `Post.editable(by:).count(groupedBy: \.categoryID, on:)`; keys `id`,
     `name`, `slug`, `description`, `position`, `post_count`.
   - **tags index**: by name; counts from `count(groupedByElementOf:
     \.tagIDs, on:)`. **create**: `Tag.findOrCreate(named: trimmed)`, 201
     with `{id, name, slug}` whether found or created, as Prose. A blank
     name throws `ValidationFailed<Tag>`, which the group answers 422.
   - **site**: `SiteSetting`'s `name` and `description` as `site_name` and
     `site_description`; `categories` and `tags` with `name`, `slug`,
     `post_count`; `post_counts` `{total, published, draft, scheduled}`
     from one `count(groupedBy: \.status)`.
   - **assets**: try `req.form(AssetForm.self)` (`file: UploadedFile?`,
     `data`, `filename`); on `FormError.unsupportedContentType` read
     `req.json(AssetData.self)` (all optional, so `{}` is not a 400). A
     `file` is stored with `store(_:accepting: .images)`. Else `data` and
     `filename`, both not blank: strip ASCII whitespace from `data`, decode
     strictly; a failure or zero bytes is `Abort(.unprocessableEntity,
     reason: "Invalid base64 in data")`; store the bytes. Neither: 422
     `Provide either a multipart 'file' or 'filename'/'data' (base64)`. 201
     `{url, filename, content_type, byte_size}`; `url` is
     `attachment.url.description`, a path, as Prose's `only_path: true`.

   **No `async let` anywhere.** Swift 6.2 on Linux crashes ("freed pointer
   was not the last allocation") when an early return precedes several
   `async let`s; every action here has early throws. Use sequential
   `await`s. Keep the body types internal, never `private` or
   `fileprivate`: Swift 6.2.4 hangs compiling an action over a file-private
   type passed to an `any` route parameter.
5. **Request tests**, then the two exact-list pins.
6. **Docs:** the README section and the three corrected comments.
7. **Gate:** `bin/check` in prose-swift with Mongo up, result in the PR
   body. Then the cumulus PR: this plan, the ledger tick, `Closes #463`.

## Test Strategy

Swift Testing, prose-swift `AppTests`, a real MongoDB
(`CUMULUS_TEST_MONGO_URL`), no mocked driver. Suites carry
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }` and skip cleanly without Mongo.

**cumulus #563 (pending in prose-swift):** if it has landed by build time,
its helpers empty collections instead of dropping them, and a pin test
requires every new Mongo suite to adopt its suite trait. `ApiV1Tests` and
`ApiV1RateLimitTests` must adopt that trait and `ApiTestSupport.withApp`
must follow the new helper shape; check the pin test's list before writing
the suites. If it has not landed, follow `AdminPostsTestDatabase.withApp`
(`Tests/AppTests/Support/AdminPostsTestDatabase.swift:23-50`): drop the
collections, `configureServices`, `configureTemporaryRoot(variants:)`,
in-process `App db prepare` (the text index `search` needs, the unique
indexes), store the fixture site.

Requests go through Vapor's tester with
`headers.bearerAuthorization = BearerAuthorization(token: raw)` and
`content.encode(_, as: .json)`; answers decode `PostJSON`, `JSONErrorBody`
or a test-local `Decodable`. Raw tokens come from
`ApiToken.generate(for:name:on:)`. Users come from
`AdminBrowser.makeUser(…, role:)`.

`ApiV1Tests` (`.serialized`, database `prose_swift_api_v1_test`), by file:

- **Auth and errors** (`ApiV1Tests.swift`)
  - `bearerAuthCases`: no header, `Basic …`, `Bearer` with no token, a
    token in `?access_token=` → 401 `Missing or invalid Authorization
    header`; unknown and revoked tokens → 401 `Invalid API token`. Each
    body equals `JSONErrorBody`, content type JSON.
  - `sessionCookieAloneIs401`: sign in with `AdminBrowser.signIn`, send its
    cookies (`AdminBrowser.cookiesOnly`) and no bearer to a GET and to a
    POST → 401, and the POST created nothing.
  - `revokedTokenWritesNothing`: a create with a revoked token leaves
    `Post.count` unchanged.
  - `successRecordsUsage`: on a real socket
    (`app.testing(method: .running(port: 0))`, as
    `PostViewsTests.swift:238`), `lastUsedAt` is set and `lastUsedIP ==
    "127.0.0.1"`; a 401 leaves both nil.
  - `errorsAreJSON`: 404 (`GET posts/nope` → `{"error":"Post not found"}`),
    422 (create with no title → `Title can't be blank`, plus the slug
    messages exactly as the first run prints them), 400 (schedule with no
    `published_at`; malformed JSON), 415 (a form-encoded create). Each with
    `Accept: text/html` too: still JSON.
- **Posts** (`ApiV1PostsTests.swift`), one test per action:
  - `indexShape`: every `PostSerializer` key, `null` for nil, ISO 8601
    dates, `author`, `category`, `tags` names; no `content_html`.
  - `indexFilters`: `status`; `category` by name and by slug; `tag` by name
    and by slug; unknown category, unknown tag and unknown status → `[]`
    with `X-Total-Count: 0`; `search`; newest first.
  - `pagination`: 55 inserted posts. Defaults (20, `X-Total-Count: 55`,
    `next` only); `per_page=100` → 50; `per_page=0`, `-3` and `abc` → 20;
    `page=0` → page 1; page 2 has `next` and `prev`; the last page has
    `prev` only; one page has no `Link`. Parse each link: it starts with
    `http://prose.test/api/v1/posts?` (the configured origin, with a
    different `Host` header sent), and its query items, compared as a set,
    keep `status` and `search` and carry the computed `page` and
    `per_page`. Do not pin parameter order.
  - `showById` and `showBySlug`, with `content_html` and `content_plain`.
  - `create`: 201; draft; `authorID` is the token user's identity; default
    mailing lists; Markdown rendered; `category` by name; unknown category
    422 `Category not found: nope` and no post stored; `tags` found or
    created in order; a refused post creates no tag.
  - `createSanitizes` (criterion 8): `<script>`, `onerror=`, a
    `javascript:` link and `data-turbo-method` in `content` → the stored
    `bodyHTML` holds none of them.
  - `update`: only the sent keys change; `subtitle: null` clears;
    `category: ""` and `null` clear; `tags: []` clears; `content` replaces
    the body; an empty object still saves (`updatedAt` moves); PUT works; a
    published post's update enqueues one `post.updated` delivery when a
    webhook subscribes (reuse `WebhooksTestDatabase`'s receiver helpers if
    they fit, else assert on `WebhookDelivery`).
  - `destroy`: 204, empty body, the post and its versions gone.
  - `unclosedAttachmentDropsTheRest` (I4): pins the accepted behaviour.
- **Publishing** (`ApiV1PublishingTests.swift`)
  - `publish`: sets `publishedAt` when nil and keeps a set one; enqueues
    exactly one `SendPostNotificationsJob`
    (`app.cumulus.queue.enqueued(SendPostNotificationsJob.self)`, as
    `PostNotificationsTests.swift:94-106`); a second publish, and an
    unpublish then publish, enqueue nothing more.
  - `schedule`: a future time → `scheduled`; fraction and offset forms
    parse; `"tomorrow"`, `""` and a zone-less time → 422 `Invalid datetime
    for published_at`; a past time → 422 `Published at must be in the
    future`; a number → 400.
  - `unpublish`: `draft`, `publishedAt` nil.
- **Ownership** (`ApiV1OwnershipTests.swift`): a writer's token on another
  writer's post is 404 for show, update, delete, publish, schedule and
  unpublish, by slug and by id, and changes nothing; the same six on the
  writer's own post succeed; index lists only the writer's posts; an admin
  token does all six on anyone's post. One mutant check for "not a copy":
  the tests fail if `findPost` is changed to `Post.where()`.
- **Taxonomy** (`ApiV1TaxonomyTests.swift`): categories in position order
  with counts; tags by name with counts; tag create 201 for a new name and
  201 with the same id for an existing one, trimmed; blank name 422; site's
  shape and counts, for an admin and for a writer (I1).
- **Assets** (`ApiV1AssetsTests.swift`): multipart `file` (bytes from
  `Tests/AppTests/Support/TestImages.swift`) → 201, the four keys, and `GET
  <url>` is 200; base64 → 201; base64 wrapped with newlines → 201; `{}` and
  `data` without `filename` → 422 with Prose's message; `"!!!"` → 422;
  a text file → 422; multipart over 10 MB → 413 (in-memory); a JSON body
  over 1 MiB → 413 **on a real socket**; nothing is left under the storage
  root after each refusal.

`ApiV1RateLimitTests` (own database, `.serialized`), **after G1**: with the
clock fixed, 30 requests without a token (401) and 30 with one (200), then
request 61 with a token → 429 with `Retry-After` and a JSON body, request
62 without one → 429, a different API route → 429 (one counter for the
whole API), a non-API route unaffected; move the clock one minute → 200.
The other API suite clears the windows in `withApp`. Neither part is
written until G1 is settled.

`PostMarkdownTests` (no database): hard breaks, table, task list,
strikethrough, autolink, `<pre lang>`, `<script>` and `<iframe>` escaped by
tagfilter, blank → `""`. **T9** (ADR 0075): the three Markdown inputs
through `PostMarkdown.html` and `HTMLSanitizer.post` come out inert: no
`onerror`, no `data-turbo-method`, no `iframe`. Assert properties and pin
the exact output from the first run.

Existing tests that change, and why none is a regression:

- `AdminPostsTests.onlyThePostsRoutesWrite`: an exact list of every write
  route. Nine rows are added (confirm the order from the first run):
  `POST /api/v1/posts`, `PATCH`, `PUT` and `DELETE /api/v1/posts/:slug`,
  the three member POSTs, `POST /api/v1/tags`, `POST /api/v1/assets`. The
  test exists to make a new write route a deliberate edit.
- `AdminPostsFeaturedImageTests.routeTableShowsTheUploadLimit`: gains
  `POST /api/v1/assets`, a tenth upload route at the same 10 MB.

No golden changes (no template is added). No generator changes.

## Non-Goals

- Any change under cumulus `Sources/`. G1 is fixed in its own issue.
- `app.cumulus.trustedProxies` / `TRUSTED_PROXIES` in `configure.swift`:
  #477 (the deploy) owns it.
- Replacing `app/helpers/ClientIP.swift` with `req.clientIP` for post views
  (its `TODO(#439)`): another consumer, another issue.
- Post federation from the API's writes (Rails `Post::Federatable`): #474
  adds its calls at every write site, these included.
- Post versions from the API (I10), expanding attachments in
  `content_html` (I5, #546), `visibility`, `status`, `published_at`,
  `show_toc` or mailing lists in the API's body: Prose's `post_params`
  permits none of them.
- Moving `Admin.TagsController.create`
  (`app/controllers/admin/AdminTagsController.swift:43-56`) onto
  `Tag.findOrCreate`: it answers a different error shape and works.
- An index on `Post.tagIDs`, a framework pagination helper (ADR 0070
  decision 7), a shared "API base controller" protocol.
- CORS, OpenAPI, API versions beyond v1, pages, newsletters or subscribers
  in the API, paywall checks (the issue's Out of scope).
- MCP (#464). It reuses `Post.Changes`, `PostJSON`, `PostMarkdown`,
  `RequireApiToken` and `ApiV1.findPost`; do not build its endpoint here.
- An admin UI link or sidebar entry for the API.

## Risks

- **G1** stops the build until it is settled.
- **Upload bodies are read before the filters** (`Routing/Resources.swift:135-163`):
  an unauthenticated client can make the server spool up to 10 MB per
  request to `POST /api/v1/assets`, and a body over the limit is a 413
  before `RateLimit` counts it. ADR 0069 decision 4 accepts this. Say so in
  the README section.
- **Behind a proxy with no `TRUSTED_PROXIES`** every client shares one
  bucket and `lastUsedIP` is the proxy's address, until #477.
- **The hidden `_method` POST** at `POST /api/v1/posts/:slug` exists
  (`Resources` without `acceptingBody`). It still needs a bearer token; a
  form body there reaches `update`, whose `req.json` answers 415.
- **A 404 for a path no route matches** (`/api/v1/nope`) and Vapor's 413 on
  the non-upload routes stay outside the JSON group (ADR 0070 decision 4),
  so they answer by `Accept`. The criterion's 404 is the thrown one.
- **Stale full save.** `update`, `publish`, `schedule` and `unpublish` save
  the whole document read at the start of the request, as the admin does.
  `readonlyFields` (`Post.swift:77-79`) protects the mail claim, the love
  count and the featured image; `setTags`' targeted write protects tags
  from the reverse race.
- **I4** silently loses content for a malformed body. Suggested follow-up
  (not required): a CumulusView issue so `removals(in:)` reports the
  skipped content, then the API could answer 422.
- **Linux.** prose-swift builds on Swift 6.2 Linux; the two compiler traps
  in step 4 are the known ones. Probe the app build in a `swift:6.2-noble`
  container before the PR if time allows; state in the PR body if not run.
- **Parallel sessions** edit `app/config/routes.swift` and the two exact
  lists; expect a rebase conflict on those lines only.
- **Ruby facts not run:** I9 (enum `where` with an unknown label) and the
  zone-less `Time.iso8601` forms in I6 were read, not executed.

## Complexity Assessment

**high** — eleven routes in six controllers, new model write paths shared
with #464, a Markdown renderer matched to probed Rails behaviour, about
thirty request tests against real Mongo with two that need a real socket,
two exact-list pins, and a framework gap in rate-limit test support that
must be settled first. The label `complexity:high` is right.
