# Issue #608: Port: expand body attachments in the admin newsletter preview, API content_html and ActivityPub

Planned 2026-12-18 against cumulus `f3f1e5af` (origin/master), prose-swift
`37de3cc` (origin/master) and prose-rails `c176ff7`.

**Where the code goes.** This is a port. Every source change is in
prose-swift, in the worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-605` (branch
`issue-605-608`). All prose-swift paths below are relative to that
directory. The cumulus side holds only this plan and the ledger tick in
`docs/issues/m5/README.md`. **No cumulus source changes and no framework
gap**: everything needed (`RichText`, `RichText.attachments(in:)`,
`Attachment(rebuiltFrom:)`, `AttachmentStore.exists`, `BaseURL.absolute`,
`app.cumulus.attachments`) is already public and already used by #546.
prose-swift builds against cumulus through `path: "../cumulus"`.

## Understanding

A post or newsletter body stores each image as an
`<action-text-attachment sgid="blob:<key>" …>` element (cumulus ADR 0075).
`RichText` replaces the element at render with whatever template the
consumer's closure returns; a consumer that prints the stored bytes instead
shows nothing where the image is. #546 gave the page, the feed and the
newsletter mail their closures through
`app/views/rich_text/ProseAttachments.swift`. Three consumers still print
the stored bytes:

| Consumer | Today (prose-swift) | Prose (Rails) |
|---|---|---|
| Admin newsletter show, "Content Preview" | `app/views/admin/newsletters/show.html:28` prints `{ newsletter.bodyHTML }` | `admin/newsletters/show.html.erb:41` prints `@newsletter.body`: Action Text renders `active_storage/blobs/_blob.html.erb` |
| REST API and MCP `content_html` | `app/helpers/PostJSON.swift:61` uses `post.bodyHTML.value` | `Mcp::PostSerializer` uses `post.content&.to_s`: the rendered body, attachments expanded |
| ActivityPub `content` | `ActivityPubDocuments.swift:199` absolutizes `post.bodyHTML.value`, with a TODO | `ActivityPub::ArticleSerializer#full_html`: `render_attachments`, an image becomes `<img src="<absolute blob URL>" alt="<caption or filename>">` |

The work is three closures over the loader #546 built, and the plumbing to
get a loaded `ProseAttachments` to each render. No second path is built:
every one goes through `ProseAttachments.load`, whose `store.exists` check
is the only guard against a forged or private key.

Readings this plan is written against (each is flagged for the reviewer):

1. **Newsletter show page uses the mail figure**, not the web figure. The
   criterion says "as the newsletter preview does", and the preview
   (`Admin.NewslettersController.preview`) renders
   `MailAttachments.figure`: one `<img>` at the absolute URL of the
   `.digest` variant, no `srcset`. Rails renders the web partial there. If
   the owner prefers the web figure, the change is one word in the template
   (`attachments.web`) and the prop type `ProseAttachments`.
2. **API and MCP `content_html` get the feed's figure**: the page's
   `<figure>` with `src` and every `srcset` entry absolute on
   `app.cumulus.baseURL`. Rails writes relative paths (a view renders
   them); the issue asks for absolute. An API client is not on the site, so
   this is the same deliberate improvement #546 made for the feed.
   `ProseAttachments.feed(_:on:)` is reused as it is.
3. **ActivityPub gets Rails' plain `<img>`**, not the figure:
   `<img src="<absolute URL of the original>" alt="<caption, else
   filename>">`. Remote servers strip classes and `srcset`; Rails says so
   in `article_serializer.rb:42`. The URL is the original
   (`Attachment.url`), as Rails' `blob_url` is and as the Article's own
   `attachment` member already does for the featured image.
4. A members-only or paid-only post's ActivityPub `content` stays the
   teaser. Its body is never scanned, so none of its keys is looked up.
5. The API and MCP answer an authenticated token holder and already return
   drafts and gated posts. Their bodies are expanded too. Only public
   storage is ever read, so nothing private is reachable.

