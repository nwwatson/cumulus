# Issue #546: Port: expand body attachments in pages, the feed and newsletter mail

Planned 2026-12-18 against cumulus `9133460f` (origin/master), prose-swift
`f9e5ef0` (origin/master) and prose-rails `c176ff7`.

**Where the code goes.** This is a port. Every source change is in
prose-swift, in the worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-546` (branch
`issue-546-attachments`). All prose-swift paths below are relative to that
directory. The cumulus side holds only this plan and the ledger tick in
`docs/issues/m5/README.md`. No cumulus source changes. prose-swift builds
against cumulus through `path: "../cumulus"`.

## Understanding

#450 ported Prose's stored body images. A body keeps an
`<action-text-attachment sgid="blob:<key>" …>` element (cumulus ADR 0075),
and `ProseAttachments` plus the `BlobFigure` component expand it into a
`<figure>` at render. #450 did that on two pages only: the post page and
the admin post preview. Three other places print a body as HTML and still
write the stored bytes as they are, so a `blob` element there renders
nothing:

| Consumer | Today (prose-swift) | Prose (Rails) |
|---|---|---|
| Static page `/:slug` | `app/views/pages/show.html:11` prints `{ page.bodyHTML }` | `app/views/pages/show.html.erb:14` prints `@page.content`; Action Text renders `active_storage/blobs/_blob.html.erb` |
| Feed `content:encoded` | `app/helpers/FeedItem.swift:40` uses `post.bodyHTML.value` | `app/views/feeds/index.xml.builder:17` uses `post.content.to_s`: the same partial, with **relative** image paths (a view generates paths by default) |
| Newsletter mail | `app/views/components/newsletter_mailer/content.html:5` prints `{ newsletter.bodyHTML }` | `app/views/newsletter_mailer/campaign.html.erb:4` prints `@newsletter.body`: the same partial, absolute URLs (mailer), **WebP with `srcset`** |

This issue gives each of the three its own expansion, as ADR 0075's
Consequences and decision 10 require.

Readings this plan is written against:

1. **Pages** get the web figure, the same markup as a post.
2. **The feed** gets the web figure with every URL absolute (`src` and each
   `srcset` entry). Prose writes relative paths there; the issue asks for
   absolute ones. This is a deliberate improvement on Prose.
3. **Newsletter mail** follows ADR 0075 decision 10, not Prose's output:
   one `<img>` at the absolute URL of the `.digest` variant (1072 wide,
   `.mailSafe`, so never WebP), with no `srcset`, `loading` or `decoding`.
   The admin newsletter preview renders the same template, so it shows the
   same figure.
4. **"Any other mail that renders a body": there is none.** I read every
   mail view. `post_notification_mailer/new_post.html` prints the title,
   subtitle and a button. `digest_mailer/digest.html` prints titles and
   featured images. `comment_mailer` prints a plain-text excerpt. Only the
   campaign mail prints a body.
5. **What "private" means here, and how the post page guards it.** There
   are two separate things:
   - *A private file.* ADR 0069 decision 7 stores exports under
     `storage/private/`. `AttachmentStore.exists(_:)` looks only at the
     public original's path, so it is `false` for a private file's key, for
     a forged key, and for a key whose stored content type differs from the
     element's (`Sources/CumulusCore/Storage/AttachmentStore.swift:207-215`).
     `ProseAttachments.load` keeps an image only when `exists` is true
     (ADR 0075 decision 4). The post page relies on exactly this, and
     `BodyAttachmentsTests.privateFileRendersNothing` pins it. **Every new
     consumer must go through the same `load`.** None may build an image URL
     from an element directly.
   - *A gated post.* The feed leaves `content:encoded` out for a
     members-only or paid-only post (`FeedItem.content`, cumulus #453). Its
     body must also never be scanned for attachments, so no image URL of a
     gated post reaches the feed.

   A writer can reference any *public* stored image by typing its key. ADR
   0075 decision 2 accepts that ("nothing they could not already link to by
   its public URL"). It is not treated as an exposure here.
6. **A page whose body is only an image.** `pages/show.html:9` shows the
   content `div` only when `page.bodyPlain` is not blank. An attachment
   element has no plain text, so an image-only page would render no figure.
   Prose's guard is `@page.content.present?`, which is true for such a
   body. The guard becomes "plain text is not blank, or the body has a
   loaded image".
7. **X and YouTube paste embeds are not attachment elements in prose-swift
   today.** #452 inserts their HTML into the body; the `x_post` and
   `youtube_video` kinds arrive with #255. `HTMLSanitizer.post` lists only
   `.blob` (`app/models/Post+Sanitizer.swift:17`). So decision 10's YouTube
   thumbnail and X blockquote for mail have nothing to expand yet and are
   not planned here.

The issue can be implemented as written. No prerequisite is missing.

## Milestone

M5 ("Rails Prose can be turned off", docs/PRD.md §5; epic #22). The Prose
need: Action Text renders a body's stored images everywhere the body
appears. Without this, a page, a feed item or a campaign mail with an image
silently loses it after the cut-over.

## ADR Coverage

No new app-developer-facing API in cumulus. Everything used is accepted:

- ADR 0075 (attachments in rich text): decision 4 (`RichText`, the
  closure, forged or private renders nothing), decision 10 (mail closure:
  absolute URL, `.digest`, no `srcset`), Consequences (each consumer passes
  its own closure).
- ADR 0069 (storage and variants): `Attachment`, `url(_:)`, `.mailSafe`,
  decision 7 (private files).
- ADR 0042 decision 4 (`app.cumulus.baseURL` for absolute URLs in mail).
- ADR 0091 is read-only context (`read(_:)` follows the same missing-file
  rule as `exists(_:)`); this issue does not call `read`.

## Framework gaps

**None found.** Each need is covered by an existing public API:

| Need | API | Where |
|---|---|---|
| Check a key without a `Request` (the send job) | `app.cumulus.attachments.exists(_:)` | `Sources/CumulusCore/Storage/Application+Attachments.swift:11`, `Sources/CumulusCore/Storage/AttachmentStore.swift:212` |
| Rebuild an image from the element | `Attachment(rebuiltFrom:)` | `Sources/CumulusCore/Storage/Attachment.swift:76` |
| A variant's path | `Attachment.url(_:)` | `Sources/CumulusCore/Storage/Attachment.swift:53` |
| An absolute URL | `BaseURL.absolute(_:)` | `Sources/CumulusCore/BaseURL.swift:52` |
| A `srcset` width | `ImageTransform.width` (public) | `Sources/CumulusCore/Storage/AttachmentVariant.swift:69` |
| Mail-safe format | `ImageTransform.Format.mailSafe`, already `ImageVariant.digest` | `Sources/CumulusCore/Storage/AttachmentVariant.swift:60-64`, prose-swift `app/models/ImageVariant.swift` |
| List a body's references | `RichText.attachments(in:)` | `Sources/CumulusView/RichText.swift:111` |
| Expand a body into a `String` (the feed) | `RichText(html:attachment:)` + `renderedHTML()` | `Sources/CumulusView/RichText.swift:40`, `Sources/CumulusView/Template.swift:34` |
| Mail HTML rendered when the `Mail` is built, not at delivery | `Mail.init(to:subject:html:text:)` calls `html.renderedHTML()` | `Sources/CumulusMail/Mail.swift:113-120` |

One thing to tell the owner, which is not a gap: `Attachment.srcset(_:)`
(`Attachment.swift:62`) writes relative URLs only. The feed's absolute
`srcset` is composed in app code from `url(_:)`, `BaseURL.absolute(_:)` and
`transform.width`, all public. That is three lines and uses no private
knowledge. If the owner would rather have a framework spelling
(`srcset(_:baseURL:)`), that is a small cumulus issue with an ADR 0069
extends-record; this plan does not depend on it.

If the implementer finds that any step below cannot be done without a
change in cumulus, stop and report it. Do not work around it in prose-swift.

## Files to Touch

prose-swift (`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-546`):

- `app/views/rich_text/ProseAttachments.swift` — add `load(for bodies: [SafeHTML], store: AttachmentStore)`; keep `load(for:req:)` as a wrapper; add `ImageURLs`, the feed expansion and `MailAttachments`.
- `app/views/components/blob_figure.html` — takes a `urls: ImageURLs` prop for `src` and `srcset` instead of calling `image.url` / `image.srcset` itself, so one component serves the page (relative) and the feed (absolute).
- `app/views/components/mailer/blob_figure.html` (new; component `MailerBlobFigure`) — the mail figure: one absolute `.digest` image, inline styles, caption.
- `app/views/pages/show.html` — new `attachments: ProseAttachments` prop; `<RichText html={ page.bodyHTML } attachment={ attachments.web } />`; the widened blank-body guard.
- `app/controllers/PagesController.swift` — loads the page's attachments before the render.
- `app/helpers/FeedItem.swift` — `items(…)` takes the loaded attachments and the `BaseURL`; `content` is the expanded body.
- `app/controllers/FeedsController.swift` — loads attachments for the anonymous-viewable posts only and passes them with `app.cumulus.baseURL`.
- `app/mailers/NewsletterMailer.swift` — `campaign` takes the loaded attachments and passes `MailAttachments` to the template.
- `app/jobs/SendNewsletterJob.swift` — loads the newsletter's attachments once, before the subscriber loop, through `app.cumulus.attachments`.
- `app/controllers/admin/NewslettersController.swift` — `preview` loads attachments through `req.attachments` and passes them.
- `app/views/newsletter_mailer/campaign.html` — new `attachments: MailAttachments` prop, handed to the three `<NewsletterMailerContent>` uses.
- `app/views/components/newsletter_mailer/content.html` — new prop; `<RichText html={ newsletter.bodyHTML } attachment={ attachments.figure } />`.
- `app/models/ImageVariant.swift` — doc comment only: `.digest` now also serves newsletter body images.
- `app/models/Post+Sanitizer.swift` — doc comment only: drop "Pages and newsletters share it but expand no attachment yet".
- `Tests/AppTests/BodyAttachmentsTests.swift` — new page and feed cases (below).
- `Tests/AppTests/NewsletterAttachmentsTests.swift` (new) — mail and preview cases, own database.
- `Tests/AppTests/FeedTests.swift` — four `FeedItem.items(…)` calls gain the two arguments (mechanical).
- `Tests/AppTests/EmailSettingsTests.swift` — the `campaign(…)` helper at line 288 passes an empty `MailAttachments` (mechanical).
- `bin/demo-m1` — one new check after the `/feed` row: the seeded diagram is in the feed at an absolute URL. No seed-count line changes.
- `README.md` — Pages, the feed paragraph and the newsletters paragraph say body images are expanded and how (absolute URLs; mail uses the PNG/JPEG `.digest` variant). Line 814 (`content_html` … not expanded) stays true and stays.

cumulus (this worktree):

- `docs/plans/issue-546.md` — this plan.
- `docs/issues/m5/README.md` — tick the `#546` box (line 505) with the prose-swift PR number; add an unticked box for any follow-up the owner asks to be filed (see Non-Goals).

