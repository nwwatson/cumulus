# Issue #452: Port: X and YouTube paste embeds — oEmbed lookup, stored embeds, and inserting them into a post body

Planned 2026-12-17 against cumulus `origin/master` `bfdce6d` (this plan's
branch `automated/issue-452-embeds-a56d42` was cut at `0b64cac`; nothing
under `Sources/` differs for this work), prose-swift `origin/master`
`85ae266` (#466 merged) and the Rails source at
`/Users/nwwatson/Projects/full-stack-vapor/prose-rails` (`master`,
`c176ff7`). Nothing was built. Two things were **probed** with `curl` on
2026-12-17 and are marked so below: the two providers' oEmbed endpoints.
Everything else was read from source and is cited.

## Where the work happens

- **The port** is written in a new prose-swift worktree
  `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-452`, cut from
  prose-swift `origin/master` (`85ae266` or later). Do not touch the plain
  `prose-swift` checkout (it sits on another branch). The worktree builds
  against the shared cumulus checkout `../cumulus`, which the coordinator
  keeps on `master`; the implementer never moves it.
- **The cumulus side** is this plan and one ledger tick. Nothing changes
  under cumulus `Sources/` or `Tests/`.
- Paths below starting `app/`, `Tests/`, `bin/` or `README.md` are in the
  prose-swift worktree. Paths starting `Sources/` or `docs/` are in cumulus.
  Rails paths are relative to `prose-rails/`.

## Understanding

An author pastes an X (Twitter) or YouTube link into the post editor. The
editor asks the server, the server looks the link up through the provider's
oEmbed endpoint, stores one record per link, and answers the embed's HTML.
The editor inserts that HTML where the cursor is. On the public page the
YouTube iframe plays and the tweet is drawn by X's widget script.

Until #255 (Lexxy) the editor is a `<textarea name="bodyHTML">`, so the
answer is `{html}` and the HTML itself goes into the body. Both shapes
already survive `HTMLSanitizer.post` on save.

### What Prose does (read from source, not from the issue's summary)

- **Routes.** `resources :x_posts, only: [:create]` and
  `resources :youtube_videos, only: [:create]` inside `namespace :admin`
  (`config/routes.rb:106-107`): `POST /admin/x_posts`,
  `POST /admin/youtube_videos`.
- **Who.** `Admin::BaseController` has only
  `before_action :require_authentication`
  (`app/controllers/admin/base_controller.rb:5`). Writers may use both.
  There is no `require_admin`.
- **Controllers.** `app/controllers/admin/x_posts_controller.rb:3-14` and
  `app/controllers/admin/youtube_videos_controller.rb:3-14`: 200
  `{sgid, html}` when the record is persisted, else 422 `{error}` with
  "Could not process X post URL" or "Could not process YouTube URL".
- **Lookup.** `app/models/concerns/oembed_attachable.rb:9-17`: normalize,
  return `nil` unless valid, then `find_or_create_by(url:)`; the block
  (new record only) sets the URL-derived fields and applies the oEmbed
  answer. A race is not handled: the second insert raises
  `RecordNotUnique` (a 500).
- **X** (`app/models/x_post.rb`): `normalize_url` is
  `url.gsub("twitter.com", "x.com").split("?").first` (`:6-8`). It does
  not trim, and the replace is over the whole string. Valid means
  `present?` (`oembed_attachable.rb:20-22`), so *any* non-blank string is
  stored. Endpoint
  `https://publish.twitter.com/oembed?url=<CGI.escape>&omit_script=true`
  (`:10-12`). Stores `embed_html`, `author_name`, and `author_username`
  as the last `/` part of `author_url` (`:14-18`).
- **YouTube** (`app/models/youtube_video.rb`): `strip`, `URI.parse`, then
  the id (`:27-41`): host lowercased with one leading `www.` removed;
  `youtube.com` or `m.youtube.com` with path exactly `/watch` gives the
  `v` parameter (form-decoded, last one wins); a path starting `/embed/`
  gives `path.split("/")[2]`; `youtu.be` gives everything after the first
  `/`. The scheme is never checked. Canonical URL
  `https://www.youtube.com/watch?v=<id>` (`:11`). Invalid when the id is
  blank (`:16-18`). Endpoint
  `https://www.youtube.com/oembed?url=<CGI.escape>&format=json` (`:45-47`).
  Stores `video_id`, `title`, `author_name`, `thumbnail_url`.
- **Fetch** (`app/services/oembed_fetcher.rb`): `Net::HTTP` GET, no
  redirect following, no status check, `JSON.parse(body)`; any error is
  logged and becomes `{}` (`:19-22`). The certificate store's flags are
  reset to 0 (`:16`), which the ledger lists as a defect.
- **Partials.** `app/views/x_posts/_x_post.html.erb:1-9`:
  `<div class="x-post-embed" data-controller="x-post-widget">` holding the
  stored HTML through `sanitize` (`blockquote a p br`; `href class cite
  data-conversation`), or `<blockquote><a href=url>url</a></blockquote>`
  when it is blank. `app/views/youtube_videos/_youtube_video.html.erb:1-10`:
  `div.youtube-video-embed > div.youtube-video-wrapper > iframe` with
  `src="https://www.youtube.com/embed/<id>"`, `title` (the stored title or
  "YouTube video"), the fixed `allow` list, `allowfullscreen`,
  `loading="lazy"`.
- **Client.** `app/javascript/controllers/paste_embed_controller.js`: a
  capture-phase `paste` listener on the wrapper (`:13-16`); the trimmed
  `text/plain` is tested against two patterns (`:5-8`); on a match the
  paste is cancelled (`:32-33`), `{url}` is POSTed (`:38`) and the answer
  is inserted (`:39`). On failure it logs to the console and inserts
  nothing (`:40`). Only the post form wires it
  (`app/views/admin/posts/_form.html.erb:19-21`); pages and newsletters
  do not.
- **Tables.** `db/structure.sql:116-119`: `x_posts` and `youtube_videos`,
  each with a unique index on `url`.
- **Tests.** `test/models/x_post_test.rb`, `test/models/youtube_video_test.rb`,
  `test/services/oembed_fetcher_test.rb`. There is no controller test.

### What the issue gets wrong, and what this plan does instead

Each of these was checked against source. They are decisions for the
reviewer to see, not silent changes.

1. **The X endpoint the issue names no longer answers. (probed)**
   `GET https://publish.twitter.com/oembed?url=…&omit_script=true` answers
   `301` with an empty body and
   `Location: https://publish.x.com/oembed?…`. `publish.x.com/oembed`
   answers 200 JSON. Prose does not follow redirects, so `JSON.parse("")`
   raises and every X embed made by Prose today is stored empty and shown
   as a bare link. **The port requests `https://publish.x.com/oembed`
   directly.** It does not rely on Vapor's client following the redirect.
   Step 1 re-probes this before any code is written. If the owner wants
   the issue's host kept, that is a one-constant change, but the embed
   would then depend on redirect following.
2. **Answers are `JSONResponse`, not `FormOutcome`'s `json:` twin.** The
   issue's sample and its "JSON goes through the twin" paragraph are
   overridden by its own last section and by ADR 0070 decision 9, whose
   table has this row: body `URLSearchParams` `url=…` read by `req.form`,
   answer `JSONResponse` 200 and 422 `{error}`, because the twin's
   `.invalid` needs a page and these endpoints have none. The model to
   copy is `app/controllers/admin/AdminTagsController.swift` (#444).
3. **The controller cannot be named `YouTubeVideosController`.**
   `Resources` takes its path segment from the controller's type name,
   snake-cased with every capital starting a word
   (`Sources/CumulusCore/Routing/Resources.swift:93-99`,
   `Sources/CumulusCore/Inflections.swift:44-55`), and has no path
   override (ADR 0010, "There is no `path:` override"). The issue's
   `Admin.YouTubeVideosController` would serve `/admin/you_tube_videos`.
   The controller is `Admin.YoutubeVideosController`, which serves Prose's
   `/admin/youtube_videos`. `Admin.XPostsController` gives `x_posts`. The
   model keeps the name `YouTubeVideo`. This is the naming rule working
   as ADR 0010 wrote it, not a gap.
4. **The X answer is cleaned by `HTMLSanitizer()`, not by a
   `blockquote a p br` list.** The acceptance criterion "keeps only
   `blockquote a p br` with `href class cite`" is overridden by ADR 0075
   decisions 3 and 6 (a closed oEmbed preset was rejected there). The
   stored HTML goes once through `HTMLSanitizer.oEmbed`, which is
   `HTMLSanitizer()`. What the test proves is the guarantee that matters:
   no `<script>`, no `on*` handler, no `data-*` (so no
   `data-conversation`), no `style`, no `javascript:` URL, and
   `blockquote.twitter-tweet` kept.
5. **No `sgid` in the answer.** The answer is `{html}`. ADR 0075 decision
   6 and the issue both say `sgid` arrives with #255.
6. **The YouTube id must fit the sanitizer's embed grammar. Tightening.**
   `HTMLSanitizer.post` keeps an iframe only when its `src` is exactly
   `https://www.youtube.com/embed/` plus 1–64 characters from
   `[A-Za-z0-9_-]` (`Sources/CumulusView/Sanitizer/HTMLSanitizer.swift:42-44`,
   `Sources/CumulusView/Sanitizer/SanitizerURL.swift:52-58`). Prose accepts
   any non-blank id (`youtu.be/a/b` gives `a/b`). In the port such an id
   would be stored, answered, and then silently dropped on save. So an id
   outside that grammar is invalid: 422. Every id YouTube issues fits.
7. **An X URL must be an `http` or `https` URL on `x.com`. Tightening.**
   Prose stores any non-blank string and its fallback link is
   `<a href="<that string>">`. With `javascript:alert(1)` that is a
   script link on the public page, written by any signed-in writer. In
   the port today the body's sanitizer would drop that `href` on save,
   but after #255 the link is component output, which is trusted. So the
   normalized URL is refused (422) unless it parses with scheme `http` or
   `https` and host exactly `x.com` (compared lowercased). This is what
   the issue's "an unusable X URL answers 422" is planned as. The path is
   not checked: a non-status URL stores an empty record and shows a link
   to `x.com`, as in Prose.
8. **A missing `url` field is treated as blank (422).** Prose raises
   (`nil.gsub`, `nil.strip`), a 500. `AdminTagsController` made the same
   choice for a missing `name`.
9. **A lost race finds the winner.** Two pastes of the same new URL at
   once: the second insert is refused by the unique index, and the port
   reads the stored record and answers it. Prose answers 500.
10. **Stale citations in the issue.** `app/models/Post+Sanitizer.swift:12-18`
    is now `:17` and the preset also has `attachments: [.blob]`.
    `SanitizerAllowlist.swift:30-34` is now a comment; the lists are at
    `:45-50` (elements) and `:183-206` (attributes).
    `posts/show.html:46,52` is still right (`data-controller` is on
    `:47` and `:53`). The sample's `render(YouTubeVideoEmbed(video))` does
    not exist; a template renders to a string with `renderedHTML()`
    (`Sources/CumulusView/Template.swift:34`).

Two of these (1 and 7) are defects in Prose itself. `prose-rails` is a
checkout of the public `nwwatson/prose`. Item 1 can be filed there as an
ordinary bug. Item 7 is security-relevant, so do not file it publicly from
this work: report it to the owner in the PR and let them choose the
channel.

### The questions the coordinator asked, answered

- **JSON answers.** `JSONResponse.ok(body)` and
  `JSONResponse.status(.unprocessableEntity, body)` from an action declared
  `-> any WriteResponse` (ADR 0070 decisions 1 and 2), as
  `AdminTagsController.create` does. The twin stays for autosave, which
  also has an HTML answer.
- **Request body.** URL-encoded `url=…`, read with
  `req.form(EmbedRequest.self)`. `lib/request.js` sets the content type
  for a `URLSearchParams` body and always sends `X-CSRF-Token`
  (`app/javascript/lib/request.js:8-19`).
- **`req.client` and the test seam.** The "small protocol" is Vapor's own
  `Client`. `app/services/Stripe/StripeClient.swift:105` already takes
  `any Client`, and `Tests/AppTests/Support/StubClient.swift` is a
  recording `Client` that tests install with `app.clients.use { _ in stub }`,
  after which `app.client` and `req.client` both hand it out. With an
  empty queue it fails the request (`Unanswered`), so a stray call never
  reaches the network. No new protocol is added. CumulusMail's SendGrid
  delivery uses the same `Client`.
- **The 5 s timeout.** `ClientRequest` has a `timeout: TimeAmount?`
  (vapor 4.122.2, `Sources/Vapor/Client/ClientRequest.swift:10`), which
  Vapor passes to AsyncHTTPClient as a deadline for the whole request
  (`Sources/Vapor/HTTP/Client/EventLoopHTTPClient.swift:38-42`).
  `StripeClient.swift:195-199` builds its request the same way with 30 s.
  The shared client's `connect: 10, read: 60` set at the top of
  `configureServices` (#466) is a separate, looser bound and is not
  changed.
- **Unique indexes.**
  `static var indexes: [Index<XPost>] { [Index(\.url, unique: true)] }`
  (`app/models/Tag.swift:14`). `App db prepare` creates them. A refused
  insert surfaces as `InsertFailed<M>` whose first failure has
  `code == 11000` (`app/models/ReadingListItem.swift:67-70`,
  `app/models/Identity+ReadingList.swift:43-47`).
- **Sanitizer.** `HTMLSanitizer()` is the rich-text policy with no embeds
  and no attachments. It keeps `blockquote`, `p`, `a`, `br`, `div`, the
  global `class`, `title`, `lang`, `href` on `a` and `cite` on
  `blockquote` with allowed schemes
  (`Sources/CumulusView/Sanitizer/SanitizerAllowlist.swift:45-50,183-206`).
  It drops `script` with its content (`:68-70`), every `data-*`, `on*`,
  `style` and `dir`. `sanitize` returns `SafeHTML`, which is `Codable`
  and can be an optional model field (`app/models/Identity.swift:26`,
  `bioHTML: SafeHTML?`).
- **The post page.** `app/views/posts/show.html:46-55` already wraps the
  body in a container with `data-controller="x-post-widget code-highlight"`.
  `app/javascript/controllers/x_post_widget_controller.js` loads
  `https://platform.twitter.com/widgets.js` when the container holds a
  `.twitter-tweet` (the script URL answered 200 when probed). The iframe's
  CSS (`.youtube-video-wrapper`, `.x-post-embed`) is already in
  `app/assets/stylesheets/actiontext.css:283-334`, which the public layout
  links (`app/views/layouts/public.html:40`). Nothing on the public page
  changes.
- **Wiring the script.** Controllers are picked up by
  `.pinAll(from: "app/javascript/controllers", under: "controllers")` and
  `eagerLoadControllersFrom` (`app/config/importmap.swift:13`,
  `app/javascript/controllers/index.js`). A new
  `paste_embed_controller.js` needs no importmap line. Both post forms
  carry `data-action="input->autosave#scheduleAutosave …"`
  (`app/views/admin/posts/new.html:14`, `edit.html:34`), so an `input`
  event that bubbles from the textarea schedules an autosave.
- **Signed out, and no form token.** The routes sit in
  `Group(before: RequireAuthentication(), LoadAdminLayout())` beside
  `adminTags` (`app/config/routes.swift`). Signed out is a 303 to
  `/admin/session/new`; a request without `X-CSRF-Token` is the fixed 422
  page and stores nothing (ADR 0070 decision 8). Both are pinned for tags
  in `Tests/AppTests/AdminTagsTests.swift` (`withoutToken`, `signedOut`).
- **Named check 2.** ADR 0075 asks #452 to run one live X oEmbed answer
  through `HTMLSanitizer()` and confirm that `data-conversation` is absent
  without `hide_thread` and that `blockquote.twitter-tweet` survives. The
  planning probe of `publish.x.com/oembed` for a public post returned
  `<blockquote class="twitter-tweet"><p lang="en" dir="ltr">…</p>&mdash; name (@name) <a href="https://x.com/<name>/status/<id>?ref_src=twsrc%5Etfw">date</a></blockquote>`
  with no `data-conversation`, and `author_url` `https://x.com/<name>`.
  That is a planning observation, not the check. The implementer runs it
  as the opt-in test in step 9 and records the result in the PR.

## Milestone

**M5, "the long tail"** (PRD §5, epic #22), track B (admin parity). The
Prose need: an author pasting a tweet or video link gets an embed, not a
bare URL (ledger row "Rich text", draft 25). #255 (Lexxy) is blocked on
these endpoints.

## ADR Coverage

**No new framework API surface.** Nothing is added to any Cumulus target.
The app code follows accepted records:

- **ADR 0070** decisions 1, 2, 8 and 9: `JSONResponse` from an
  `any WriteResponse` action, the browser JSON endpoint stays inside the
  form-token check, the body is URL-encoded. Decision 9's table has the
  row for this issue.
- **ADR 0075** decisions 3 and 6: `HTMLSanitizer.oEmbed = HTMLSanitizer()`,
  `XPost.embedHTML` cleaned once when fetched, `data-conversation`
  dropped, the widget attaches at the container so `XPostEmbed` carries no
  `data-controller`, and until #255 the HTML is inserted as markup. Named
  check 2 is run here.
- **ADR 0010**: the path segment comes from the controller's name.
- **ADR 0031**: the YouTube iframe grammar the id is checked against.

No `/design-api` run is needed.

**Framework gaps found: none.** Two things were considered and are not
gaps: `Resources` having no path override (item 3 above; the controller's
name gives Prose's path), and Vapor's `Client` having no per-request
"do not follow redirects" switch (not Cumulus's surface, and the port asks
the final host directly).

## Files to Touch

### prose-swift, new

- `app/models/XPost.swift` — `@Model("x_posts")`: `id`, `url`,
  `embedHTML: SafeHTML?`, `authorName: String?`, `authorUsername: String?`,
  `createdAt`, `updatedAt`; the unique `url` index; `.presence(\.url)`;
  `normalizedURL(_:)`, `endpoint(for:)`, `findOrCreate(from:client:logger:on:)`.
- `app/models/YouTubeVideo.swift` — `@Model("youtube_videos")`: `id`,
  `url`, `videoID`, `title: String?`, `authorName: String?`,
  `thumbnailURL: String?`, `createdAt`, `updatedAt`; the unique `url`
  index; `.presence(\.url)`, `.presence(\.videoID)`; `videoID(from:)`,
  `canonicalURL(for:)`, `endpoint(for:)`,
  `findOrCreate(from:client:logger:on:)`.
- `app/services/OEmbed.swift` — the fetch: one GET with a 5 s timeout
  through `any Client`, decoding `OEmbed.Answer` (`html`, `author_name`,
  `author_url`, `title`, `thumbnail_url`, all optional); any failure is
  logged as a warning and gives an empty answer. Also the query-value
  escape. Rails analogue: `OembedFetcher`.
- `app/controllers/admin/XPostsController.swift` — `Admin.XPostsController.create`.
- `app/controllers/admin/YoutubeVideosController.swift` —
  `Admin.YoutubeVideosController.create` (the name is load-bearing: item 3).
- `app/config/admin_embeds_routes.swift` — `Routes.adminXPosts` and
  `Routes.adminYoutubeVideos`, each `Resources(in: admin, create: …)`.
- `app/views/components/x_post_embed.html` — `XPostEmbed(xPost:)`: the
  port of `_x_post.html.erb`, without `data-controller`.
- `app/views/components/you_tube_video_embed.html` —
  `YouTubeVideoEmbed(video:)`: the port of `_youtube_video.html.erb`. The
  file name is chosen so the generated type is `YouTubeVideoEmbed`, the
  name ADR 0075's `ProseAttachments` sample uses; confirm the generated
  name on the first build and rename the file if it differs.
- `app/javascript/controllers/paste_embed_controller.js` — the port to a
  textarea.
- `Tests/AppTests/EmbedURLTests.swift` — the URL table tests, no database.
- `Tests/AppTests/EmbedComponentsTests.swift` — the two components'
  whole-string pins and the sanitizer tests, no database.
- `Tests/AppTests/AdminEmbedsTests.swift` — the endpoints, the stored
  records, the public page; real Mongo, `.testDatabases`.
- `Tests/AppTests/Support/EmbedsTestDatabase.swift` — the suite's
  database `prose_swift_embeds_test` and its stubbed client.
- `Tests/AppTests/Fixtures/oembed/x_post.json`,
  `Tests/AppTests/Fixtures/oembed/youtube_video.json`,
  `Tests/AppTests/Fixtures/oembed/README.md` — one recorded answer from
  each provider for a public post and video, and where and when they were
  recorded. (`Fixtures` is already excluded from the test target in
  `Package.swift`.)

### prose-swift, edited (shared files: one-line edits, expect a rebase)

- `app/models/Post+Sanitizer.swift` — add
  `static let oEmbed = HTMLSanitizer()` with its doc comment (ADR 0075's
  sample). `post` is not changed.
- `app/config/configure.swift` — append `XPost.self, YouTubeVideo.self`
  at the **end** of `app.cumulus.models`, on a line of their own.
- `app/config/routes.swift` — list `adminXPosts` and `adminYoutubeVideos`
  directly after `adminTags`, with a one-line comment that writers may
  use them (Rails: no `require_admin`).
- `app/views/components/admin/post_fields.html` — the body textarea's
  wrapper `<div class="mt-2">` gains `data-controller="paste-embed"` and
  the two URL values. Only the post form: Prose wires nothing on pages or
  newsletters.
- `Tests/AppTests/SeedsTests.swift` — both seeded lines gain
  `, x_posts 0, youtube_videos 0` at the end.
- `bin/demo-m1` — `EXPECTED` gains the same suffix.
- `Tests/AppTests/AppTests.swift` — the importmap pin gains
  `"controllers/paste_embed_controller"`.
- `Tests/AppTests/AdminPostsTests.swift` — `onlyThePostsRoutesWrite`
  gains `"POST /admin/x_posts", "POST /admin/youtube_videos"` after
  `"POST /admin/tags"`.
- `Tests/AppTests/AdminPostsViewTests.swift` — the two whole-page pins
  (new and edit) change the one `<div class="mt-2">` line above the body
  textarea.
- `Tests/AppTests/ModelDeclarationTests.swift` — two lines pinning
  `{ url: 1 } unique` for each model.
- `README.md` — a `### Paste embeds` paragraph under `## Admin`: the two
  endpoints, the two provider hosts, the 5 s timeout, what is stored when
  a provider fails, and the divergences in "What the issue gets wrong".
  The elided seed line there (`…, reading_list_items 0`) is left as it is.

### cumulus (the ledger PR, `Closes #452`)

- `docs/plans/issue-452.md` — this file.
- `docs/issues/m5/README.md` — tick `- [ ] #452 (25-port-x-and-youtube-embeds)`.
  One line; other PRs edit this file, so expect a rebase.

### Not touched

`app/views/posts/show.html`, `app/views/rich_text/ProseAttachments.swift`,
`app/javascript/controllers/x_post_widget_controller.js`,
`app/assets/stylesheets/actiontext.css`, `app/config/importmap.swift`,
`Tests/AppTests/Support/StubClient.swift`, `Package.swift`, and everything
under cumulus `Sources/`.

## Order of Operations

Each step ends with something that can be checked on its own.

0. **Base.** Create the worktree `../prose-swift-452` from prose-swift
   `origin/master`. Check that `../cumulus` is on `master` and builds
   (`swift build --build-tests` in the worktree). If the shared checkout
   is not on `master`, stop and tell the coordinator. Run `bin/check`
   once, with MongoDB up, so the base is known green.
1. **Re-probe the providers** (two `curl` calls, public URLs only, no
   project data): confirm `publish.x.com/oembed?url=…&omit_script=true`
   answers 200 JSON and whether `publish.twitter.com/oembed` still
   answers 301. Save the two 200 bodies as the fixtures in
   `Tests/AppTests/Fixtures/oembed/` with the README. If `publish.x.com`
   does not answer 200 JSON, stop and report: item 1 of the Understanding
   no longer holds.
2. **URL functions and their table tests** (`EmbedURLTests`, no database).
   Write `XPost.normalizedURL`, `YouTubeVideo.videoID(from:)`,
   `canonicalURL(for:)`, both `endpoint(for:)` and the escape. Pure
   functions on `String`. Details:
   - `XPost.normalizedURL(_:) -> String?`: trim; replace every
     `twitter.com` with `x.com`; keep what is before the first `?`; `nil`
     when that is blank; `nil` unless `URL(string:)` gives scheme `http`
     or `https` (compare lowercased, check the scheme first) and host
     equal to `x.com` after lowercasing. The returned string is the
     replaced and cut text, not a re-serialized URL.
   - `YouTubeVideo.videoID(from:) -> String?`: trim; `URLComponents`;
     host lowercased with one leading `www.` removed. For `youtube.com`
     and `m.youtube.com`: path exactly `/watch` gives the last query item
     named `v`; a path starting `/embed/` gives the third element of the
     path split on `/` (so `/embed/` alone has none). For `youtu.be`:
     the path after its first `/`. Read the path with
     `percentEncodedPath`, as Ruby's `URI#path` is not decoded. Then
     return the id only if it is 1–64 characters of `[A-Za-z0-9_-]`. No
     scheme check, as in Prose.
   - The escape: percent-encode everything outside
     `A-Z a-z 0-9 - . _ ~`. The endpoint strings must equal the ones
     Prose's tests pin, apart from the X host (see the tests).
3. **`OEmbed.fetch`** and its tests against `StubClient` (no database):
   the request's method, URL and `timeout == .seconds(5)`; a 200 JSON
   body decodes; a non-200, a body that is not JSON, a JSON value that is
   not an object, and a failed future each give the empty answer and log
   one warning. The log line names the provider host and the failure; it
   does not need the user's URL. No TLS configuration appears anywhere in
   the file.
4. **Models and `findOrCreate`**, with `configure.swift`'s list,
   `ModelDeclarationTests`, the seeded lines in `SeedsTests` and
   `bin/demo-m1`. `findOrCreate`: normalize (or return `nil`); return a
   stored record with that `url` without any request; otherwise fetch,
   build the record, `create`. Catch the unique index's refusal with a
   plain `catch let failed as InsertFailed<XPost>` whose first failure
   has code 11000, then read the stored record and return it; rethrow
   anything else explicitly. Do not use a typed-throws `catch .case`
   pattern inside the async function: Swift 6.2 release builds crash on
   it (known in this repo), and the release image is one of the gates.
   Field rules: `embedHTML` is
   `HTMLSanitizer.oEmbed.sanitize(html)`, stored as `nil` when the
   answer has no `html` or the cleaned value is blank; `authorUsername`
   is the last `/` part of `author_url`; blank strings are stored as
   `nil`.
5. **Components** `XPostEmbed` and `YouTubeVideoEmbed` and
   `EmbedComponentsTests`. Write each on one line so its output is the
   string ADR 0075 shows (`docs/adr/0075-attachments-and-embeds-in-rich-text.md:265-266`):
   - `<div class="x-post-embed">` + the stored `embedHTML`, or
     `<blockquote><a href="URL">URL</a></blockquote>` + `</div>`;
   - `<div class="youtube-video-embed"><div class="youtube-video-wrapper"><iframe src="https://www.youtube.com/embed/ID" title="TITLE" allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share" allowfullscreen loading="lazy"></iframe></div></div>`,
     the title falling back to "YouTube video".
6. **Controllers and routes.** `EmbedRequest { var url: String? }`,
   `Embedded { let html: String }`, `EmbedError { let error: String }`.
   Each `create` is declared `-> any WriteResponse`, reads
   `try req.form(EmbedRequest.self).url ?? ""`, calls `findOrCreate` with
   `req.client`, `req.logger` and `req.db`, and answers
   `JSONResponse.ok(Embedded(html: Component(…).renderedHTML()))` or
   `JSONResponse.status(.unprocessableEntity, EmbedError(error: …))` with
   Prose's two messages. Add the routes file, list both routes after
   `adminTags`, and update the route pin in `AdminPostsTests`.
7. **`AdminEmbedsTests` and `EmbedsTestDatabase`** (see Test Strategy).
8. **The script and the form.** `paste_embed_controller.js`:
   - `static values = { xPostUrl: String, youtubeUrl: String }`. Two
     string values replace Prose's `urls: Object`, so the template writes
     two route paths and no hand-built JSON.
   - The same two patterns as Prose (`paste_embed_controller.js:5-8`).
   - A capture-phase `paste` listener on the element, removed in
     `disconnect`. Trim the `text/plain`; no match, or no URL value, or
     no `textarea` inside the element: return and let the paste happen.
     Otherwise `preventDefault`, `stopPropagation`, and
     `requestJSON(url, { method: "POST", body: new URLSearchParams({ url: text }) })`.
   - On the answer: `textarea.setRangeText(html, textarea.selectionStart, textarea.selectionEnd, "end")`,
     then `textarea.dispatchEvent(new Event("input", { bubbles: true }))`.
     The event must bubble: the form's `input->autosave#scheduleAutosave`
     is on the `<form>`.
   - On failure: `console.error`, nothing inserted, as Prose.
   In `post_fields.html` the wrapper becomes
   `<div class="mt-2" data-controller="paste-embed" data-paste-embed-x-post-url-value={ Routes.adminXPosts.path() } data-paste-embed-youtube-url-value={ Routes.adminYoutubeVideos.path() }>`.
   Update the importmap pin and the two page pins.
9. **The live check (ADR 0075 named check 2).** Add one opt-in suite,
   `@Suite("oEmbed live")`, enabled only when `PROSE_LIVE_OEMBED=1`
   (the shape of `StripeLiveTests` in `Tests/AppTests/StripeClientTests.swift`):
   it fetches one public post through the real `app.client` and
   `OEmbed.fetch`, cleans it with `HTMLSanitizer.oEmbed`, and expects
   `<blockquote class="twitter-tweet">` in the result, no
   `data-conversation` in the **raw** answer, and no `<script` in the
   cleaned one. Run it once on macOS and paste the outcome into the PR.
   `bin/check` never sets the variable.
10. **README**, then the gates on one head: `bin/check` on macOS with
    MongoDB up; the Linux run in `swift:6.2-noble`
    (`../cumulus/bin/linux-check --app <the worktree>`); `bin/demo-m1`
    (the release image). State all three in the PR body.
11. **Manual checks**, recorded in the PR with what was pasted and what
    appeared: under `cumulus dev`, paste an X link and each YouTube shape
    into the body of a new post; confirm the HTML lands at the cursor,
    the status goes "Unsaved changes" then "Saved", and after publishing
    the public page shows the playing iframe and the drawn tweet. Also
    paste plain text and a non-matching URL and confirm an ordinary paste.
12. **The cumulus ledger PR**: this plan, the tick, `Closes #452`. It is a
    docs-only change, so `bin/check` takes the fast path; say so in the
    PR body. Open it after the prose-swift PR is up and link the two.

## Test Strategy

Swift Testing throughout. The database is real MongoDB and is never
mocked; the only stub is Vapor's `Client`, at the app's seam. No template
compiler behaviour changes, so there are no goldens; no generator changes.

### `EmbedURLTests` (new, no database)

- **`XPost.normalizedURL`**, a table:
  `https://twitter.com/jane/status/123?s=20` → `https://x.com/jane/status/123`
  (Prose's own test); `https://x.com/jane/status/123` unchanged;
  `http://` kept as `http://`; surrounding whitespace trimmed; a
  fragment kept; `HTTPS://X.com/…` accepted and returned as written.
  `nil` for: `""`, `"   "`, `"?a=1"`, `"hello"`, `"x.com/jane/status/1"`
  (no scheme), `"javascript:alert(1)"`,
  `"javascript://x.com/%0aalert(1)"`, `"ftp://x.com/a"`,
  `"https://evil.example/x.com/status/1"`,
  `"https://x.com.evil.example/a/status/1"`,
  `"https://mobile.twitter.com/a/status/1"` (host `mobile.x.com`),
  `"//x.com/a/status/1"`.
- **`YouTubeVideo.videoID(from:)`**, a table covering every branch of
  `youtube_video.rb:27-41`. Valid, all giving `abc123`:
  `https://www.youtube.com/watch?v=abc123&t=10s`,
  `https://youtube.com/watch?t=1&v=abc123`,
  `https://m.youtube.com/watch?v=abc123`,
  `https://www.youtube.com/embed/abc123`,
  `https://www.youtube.com/embed/abc123/extra`,
  `https://youtu.be/abc123`, `https://youtu.be/abc123?t=5`,
  `HTTPS://WWW.YouTube.com/watch?v=abc123`, `  https://youtu.be/abc123  `,
  `http://youtu.be/abc123`. Two `v` parameters: the last wins. An id
  with `_` and `-` (`dQw4w9WgXcQ`, `a_b-c`). `nil` for:
  `https://www.youtube.com/feed/trending` (Prose's own test),
  `https://www.youtube.com/watch`, `…/watch?v=`, `…/embed/`,
  `https://youtu.be/`, `https://youtu.be`, `not a url`, `""`,
  `youtu.be/abc123` (no scheme, so no host),
  `https://music.youtube.com/watch?v=abc123`,
  `https://www.youtube-nocookie.com/embed/abc123`,
  `https://www.youtube.com/shorts/abc123`, and the tightened cases
  `https://youtu.be/a/b`, `https://youtu.be/abc123/`,
  `…/watch?v=a%20b`, `…/watch?v=%22%3E%3Cscript%3E`, and an id of 65
  characters.
- **Canonical URL and endpoints.**
  `YouTubeVideo.endpoint(for: "https://www.youtube.com/watch?v=abc123")`
  is exactly
  `https://www.youtube.com/oembed?url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3Dabc123&format=json`
  (Prose's test string).
  `XPost.endpoint(for: "https://x.com/jane/status/123")` is exactly
  `https://publish.x.com/oembed?url=https%3A%2F%2Fx.com%2Fjane%2Fstatus%2F123&omit_script=true`
  (Prose's string with the host of item 1). A URL holding `&`, `=`, `#`
  and a space has each percent-encoded in the query.

These run on Linux in the gate, which is where Foundation's URL parsing
could differ.

### `EmbedComponentsTests` (new, no database)

- Whole-string pins of both components: the X embed with stored HTML,
  the X fallback link, the YouTube embed with a title and with none
  ("YouTube video"). A title holding `"` and `<` is escaped. These are
  the "expansion goldens" ADR 0075 assigns to #452.
- `HTMLSanitizer.post.removals(in:)` is empty for each component's
  output, and `sanitize` keeps the iframe `src` and
  `class="twitter-tweet"`. This is the proof that what the endpoint
  answers survives a save.
- **`HTMLSanitizer.oEmbed`** on the recorded X fixture's `html`: the
  blockquote, `class`, `lang`, the links and their `href`s survive;
  `dir` is the only removal kind. On hostile HTML
  (`<blockquote class="twitter-tweet" onclick="x()" data-conversation="none" style="x"><p>hi</p><a href="javascript:alert(1)">l</a></blockquote><script async src="https://platform.twitter.com/widgets.js"></script><img src=x onerror=alert(1)>`):
  no `script`, `onclick`, `onerror`, `data-conversation`, `style` or
  `javascript:` in the result; the blockquote and its class remain.

### `OEmbed` fetch tests (in `EmbedComponentsTests` or their own suite, no database)

A `StubClient` on a bare `.testing` `Application`: the recorded request is
a GET of the exact endpoint with `timeout == .seconds(5)`; 200 with the
fixture decodes its fields; `.response(.notFound, "{}")`,
`.response(.ok, "<html>")`, `.response(.ok, "[1]")`,
`.response(.movedPermanently, "")` and `.failure(…)` each give the empty
answer. One warning is logged for each failure
(`Tests/AppTests/Support/RecordingLog.swift`).

### `AdminEmbedsTests` (new; `.serialized`, the Mongo `.enabled` gate, **`.testDatabases`**)

`EmbedsTestDatabase.withSignedIn` boots the suite's own database
`prose_swift_embeds_test` the way `AdminPostsTestDatabase.withApp` does
(same dropped models plus `XPost` and `YouTubeVideo`,
`configureTestServices`, a temporary attachments root, the in-process
`App db prepare`, a stored site), **then** installs a `StubClient` with
`app.clients.use { _ in stub }` and hands it to the test. It is installed
in every test, with an empty queue by default, so no test can reach a
provider. Requests are sent as the script sends them:
`AdminBrowser.post(app, path, [("url", …)], &browser, headers: browser.jsonHeaders)`
after a GET of `/admin/posts/new`. Bodies are decoded, never compared as
bytes.

- **YouTube, created once.** A valid URL with the fixture queued: 200,
  `application/json`, the object's keys are exactly `["html"]`, the HTML
  is the component's string; one stored `YouTubeVideo` with the canonical
  `url`, `videoID`, `title`, `authorName`, `thumbnailURL`; exactly one
  request, whose host is `www.youtube.com` and whose URL is the pinned
  endpoint.
- **YouTube, found.** The same video posted as `youtu.be/…`, `/embed/…`
  and `m.youtube.com/watch?v=…`: 200 each, the same HTML, still one
  record, and `stub.requests.count` still 1.
- **X, created once and found.** `https://twitter.com/<name>/status/<id>?s=20`
  with the fixture queued: 200 `{html}`; the record's `url` is the
  `x.com` form, `embedHTML` is the cleaned HTML, `authorName` and
  `authorUsername` are set; one request to host `publish.x.com`. The
  `x.com` form of the same link: the same record, no second request.
- **Only the provider hosts.** Across a run that posts several URLs
  (including one whose text holds another host,
  `https://x.com/a/status/1#https://evil.example`), every recorded
  request's host is `publish.x.com` or `www.youtube.com`, its scheme is
  `https`, and its path is `/oembed`.
- **Provider failures store an empty record.** For each of a failed
  future, a 404, a 301 with no body and a 200 that is not JSON: the
  answer is still 200; the YouTube record has `nil` title, author and
  thumbnail and the answer's iframe says `title="YouTube video"`; the X
  record has `nil` `embedHTML` and the answer is the
  `<blockquote><a href=…>` fallback. A later post of the same URL makes
  no request (Prose does not retry either).
- **Hostile oEmbed HTML.** The X stub answers the hostile HTML above:
  neither the answer's `html` nor the stored `embedHTML` contains
  `<script`, `onclick`, `data-conversation` or `javascript:`.
- **422.** YouTube: `https://www.youtube.com/feed/trending`, `not a url`,
  `""`, a missing `url` field, and `https://youtu.be/a/b` each answer 422
  with `{"error": "Could not process YouTube URL"}`. X: `""`, `hello`,
  `javascript:alert(1)` and a missing field each answer 422 with
  `{"error": "Could not process X post URL"}`. Nothing is stored and no
  request is made in any of them.
- **Signed out.** 303 to `/admin/session/new`; nothing stored; no request.
- **No form token.** `AdminBrowser.cookiesOnly` plus `Accept`: 422;
  nothing stored; no request.
- **A writer** (`role: .writer`) gets 200 from both endpoints.
- **The race.** Insert a record directly, then call
  `XPost.findOrCreate`'s create path for the same URL in a way that
  reaches the insert (for example two concurrent `findOrCreate` calls
  with a `.during` answer that inserts the record while the "provider" is
  answering, which `StubClient.Answer.during` exists for): the call
  returns the stored record and the count stays 1.
- **The public page.** Post both endpoints, join the two `html` answers
  into a body, save a published post through the admin form as
  `AdminPostsTests` does, and GET `/posts/<slug>`: the page holds
  `<iframe src="https://www.youtube.com/embed/<id>"`, `allowfullscreen`,
  `<blockquote class="twitter-tweet">` inside `<div class="x-post-embed">`,
  and both sit inside the container whose `data-controller` is
  `x-post-widget code-highlight`. The saved `bodyHTML` has no removals
  when re-run through `HTMLSanitizer.post`.
- **The form is wired.** `/admin/posts/new` and an edit page hold
  `data-controller="paste-embed"`,
  `data-paste-embed-x-post-url-value="/admin/x_posts"` and
  `data-paste-embed-youtube-url-value="/admin/youtube_videos"`; the pages
  and newsletters forms do not hold `paste-embed`.

### Existing tests that change, and why none is a regression

- `SeedsTests` (two strings) and `bin/demo-m1` (`EXPECTED`): two new
  collections are counted, both 0. No seed is added.
- `AppTests` importmap pin: one new controller module.
- `AdminPostsTests.onlyThePostsRoutesWrite`: two new write routes, neither
  writes a post.
- `AdminPostsViewTests`: one line in each of the two page pins gains the
  wrapper's three attributes.
- `ModelDeclarationTests`: two added expectations.
- `TestDatabasesTests.everyMongoSuiteIsScoped` must stay green: the new
  Mongo suite carries `.testDatabases`.

### Not automated

The script's behaviour in a browser (step 11) and the live provider check
(step 9, opt-in). TLS: there is no trust setting to test; the review
confirms that `OEmbed.swift` builds no client and no TLS configuration and
uses the `Client` it is given.

## Non-Goals

- **No `sgid` in the answer, no `x_post` or `youtube_video` attachment
  kinds, no change to `HTMLSanitizer.post`, `ProseAttachments` or
  `posts/show.html`.** Those are #255's (ADR 0075 decisions 2, 4 and 7).
  The existing `PostSanitizerTests` case "an x_post one is still stripped"
  must stay true.
- **No Lexxy, no `lib/action_text.js`, no `<action-text-attachment>`
  insertion.**
- **No new framework API.** In particular no `path:` override on
  `Resources`, no HTTP-client wrapper in Cumulus, no oEmbed type in any
  Cumulus target.
- **No new protocol for the HTTP seam.** Vapor's `Client` is the seam. Do
  not add an `OEmbedFetching` protocol, and do not edit
  `Tests/AppTests/Support/StubClient.swift` (its Stripe naming is another
  port's; a rename is a follow-up, not this PR).
- **No shared `OEmbedAttachable` protocol** beyond what two models need.
  Two short `findOrCreate` functions, or one private generic helper, are
  both fine. No registry of providers.
- **No other providers**, and no YouTube `shorts`, `live`, `music.` or
  `youtube-nocookie.com` shapes: Prose has none.
- **No refresh or retry of stored oEmbed data**, including records stored
  empty after a provider failure. Out of scope in the issue.
- **No change to the shared HTTP client's configuration** (timeouts,
  redirects). The 5 s bound is on the request.
- **No custom TLS settings**, in either direction. Prose's flag reset is
  not ported.
- **No embeds on the pages or newsletter forms.** Prose wires only posts.
- **No mail expansion** of embeds (ADR 0075 decision 10) and no feed or
  ActivityPub handling: with the HTML stored as markup they render as any
  body HTML does today.
- **No seed data** for embeds: the seeded counts stay 0.
- **No change to `x_post_widget_controller.js`** (it still loads
  `platform.twitter.com/widgets.js`, which answers).
- **No fix to Prose.** `prose-rails` is read-only.

## Risks

- **The X endpoint moves again.** It moved from `publish.twitter.com` to
  `publish.x.com` without notice. The host is one constant; the fetch
  failing only degrades to a plain link. Step 1 re-probes. The recorded
  fixture carries its date.
- **Empty records are permanent.** A provider outage or a timeout at the
  moment of the first paste stores an empty record, and every later paste
  of that URL finds it. That is Prose's behaviour and the acceptance
  criterion asks for it; with a 5 s timeout it is more likely than with
  Prose's 60 s. Suggest a follow-up issue ("re-fetch an embed stored
  empty") rather than fixing it here.
- **Redirects.** AsyncHTTPClient follows up to 5 redirects by default
  (`HTTPClient.Configuration.init`, `redirectConfiguration ?? RedirectConfiguration()`),
  and Vapor's `Client` has no per-request switch. A provider could send
  the server to another host. That host is chosen by the provider over
  TLS, never by the author's input, which is only ever a query value. The
  criterion "no request goes to a host taken from input" holds; "only the
  two endpoints are ever requested" holds for what the app asks for, and
  the tests pin that at the stub.
- **Foundation URL parsing differs from Ruby's and between platforms.**
  `URL(string:)` is lenient (it percent-encodes where Ruby raises). The
  host and scheme checks do the deciding, not parse failure, and the
  table tests run on Linux in the gate. If a case differs between macOS
  and Linux, fix the function, not the table.
- **Shared files.** `configure.swift`'s model list, `routes.swift`, the
  seeded lines in `SeedsTests` and `bin/demo-m1`, the importmap and route
  pins are edited by every port. Keep each edit to one line, append at
  the end, and expect to rebase: after any rebase, re-read the seeded
  line's tail, since the order is `app.cumulus.models` order.
- **The base moves.** prose-swift `origin/master` moved twice while this
  plan was written (`6f2c308` → `85ae266`). Fetch and fast-forward the
  worktree before the build and again before the gates.
- **Swift 6.2 release builds.** Keep to a plain `catch … as` with an
  explicit rethrow in the async `findOrCreate` and in the actions.
  `bin/demo-m1` builds the release image and is the gate that would show
  the crash.
- **The textarea is temporary.** #255 replaces it with Lexxy and will
  rewrite the script's insertion and add `sgid`. Keep the script small and
  the server side free of textarea assumptions, so #255 changes the
  script and the answer struct only.
- **Cursor timing.** The HTML is inserted where the selection is when the
  answer arrives, which can be up to 5 s after the paste. That matches
  Prose (Lexxy inserts at the current selection). Note it in the manual
  check.
- **A paste that fails is lost**, as in Prose: the default was already
  prevented. If the owner prefers inserting the pasted URL on failure,
  that is a three-line change to the script; it is not planned because
  Prose does not do it.

## Complexity Assessment

**medium** — the label is right. Two small models, one fetch function, two
thin controllers, two components and one short script, all on patterns
already in the port (`AdminTagsController`, `StripeClient`, `StubClient`);
the weight is in the URL tables, the provider-failure cases and the six
shared pins, and there is no framework work.

## Review fixes (2026-12-18, owner-approved)

The review of prose-swift#74 at `f7f5e4a` found nothing blocking. The owner asked for three of its non-blocking items before merge:

1. **X host check and backslash URLs.** `XPost.normalizedURL` (`app/models/XPost.swift`) accepts `https://evil.example\@x.com/a`: Foundation reports the host as `x.com`, but a browser follows the fallback link to `evil.example`. Refuse any input that, after trimming, contains a `\`, whitespace or an ASCII control character, before parsing. Add these cases to `EmbedURLTests`' refused table: the backslash form, an inner space, a tab and a `%`-free control character. Check that the README's "http(s) on `x.com`" sentence stays true. YouTube's id grammar already refuses these characters, so `YouTubeVideo` needs no change. Assert that with one table row.
2. **The redirect wording.** `OEmbed.fetch`'s doc comment (`app/services/OEmbed.swift`) and the README's paste-embeds section say a non-200 stores the record empty and that redirects are not asked for. The shared client follows up to 5 redirects by default, so in production a provider's 301 is followed and its final answer decoded. Make the comment and the README say that. The code stays as it is, because the endpoints are the providers' final hosts, chosen by the app and never by input.
3. **The ledger tick.** In `docs/issues/m5/README.md`, #452's line gains ` — nwwatson/prose-swift#74`, as its siblings have. This goes in the cumulus ledger PR (#596), not prose-swift.

All three gates re-run on the new prose-swift head.