Rails' other `full_html` branches have nothing to expand in prose-swift:
`blob` is always one of four image types (`Attachment(rebuiltFrom:)`), so
there is no file link; X and YouTube embeds are HTML in the body, not
attachment elements (the kinds wait for #255).

## Milestone

M5 (PRD §5). The Prose need: Action Text renders attachments everywhere the
body appears; the port's API clients, fediverse followers and the admin's
sent-newsletter page currently lose every body image. Follow-up from #546;
cumulus ADR 0075's Consequences names the feed, ActivityPub and the API
serializers as consumers that each need a closure.

## ADR Coverage

No new API surface. ADR 0075 (decisions 4 and 10, Consequences) already
covers per-consumer closures and names these consumers. No new dependency
(the next free ADR number, 0092, stays free). No framework gap was found.

## Rails Analogue

- `app/views/admin/newsletters/show.html.erb:41`: `<%= @newsletter.body %>`.
- `app/services/mcp/post_serializer.rb`: `content_html: post.content&.to_s`,
  the body with each attachment's partial rendered.
- `app/services/activity_pub/article_serializer.rb:44-60` (`full_html`) and
  `:62-68` (`absolutize`); `urls.rb` `blob_url` (`rails_blob_url` on the
  mailer's host).

Deliberate divergences, to be written in the doc comments:

- A forged, private or missing key renders nothing; Rails renders "☒".
- API `content_html` URLs are absolute; Rails' are relative.
- The show page uses the mail figure (reading 1).
- The ActivityPub `<img>` writes `src` before `alt`, as the compiled
  template does; attribute order is not pinned against Rails.

## Files to Touch

prose-swift, source:

- `app/views/rich_text/ProseAttachments.swift` — add
  `func article(_ attachment: RichText.Attachment, urls: ActivityPub.URLs) -> (any Template)?`
  beside `web` and `feed`, using the existing fileprivate `image(for:)`;
  update the type's doc comment to list the new consumers (`feed` also
  serves the API and MCP).
- `app/views/components/activity_pub/image.html` (new) — the
  `ActivityPubImage` component: `@template(src: String, alt: String)` and
  `<img src={ src } alt={ alt }>`, written on one line with no trailing
  newline, as `components/x_post_embed.html` is, so no stray whitespace
  enters the Article. Confirm the generated type name from the build
  (`components/mailer/blob_figure.html` gives `MailerBlobFigure`).
- `app/services/activitypub/ActivityPubDocuments.swift` — `Article.init`,
  `Article.content`, `Create.init` and `Update.init` gain a required
  `attachments: ProseAttachments` parameter (no default, as
  `FeedItem.items` has none). The public branch of `content` becomes
  `absolutized(RichText(html: post.bodyHTML) { attachments.article($0, urls: urls) }.renderedHTML(), urls: urls)`.
  Remove the TODO; say in the comment which Rails branches have nothing to
  expand and why.
- `app/controllers/PostsController.swift` — `article(_:slug:)` loads
  `post.visibility == .public ? await ProseAttachments.load(for: post.bodyHTML, req: request) : ProseAttachments()`
  and passes it. Only that function changes.
- `app/controllers/activitypub/ActivityPubCollectionsController.swift` —
  `outbox` loads once for the public posts' bodies
  (`ProseAttachments.load(for: posts.filter { $0.visibility == .public }.map(\.bodyHTML), store: req.attachments)`)
  and passes it to each `Create`.
- `app/jobs/FederatePostJob.swift` — in the `.create, .update` branch, load
  through `job.application.cumulus.attachments` (public posts only) and
  pass it to `Create` and `Update`. `SendNewsletterJob` shows the job-side
  call.
- `app/helpers/PostJSON.swift` — `init` takes `contentHTML: String?` in
  place of `includeContent: Bool` (`contentPlain` is `post.bodyPlain`
  exactly when `contentHTML` is non-nil). The two loaders become
  `load(_ posts: [Post], on db: Database)` (lists, never content) and
  `load(_ post: Post, includeContent: Bool, req: Request)`, which, when
  content is asked for, loads the post's attachments through
  `req.attachments` and renders
  `RichText(html: post.bodyHTML) { attachments.feed($0, on: req.application.cumulus.baseURL) }.renderedHTML()`.
  There is then no way to ask for content without a store and a base URL.
  Rewrite the doc comment's "as stored, not expanded" sentence. New
  imports: `CumulusCore`, `CumulusView`, `Vapor`.
- `app/controllers/api/ApiPostsController.swift` — six call sites:
  `on: req.db` becomes `req: req`.
- `app/controllers/api/ApiV1+Operations.swift` — one call site (line 77):
  drop `includeContent: false`.
- `app/services/mcp/McpTool+Posts.swift` — six call sites, `req: req`.
- `app/services/mcp/McpTool+Assets.swift` — one call site, `req: req`.
- `app/views/admin/newsletters/show.html` — add the prop
  `attachments: MailAttachments`; line 28 becomes
  `<RichText html={ newsletter.bodyHTML } attachment={ attachments.figure } />`.
- `app/controllers/admin/NewslettersController.swift` — `show` loads as
  `preview` does and passes
  `MailAttachments(loaded:baseURL: req.application.cumulus.baseURL)`.
- `README.md` — line 881 (`content_html` … "not expanded") and the "Images
  in the body" paragraph (lines 297-304): add the show page, the API/MCP
  figure at absolute URLs and the ActivityPub `<img>`. Add to the API
  notes that `content_html` is for display: sending it back as `content`
  stores a plain `<img>`, not the attachment element (true in Prose too).

prose-swift, tests:

- `Tests/AppTests/NewsletterAttachmentsTests.swift` — show-page tests.
- `Tests/AppTests/ApiV1PostsTests.swift` — API tests.
- `Tests/AppTests/McpPostToolsTests.swift` — MCP test.
- `Tests/AppTests/ActivityPubDocumentsTests.swift` — Article and outbox
  tests; the existing direct `ActivityPub.Update(` call (line 213) gains
  `attachments: ProseAttachments()`.
- `Tests/AppTests/FederatePostJobTests.swift` — the job's delivered body.

cumulus:

- `docs/issues/m5/README.md` — tick line 507 (#608) with the prose-swift PR
  link, in the PR that completes it.

## Order of Operations

0. In the prose-swift worktree, confirm the branch is on `origin/master`
   (`git fetch && git status -sb`) and `swift build --build-tests` passes
   before any edit. The main cumulus checkout at `../cumulus` is the
   dependency; it lags master, which does not matter here (nothing new is
   used).
1. **Newsletter show page.** Template prop and `RichText`; controller
   `show`. Build. Add the show tests; run
   `swift test --filter NewsletterAttachmentsTests` and
   `--filter NewslettersTests` (existing show pins must hold unchanged).
2. **API and MCP.** Reshape `PostJSON`, then fix the 14 call sites the
   compiler lists. Build. Existing `content_html` pins (bodies with no
   attachment) must pass unchanged: `RichText` copies such a body byte for
   byte. Add the API and MCP tests; run `--filter ApiV1` and `--filter Mcp`.
3. **ActivityPub.** Add `ActivityPubImage` and `ProseAttachments.article`;
   thread `attachments` through `Article`, `Create`, `Update`; update the
   three producers (`PostsController.article`, `outbox`,
   `FederatePostJob`). Build. The golden files under
   `Tests/AppTests/Fixtures/activitypub/` must pass unchanged. Add the
   Article, outbox and job tests; run `--filter ActivityPub` and
   `--filter FederatePostJobTests`.
4. README.
5. `bin/check` in prose-swift (format lint, build, full test run). State
   the result in the PR body. Probe Linux with cumulus's
   `bin/linux-check --app <prose-swift worktree>` if any test gained
   Foundation XML use (none is planned; see Test Strategy).
6. Tick the cumulus ledger line with the PR link.

Each of steps 1-3 is a separate commit that builds and passes on its own.

## Test Strategy

Swift Testing, real MongoDB (suites already skip when it is unreachable),
real storage under a temporary root, no vips needed (URLs are written
without building a variant). New tests go into existing suites, so no new
test database is added. Reuse `BodyAttachmentsTests.element(key:caption:)`
or `NewsletterAttachmentsTests.element` for the stored element, and
`TestImages.png`; in a file that imports `Testing`, the type is
`CumulusCore.Attachment`.

`NewsletterAttachmentsTests` (calls `configureTemporaryRoot` in the body,
as its other cases do):

- "the show page's Content Preview shows the image as the preview does":
  store a public image, a newsletter with the element; `GET
  /admin/newsletters/<id>` contains the same
  `<img src="http://prose.test/uploads/<key>/limit-w1072-mail.png" alt="A board" width="2"`
  the preview test pins, the caption, and no `action-text-attachment`.
- "the show page shows nothing for a private or forged key": one
  `storePrivate` key and one well-formed key with no file; the page is
  200, `<p>Before</p>` and `<p>After</p>` are in order, and none of the two
  keys, the captions or `/uploads/<key>` appears in the Content Preview.
  (Scope the `/uploads/` check to the keys: the admin layout may carry
  other upload URLs.)

`ApiV1PostsTests` (`ApiTestSupport.withApp` already configures a temporary
root):

- "show's content_html carries a stored image at absolute URLs": the
  decoded `contentHTML` has, in order, `<p>Before</p>`, the `<figure
  class="attachment attachment--preview attachment--png">`, the `<img
  src="http://prose.test/uploads/<key>/limit-w768-webp80.webp" srcset="…">`
  with the three absolute widths (the feed test's pin, copied), the escaped
  caption, `<p>After</p>`; every `/uploads/` in it is preceded by
  `http://prose.test`; no `action-text-attachment`. Send a hostile `Host`
  header and assert it does not appear, as the feed test does.
- "content_html shows no private or forged image": neither key, neither
  caption, no `<figure`, no `/uploads/` in the whole response body.
- "create and update answer the expanded body": `POST` Markdown holding a
  stored image's element; the 201's `content_html` has the figure. One
  case is enough to prove the write paths go through the same loader.
- "the index carries no content keys" already exists; it must still pass.

`McpPostToolsTests`:

- "get_post's content_html carries a stored image at absolute URLs, and
  nothing for a private key": one positive and one negative assertion on
  `payload["content_html"]`.

`ActivityPubDocumentsTests` (call
`app.cumulus.attachments.configureTemporaryRoot(variants: ImageVariant.self)`
in each new test body: `ActivityPubTestDatabase` configures none, and the
app's own `configure` points at the repository's `storage/`):

- "a public post's Article carries a stored image at its absolute URL":
  `content` contains
  `<img src="http://prose.test/uploads/<key>/<original name>" alt="<caption>">`
  between the two paragraphs. Build the expected `src` from
  `urls.upload(image.url.description)`, not by hand. A second image with no
  caption has `alt="board.png"`. A caption holding `"`, `<`, `>` and `&`
  is escaped and the tag after it is still absolutized (put a relative
  link after the image and assert it became absolute): this pins that the
  expanded markup survives `CanonicalHTML.tokens`, which splits a tag at
  the first `>`.
- "the Article shows no private or forged image": neither key nor caption
  nor `<img` in the response body.
- "a gated post's Article never carries its image": a members-only and a
  paid-only post with a stored public image; the key is absent and
  `content` is the teaser.
- "the outbox's Creates carry the image": one public post with an image;
  `orderedItems[0].object.content` has the absolute `<img>`.
- Existing goldens (`article_public.json`, `outbox.json`, `update.json`,
  the gated two) are not edited. If one changes, that is a regression.

`FederatePostJobTests`:

- "a Create's delivered body carries the image at its absolute URL":
  configure a temporary root, store an image, publish a post with the
  element, run the job, read `queue.enqueued(DeliverActivityJob.self)` and
  assert the `body` JSON's `object.content` has the `<img>`. This is the
  only path with no request, so it proves the store is reached from a job.

No test needs `XMLParser`. If the implementer adds one that does, the file
needs `#if canImport(FoundationXML)` / `import FoundationXML` / `#endif`
(the Linux gotcha from #546).

Mutant check before opening the PR, one at a time, each expected to fail
the named test: drop the `store.exists` guard in `ProseAttachments.load`
(every "private or forged" test); pass `ProseAttachments()` in
`FederatePostJob` (job test); load gated bodies and expand them in
`content` (gated Article test).

## Non-Goals

- Gallery variants and Lexxy uploads into the body (#255). #605.
- X and YouTube attachment kinds, and Rails' `link_to(attachable.url)`
  branch for them: the kinds do not exist in prose-swift yet.
- Renaming `ProseAttachments.feed` now that the API shares it, or merging
  `web`/`feed`/`article` behind one abstraction.
- Making a body-image change send an ActivityPub `Update`.
  `Post.federatedDigest` hashes `bodyPlain`, where an image has no text, so
  adding or removing only an image on a published post sends nothing.
  That predates this issue; file a follow-up if the owner wants it
  (see Risks).
- Changing the mail figure, the `.digest` variant or the preview route.
- Round-tripping `content_html` back into `content` as an attachment
  element.
- Any cumulus source change. If one seems needed, stop and file a cumulus
  issue; do not work around it in the app.
- Editing ADR 0075.

## Risks

- **Security.** The only URLs these closures write are built from
  `BaseURL.absolute(image.url…)` on a key that parsed as 32 hex characters
  and passed `store.exists`; a `RichText.Attachment`'s `url` (a remote
  image's) is never read, so no `javascript:` or other scheme can enter.
  Caption, alt and filename reach the output only as escaped text through
  a compiled template. Do not build the `<img>` by string interpolation.
- **`absolutized` after expansion.** `CanonicalHTML` assumes the
  sanitizer's canonical output. Compiled templates escape `<`, `>`, `"`,
  `'` and `&` in attribute values (`HTMLBuffer`), so the `<img>` is
  tokenizable; the escaped-caption test pins it. Do not put a multi-line or
  unquoted-attribute template there.
- **Trailing newline** in `activity_pub/image.html` would land in federated
  content; hence the one-line file and a byte-exact assertion.
- **Digest blind spot** (Non-Goals): now that images federate, an
  image-only edit not sending an `Update` is more visible. Not fixed here.
- **Cost.** One file stat per body image: per API read, per Article, per
  outbox request (up to 20 bodies) and per federated activity. Same order
  as the feed.
- **Signature fan-out.** `PostJSON.load` has 14 call sites and
  `Create`/`Update`/`Article` four; the compiler finds them all. Other
  branches in flight may add call sites (see Shared-file watch).
- **A caller that forgets.** Required parameters with no default are the
  protection; do not add defaults for convenience in tests.

## Shared-file watch

Files this plan edits that another session in flight is likely to edit:

- `app/controllers/PostsController.swift` — #459 (memberships) changes
  three lines in `show`. This plan changes only `article`. Textually
  separate; expect a clean merge.
- `README.md` — #459 edits it (58 lines), #605 will edit the embeds
  section, #467 likely the featured-image text next to the "Images in the
  body" paragraph. Keep edits to the two places named above.
- `app/helpers/PostJSON.swift`, `app/services/mcp/McpTool+Assets.swift`,
  `app/services/mcp/McpTool+Posts.swift` — #467 (AI featured images) works
  on featured images, which the MCP asset tool and `PostJSON` are next to.
  A new `PostJSON.load(…, on: req.db)` call site added there will not
  compile after this change; the fix is `req: req`.
- `app/jobs/FederatePostJob.swift` — #603 (queue scheduler) may touch job
  files if it changes how jobs are declared or scheduled.
- Test suites' `@Suite` traits and `Tests/AppTests/Support/*TestDatabase.swift`
  — #614 (Mongo gate). This plan adds tests inside existing suites and
  edits no trait and no support file, to stay out of its way.

Not touched: `app/models/Viewer.swift`, `app/views/posts/show.html`
(#459), `app/models/XPost.swift`, `YouTubeVideo.swift`,
`app/services/OEmbed.swift` (#605).

## Overlap with #605

No shared code file on #605's likely surface (`app/models/XPost.swift`,
`app/models/YouTubeVideo.swift`, `app/services/OEmbed.swift`, the two admin
embed controllers, `EmbedsTestDatabase`, the embed tests). Shared: only
`README.md`, in different sections.

One condition changes that. X and YouTube embeds are stored as finished
HTML in the body (the admin controllers answer `{html}`, pasted in), not as
attachment elements. A re-fetched record therefore cannot change what a
saved post renders unless #605 resolves embeds at render. If #605's plan
does that (an `x_post`/`youtube_video` attachment kind, or anything else in
`ProseAttachments.load` or the body render), it lands in
`ProseAttachments.swift` and in every consumer closure this plan adds, and
ActivityPub would need Rails' `link_to(attachable.url)` branch. In that
case merge #608 first and let #605 extend the closures.

Verdict: **two PRs** (or two independent commit series on the shared
branch): different files, different review concern (exposure of stored
files here, outbound HTTP and retry timing there). One PR only if #605's
plan resolves embeds at render.

## Complexity Assessment

medium — disagreeing with `complexity:low`, mildly. No step needs design
and every piece copies a #546 pattern, but it changes about 13 source
files across three subsystems, moves two signatures with 18 call sites,
adds a request-less job path, and each consumer needs its own
private/forged-key exposure test.

## Owner Decisions (2026-12-18)

- Relabelled complexity:low → complexity:medium (routing unchanged: Sonnet).
- The admin newsletter show page uses the mail figure, as the `preview` action does.
- The image-only-edit federation gap is filed as #623 (M5 follow-up; not part of #608).

## Review Amendments (2026-12-21, owner-approved)

From the review of nwwatson/prose-swift#84. Nothing blocked.

- **N1:** delete the three committed `*.swift-E` backup files.
- **N3:** correct the PR body's mutant claim: `Article.content`'s guard is what keeps gated bodies out, not the producers' checks.
- **N4:** add an image test on the update path (API `PATCH`, MCP `update_post`), a forged-key case for MCP, and a byte-exact ActivityPub `content` assertion.
- **N7:** wrap the long README line.
- **N5** (whitespace-only captions, from #546) and **N6** (relative links in `content_html`) stay as they are; neither is in #608's criteria.