**Shared conflict spots.** Not touched: `app/config/configure.swift`,
`app/config/routes.swift`, `Tests/AppTests/SeedsTests.swift`, the seeds,
`AdminLayoutTests`, `AdminPostsViewTests`, the registered-jobs pin. No new
model, job, route or sidebar link. Touched: `README.md` (three short
paragraph edits in existing sections) and `bin/demo-m1` (one added check,
away from the seed-count line). Keep both edits small so parallel ports
merge cleanly.

## Order of Operations

Step 0. In the prose-swift worktree, `git fetch origin` and rebase
`issue-546-attachments` on `origin/master` if it moved from `f9e5ef0`. A
fresh worktree lacks the git-ignored `app/assets/builds/tailwind.css`;
`PagesControllerTests` fails without it, so run `bin/setup` (or build the
CSS as the README says) before the first test run. Confirm `which vips`
prints a path (it is `/opt/homebrew/bin/vips` on this Mac); nothing new in
this plan needs vips, but the existing variant suites then run instead of
skipping.

**Phase 1: the shared loader and URLs** (`ProseAttachments.swift`).

1.1 Add the store-based loader and make the request one a wrapper. The two
existing callers (`PostsController.swift:103`,
`AdminPostsController.swift:174`) do not change.

```swift
/// Every `blob` reference in `bodies`, kept only when its original exists
/// in public storage. Works from a job: it needs no request.
static func load(for bodies: [SafeHTML], store: AttachmentStore) async -> ProseAttachments

static func load(for body: SafeHTML, req: Request) async -> ProseAttachments {
    await load(for: [body], store: req.attachments)
}
```

The body of the loop is today's loop, unchanged: `RichText.attachments(in:)`,
`where reference.kind == .blob`, `Attachment(rebuiltFrom:)`,
`await store.exists(image)`. This is the single guard against forged and
private keys. Do not add a second way to obtain an `Attachment` from an
element.

1.2 Add `ImageURLs`, the figure's two URL attributes, relative or absolute:

```swift
/// A body image's `src` and `srcset`: paths on a page, absolute URLs
/// where the reader is not on the site (the feed).
struct ImageURLs: Sendable {
    let src: String
    let srcset: String
    init(_ image: Attachment, on baseURL: BaseURL?)
}
```

With `baseURL == nil`: `src` is `image.url(ImageVariant.column).description`
and `srcset` is `image.srcset([ImageVariant.card, .column, .retina])`, so
the post page's bytes do not change. With a `baseURL`: `src` is
`baseURL.absolute(image.url(ImageVariant.column))` and `srcset` is, for each
of `.card, .column, .retina`,
`"\(baseURL.absolute(image.url(v))) \(v.transform.width)w"` joined with
`", "`.

1.3 `blob_figure.html` header becomes
`@template(image: Attachment, urls: ImageURLs, caption: String?, alt: String?)`
and the `<img>` uses `src={ urls.src } srcset={ urls.srcset }`. Everything
else stays. `web(_:)` passes `ImageURLs(image, on: nil)`.

Verify: build, then `swift test --filter BodyAttachmentsTests` and
`--filter AdminPostPreviewTests` and `--filter SeedsTests` pass with no
test edited. They pin the exact `<img …>` line, so this proves 1.2 and 1.3
changed no byte on the existing pages.

**Phase 2: pages.**

2.1 `PagesController.show`: find the page, then
`let attachments = await ProseAttachments.load(for: page.bodyHTML, req: request)`,
and render `PagesShow(page: page, attachments: attachments)`.

2.2 `pages/show.html`: header `@template(page: Page, attachments: ProseAttachments)`.
The guard becomes `@if !page.bodyPlain.isBlank || !attachments.images.isEmpty`.
The body line becomes
`<RichText html={ page.bodyHTML } attachment={ attachments.web } />`.

Verify: the new page tests of the Test Strategy, and the whole of
`PagesControllerTests` unchanged (its "body once" and "blank body" tests
still pass: `RichText` copies a body with no attachment element verbatim,
`Sources/CumulusView/RichText.swift:163-168`).

**Phase 3: the feed.**

3.1 `ProseAttachments` gains the feed expansion:

```swift
/// The feed's expansion: the page's figure with absolute URLs.
func feed(_ attachment: RichText.Attachment, on baseURL: BaseURL) -> (any Template)?
```

Same lookup as `web(_:)` (kind, id, key, `images[key]`), returning
`BlobFigure(image:urls: ImageURLs(image, on: baseURL), caption:alt:)`. Share
the lookup in one private function so the two cannot drift.

3.2 `FeedItem.items` gains two required parameters,
`attachments: ProseAttachments` and `baseURL: BaseURL`. `content` for an
anonymous-viewable post becomes

```swift
RichText(html: post.bodyHTML) { attachments.feed($0, on: baseURL) }.renderedHTML()
```

and stays `nil` for a gated post. No default values: ADR 0075 warns that a
consumer that forgets the closure serves an empty element, and a default
would let a caller forget.

3.3 `FeedsController.index`: after loading `posts`,

```swift
let bodies = posts.filter { $0.isViewable(by: .anonymous) }.map(\.bodyHTML)
let attachments = await ProseAttachments.load(for: bodies, store: request.attachments)
```

and pass `attachments` and `request.application.cumulus.baseURL` to
`FeedItem.items`. Gated bodies are filtered out **before** the load, so
their keys are never looked up or rendered. Update the doc comments on
`FeedItem.content` and the controller.

3.4 `FeedTests.swift`: the four `FeedItem.items(…)` calls add
`attachments: ProseAttachments(), baseURL: try BaseURL("http://prose.test")`
(use the suite's existing base constant if it already has one as a
`BaseURL`). No expected output changes.

Verify: `swift test --filter FeedTests` and `--filter FeedsControllerTests`
pass with no expectation edited (both have byte-for-byte feed pins; they
prove a body without attachments is unchanged), then the new feed tests.

**Phase 4: newsletter mail.**

4.1 `ProseAttachments.swift` gains the mail value. A struct with a method,
because a template passes `attachment={ attachments.figure }` exactly as
`posts/show.html` passes `attachments.web` today (a known-good shape):

```swift
/// A body's loaded images for one mail: each at the absolute URL of the
/// mail-safe variant (cumulus ADR 0075 decision 10).
struct MailAttachments: Sendable {
    var loaded: ProseAttachments
    var baseURL: BaseURL
    func figure(_ attachment: RichText.Attachment) -> (any Template)?
}
```

`figure` uses the shared lookup of 3.1 and returns

```swift
MailerBlobFigure(
    image: image, src: baseURL.absolute(image.url(ImageVariant.digest)),
    width: min(attachment.width ?? 536, 536), caption: attachment.caption, alt: attachment.alt)
```

536 is the content column of all three newsletter templates (600 wide less
2 × 32 padding), the same number `digest_mailer/digest.html:17` uses; the
1072 variant is its 2× image. `attachment.width` is the element's stored
width (digits only, typed `Int?`), so a small image is not stretched.

4.2 New `app/views/components/mailer/blob_figure.html`:

```html
@template(image: Attachment, src: String, width: Int, caption: String?, alt: String?)
<figure style="margin: 16px 0;">
  <img src={ src } alt={ alt ?? "" } width={ width } style="display: block; max-width: 100%; height: auto; border: 0;">
  <figcaption style="margin-top: 8px; font-size: 13px; line-height: 1.4; color: #71717a; text-align: center;">
    @if let caption {
      { caption }
    } @else {
      { image.filename } { image.byteSize.humanSize }
    }
  </figcaption>
</figure>
```

No `srcset`, `sizes`, `loading`, `decoding` or `class` (decision 10; mail
has no stylesheet). The caption fallback (filename and size) is what
`_blob.html.erb` prints, kept for parity. If `width={ width }` with an
`Int` does not compile in an attribute, write `width={ "\(width)" }`.

4.3 `components/newsletter_mailer/content.html`: header
`@template(newsletter: Newsletter, settings: NewsletterEmailSettings, attachments: MailAttachments)`;
body line
`<RichText html={ newsletter.bodyHTML } attachment={ attachments.figure } />`.

4.4 `newsletter_mailer/campaign.html`: header gains
`attachments: MailAttachments`; each of the three
`<NewsletterMailerContent … />` passes `attachments={ attachments }`.

4.5 `NewsletterMailer.campaign` becomes
`campaign(_ newsletter:, to subscriber:, attachments: ProseAttachments, now:)`
and builds `MailAttachments(loaded: attachments, baseURL: baseURL)` for the
template. The text part is unchanged.

4.6 `SendNewsletterJob.perform`: once, before the audience loop,

```swift
let attachments = await ProseAttachments.load(
    for: [newsletter.bodyHTML], store: app.cumulus.attachments)
```

and pass it to every `mailer.campaign(…)`. One stat per image per job, not
per subscriber.

4.7 `Admin.NewslettersController.preview`: load with
`ProseAttachments.load(for: newsletter.bodyHTML, req: req)` and pass
`MailAttachments(loaded:baseURL: req.application.cumulus.baseURL)`.

4.8 `EmailSettingsTests.campaign(…)` (line 288) passes
`attachments: MailAttachments(loaded: ProseAttachments(), baseURL: Self.baseURL)`.

Verify: `swift test --filter NewslettersTests` and
`--filter EmailSettingsTests` pass with no expectation edited (the campaign
pin at `NewslettersTests.swift:681` proves a body without attachments is
unchanged), then the new mail tests.

**Phase 5: docs, demo, gates.**

5.1 Doc comments in `ImageVariant.swift` and `Post+Sanitizer.swift`; the
three README paragraphs.

5.2 `bin/demo-m1`: after `cp "$SCRATCH/body" "$SCRATCH/feed.xml"`, add a
check that `feed.xml` contains the seeded diagram
(`/posts/diagramming-the-request-cycle`, a public seeded post whose body
holds the image) at an absolute URL: a match for
`<APP_URL origin>/uploads/[0-9a-f]{32}/limit-w768-webp80\.webp`, and no
`/uploads/` occurrence that is not preceded by that origin. Read the real
`feed.xml` first to see how the text is escaped inside `content:encoded`
and write the `grep` against what is there; do not guess the escaping. Use
the script's existing origin variable. `fail` with a clear message
otherwise, and extend the summary `echo` on the feed line.

5.3 Gates, in this order, each through the M5 throttle
(`/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <label> <command>`):

- prose-swift `bin/check` (format lint, build with tests, full test run)
  with a reachable Mongo (`CUMULUS_TEST_MONGO_URL`); vips is installed, so
  say in the PR that the variant suites ran.
- Linux: from the cumulus worktree,
  `bin/linux-check --app /Users/nwwatson/Projects/full-stack-vapor/prose-swift-546`
  (`swift:6.4-noble`). The new tests need no vips; the container's test
  image has no `libvips-tools`, so the vips-gated suites skip there. State
  that in the PR.
- `bin/demo-m1` in prose-swift: the production image (which does install
  `libvips-tools`) is built and driven; the new feed check runs there. This
  is the Linux proof that the absolute URL is in the served feed.
- cumulus `bin/check` for the docs PR. Only `docs/` changes, so it takes
  the docs-only fast path; say so in the PR body.

5.4 Delivery: one prose-swift PR (body: the three consumers, the
divergences listed under Understanding 2, 3 and 6, gate results, the
cumulus SHA built against, the Owner manual checks as a checklist). One
cumulus PR: this plan and the ledger tick, `Closes #546`.

## Test Strategy

Swift Testing, real MongoDB (suites skip cleanly when it is unreachable,
with the existing
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }`
and `.testDatabases` traits), real storage under a temporary root. No vips
is needed: nothing fetches a variant; the tests read URLs in rendered
output. `TestImages.png` is the app tests' own
(`Tests/AppTests/Support/TestImages.swift`). Reuse
`BodyAttachmentsTests.element(key:caption:)` to build the element, and pass
every body through `HTMLSanitizer.post.sanitize` as a save would.

**`BodyAttachmentsTests`** (existing suite, `PostsTestDatabase.withApp`,
which already calls `configureTemporaryRoot(variants: ImageVariant.self)`
and drops `Page` and `Post`). Add a `insertPage(_:on:)` helper beside
`insertPost` (`Fixtures.page(… status: .published, publishedAt: HTTP.base …)`).

Pages:
- `pageRendersAFigure`: a published page whose body names a stored image.
  `GET /<slug>` has, in order, `<p>Before</p>`, the exact
  `<figure class="attachment attachment--preview attachment--png">`, the
  exact `<img src="/uploads/<key>/limit-w768-webp80.webp" srcset="… 400w, … 768w, … 1536w" sizes="(max-width: 768px) 100vw, 768px" alt="A board" loading="lazy" decoding="async">`
  line the post test pins, the escaped caption, `<p>After</p>`; and no
  `action-text-attachment`.
- `imageOnlyPageRendersItsFigure`: body is the element alone, `bodyPlain`
  blank; the page has `static-page__content` and the figure.
- `pageWithForgedOrPrivateKeyRendersNothing`: one page with a well-formed
  key that names no file, one with a `storePrivate` key. Neither has
  `<figure`, the caption text or `action-text-attachment`; an image-only
  page with a forged key has no `static-page__content` either.

Feed:
- `feedCarriesTheImageAtAbsoluteURLs`: a public post with a stored image.
  Parse `GET /feed` with the suite's XML helper (as `FeedTests` does) and
  read the item's `content:encoded` text. It contains
  `<img src="http://prose.test/uploads/<key>/limit-w768-webp80.webp"` and
  the three `srcset` entries each starting `http://prose.test/uploads/<key>/`.
  **Absolute-only assertion:** in the whole response, the count of
  `/uploads/` equals the count of `http://prose.test/uploads/`. No
  `action-text-attachment`. Send the request with `Host: evil.example` and
  `X-Forwarded-Proto: https` as `FeedsControllerTests` line 101 does: the
  origin is still `http://prose.test` (it comes from `APP_URL`).
- `feedExposesNoPrivateOrForgedImage`: a public post whose body references
  a `storePrivate` key and a forged key, each with a distinct caption. The
  feed contains neither key, neither caption, no `<figure` (escaped or
  not) and no `/uploads/`; the paragraphs around the elements are still
  there.
- `gatedPostImageStaysOutOfTheFeed`: a members-only post and a paid-only
  post, each with a **public** stored image in the body. Their items have
  no `content:encoded`, and the response contains neither image key
  anywhere.

**`NewsletterAttachmentsTests`** (new file and suite, `.serialized`,
database `prose_swift_newsletter_attachments_test`). Use
`NewslettersTestDatabase.withApp` and, first thing in each body, call
`try app.cumulus.attachments.configureTemporaryRoot(variants: ImageVariant.self)`
(that helper does not configure a temporary root; a second `configure`
replaces the root, and without it files land in the repository's
`storage/`). Store the newsletter as `NewslettersTests.stored` does, set
`bodyHTML` to the sanitized body and `save`.

- `campaignMailCarriesTheImage`: one confirmed subscriber;
  `Newsletter.send` then `queue.performEnqueued()`; read the mail from the
  recording outbox. `mail.html` contains
  `<img src="http://prose.test/uploads/<key>/limit-w1072-mail.png"`, the
  escaped caption, and `alt="A board"`. It contains no `srcset`, no
  `loading=`, no `decoding=`, no `.webp`, no `action-text-attachment`.
  **Absolute-only assertion:** the count of `/uploads/` equals the count of
  `http://prose.test/uploads/`. The text part is unchanged in shape (title,
  body text, footer) and has no `/uploads/`.
- `mailSafeFormatForAWebPOriginal`: build the element with
  `content-type="image/webp"` for a stored WebP original and assert the URL
  ends `limit-w1072-mail.png`. Only if the app's `TestImages` has WebP
  bytes; if it has none, cover the format in a unit case instead:
  `MailAttachments.figure` over an `Attachment` decoded from JSON with
  `"contentType":"image/webp"` (the `DigestsTests.featuredImage` idiom)
  renders a `.png` URL. Do not add image bytes just for this.
- `campaignMailExposesNoPrivateOrForgedImage`: the body references a
  `storePrivate` key and a forged key with distinct captions. The sent
  `mail.html` contains neither key, neither caption and no `/uploads/`;
  the surrounding paragraphs are present; the mail is still sent (one
  delivery row).
- `storedWidthCapsAt536`: an element with `width="2"` gives `width="2"`;
  one with `width="1600"` gives `width="536"`. Render
  `MailAttachments.figure` directly; no database needed (may sit in a
  small Mongo-free suite in the same file).
- `previewShowsTheImage`: signed in, `GET /admin/newsletters/<id>/preview`
  contains the same absolute `limit-w1072-mail.png` `<img>`; with a
  private key it contains no `/uploads/`.

**Existing tests that must pass unedited** (they prove nothing regressed
for bodies without attachments, and that the post page's bytes are the
same): `BodyAttachmentsTests` (existing four), `AdminPostPreviewTests`,
`PostsViewTests`, `SeedsTests`, `PagesControllerTests`,
`FeedsControllerTests` (byte-for-byte feed), `NewslettersTests` (campaign
pin, script-tag test, preview tests), `DigestsTests`.

**Existing tests that change, and why that is not a regression:**
`FeedTests` (four `FeedItem.items` call sites) and `EmailSettingsTests`
(one helper) gain required arguments. Signatures only; no expected output
changes.

No golden files: no template-compiler behaviour changes. No generator
changes, so no `CUMULUS_GENERATOR_BUILD` run.

Mutation checks worth running by hand before the PR (state the result in
the PR body): remove the `exists` check from `load` and confirm the three
"private or forged" tests fail; drop the `isViewable` filter in
`FeedsController` and keep `FeedItem`'s own gate, and confirm
`gatedPostImageStaysOutOfTheFeed` still passes (the item gate alone hides
the body) — then note that the filter is defence in depth plus saved
stats, not the only gate; pass `nil` as the feed's base URL and confirm the
absolute-only assertion fails.

## Owner manual checks

There is no body-image upload UI until #255, so use the seeded image:
open the seeded post "Diagramming the request cycle" in the admin, copy its
`<action-text-attachment …>` element from the "Body (HTML)" textarea.

1. **Page.** Paste the element into a page's body, publish, open
   `/<slug>`: the figure shows with its caption, as on the post.
2. **Feed.** Open `/feed` in a feed reader (or view the source): the
   seeded post's item shows the diagram; its URL starts with `APP_URL`.
3. **Newsletter preview.** Paste the element into a draft newsletter's
   body, open Preview in each of the three templates: the image fits the
   column and the caption sits under it.
4. **Newsletter mail.** Send that newsletter to yourself with the
   development mail delivery; open the `.eml` or the received mail in a
   real client: the image loads from `APP_URL` as PNG, not WebP.
5. **Nothing leaks.** Change one hex digit of the key in the page and the
   newsletter: the figure disappears and nothing else is left in its place.

## Non-Goals

- **#605** (re-fetching X/YouTube embeds whose oEmbed fetch came back
  empty). Separate issue; touch no embed code.
- **Gallery variants and the gallery branch of the figure (#255).** No
  `inGallery`, no 800-wide variant, no new `ImageVariant` case.
- **X and YouTube expansion in mail** (ADR 0075 decision 10's thumbnail
  and blockquote). Those kinds are not stored as attachment elements yet.
- **Other body consumers the issue does not name:** the admin newsletter
  show page's "Content Preview" (`app/views/admin/newsletters/show.html:28`),
  the REST API and MCP `content_html` (`app/helpers/PostJSON.swift:61`,
  README line 814 documents it), and ActivityPub
  (`app/services/activitypub/ActivityPubDocuments.swift:192`, which has a
  TODO). Do not add closures there "while here". See Open questions.
- **Making other relative URLs in a feed body absolute** (links, plain
  `<img>`). Prose does not; only attachment images are in scope.
- **Attachment captions in plain text** (`bodyPlain`, the mail's text
  part). ADR 0075 decision 10 records that as a planned loss.
- **Pre-building the mail variant** before a send, or any change to
  variant building.
- **A cumulus `srcset(_:baseURL:)`** or any other framework change.
- **Seeding** an image into a page or a newsletter. Seed counts and
  `SeedsTests` stay as they are.
- **Renaming `ImageVariant.digest`**. ADR 0075 names it for this use.
- **Removing `load(for:req:)`** or changing its two callers.
- Changing `FeedItem` into template props (the cumulus#166 note in its doc
  comment). Unrelated cleanup.

## Risks

- **Template header types.** `blob_figure.html` and the two newsletter
  templates name app types (`ImageURLs`, `MailAttachments`), which is the
  same shape as `ProseAttachments` in `posts/show.html` today. `BaseURL`
  is deliberately kept out of template headers (it lives inside those
  structs) so no template needs a new import. If the compiler refuses a
  header anyway, stop and report; do not restructure around it silently.
- **Byte-for-byte pins.** The post page, the feed and the campaign mail
  have exact-output tests. Phase 1 and the `RichText` fast path are
  designed to change no byte for existing content; the "must pass
  unedited" list is the check. If one of those fails, the change is wrong,
  not the test.
- **The first open of a campaign builds the 1072 variant.** Many
  recipients opening at once queue behind cumulus's variant builder (its
  slot queue, #535). Expected; noted so nobody is surprised by a slow
  first image. Not addressed here.
- **A sent mail points at `/uploads/<key>/…` for ever.** Purging the image
  later breaks old mails, as in Prose.
- **Variant registration.** `/uploads/` serves only registered variants.
  The mail uses `.digest`, already registered; do not add a transform that
  is not a case of `ImageVariant`.
- **Storage in the newsletter tests.** `NewslettersTestDatabase.withApp`
  configures no temporary root. Forgetting the `configureTemporaryRoot`
  call writes test files into the repository's `storage/`.
- **Parallel ports.** `README.md` and `bin/demo-m1` are edited by sibling
  worktrees (`prose-swift-470`, `-477`, `-549`). Rebase before the PR and
  re-run the demo if `bin/demo-m1` conflicted.
- **`FeedItem.items` is sync** and now renders up to 20 bodies through
  `RichText`. A body with no attachment takes the verbatim fast path, so
  the cost is one byte scan per body.

## Complexity Assessment

**medium** — the label is right. About 14 small source edits and one new
component in one app, three consumers that all reuse #450's loader and
cumulus APIs that already exist, no framework change, no new model, job or
route; the care is in the exposure rules and in keeping three sets of
byte-exact pins green.

## Open questions for the owner

1. **Other consumers.** The admin newsletter show page, the API/MCP
   `content_html` and ActivityPub still print a `blob` element as nothing
   (API and ActivityPub document it). Fold the admin show page in here
   (about three lines plus a test), or file one follow-up port issue for
   all three? The plan assumes a follow-up.
2. **Mail caption fallback.** With no caption, Prose prints the filename
   and size under the image, and the plan keeps that in mail. Would you
   rather a captionless mail image have no `figcaption`?
3. **Feed image format.** The plan keeps Prose's WebP with `srcset` in the
   feed, made absolute. If you want the feed to use the mail-safe single
   image instead, it is a one-line change in `feed(_:on:)`.
4. **Framework spelling for an absolute `srcset`.** Composed in app code
   from public API here. Worth a small cumulus issue, or leave it?
