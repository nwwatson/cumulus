# Issue #450: Port: featured image upload and its responsive WebP variants (post page, OG, related posts, digest)

Planned 2026-12-16 against cumulus master `977ea6b`, prose-swift master
`f1b54a0` (worktree `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-450`,
branch `issue-450-featured-image`) and prose-rails `c176ff7`.

## Understanding

Posts get a real featured image. `Post.featuredImagePath: String?` becomes
`Post.featuredImage: Attachment?` (ADR 0069). The admin post form gains a
file field in the drawer's settings; choosing a file saves at once through
autosave. Every place that prints the image serves a registered variant:
the post page and admin preview (`srcset` 400/768/1536 WebP, `src` 768),
OG/Twitter/JSON-LD (1200 WebP, absolute), related posts (400×225 fill,
original format) and the digest mail (1072, `.mailSafe`, absolute).
Deleting a post purges its image. The `uploads` volume moves to
`/app/storage` and the runtime image gains `libvips-tools`.

All the work is in prose-swift, plus one cumulus PR (this plan, ledger
ticks, `Closes #450`). Two things stand in the way and are named here so
nobody finds them half-way:

**Blocker A: #438 is not merged.** Until it is, a variant URL serves the
original in development and testing and 503 everywhere else (ADR 0082
decision 12). Six acceptance criteria need real variants. Steps marked
**[needs #438]** below cannot be finished, and the prose-swift PR cannot
merge, before #438 is on cumulus master.

**Blocker B: a framework gap (G1).** `RenderedForm` (CumulusTesting)
throws `.unsupported` for a form with `enctype="multipart/form-data"` and
for any named `<input type="file">` that belongs to the form
(`Sources/CumulusTesting/RenderedForm.swift:371-374` and `:381`; #436's
plan lists "teaching `RenderedForm` to read multipart forms" as a
non-goal). The post form must gain both. Eight or more existing
prose-swift tests read `post_form` through `RenderedForm`
(`AdminPostsFormTests.swift:79,98,146,157,168,237`,
`AdminPostsVisibilityTests.swift:40`, and helpers in the autosave and tags
suites). They would all throw. Rewriting them to hand-pick fields is the
workaround prose-swift's one rule forbids. See "ADR Coverage" for the
proposed issue. Phase 4 (the form) waits for it; phases 1-3 and 5 do not.

Where the issue text and the accepted ADRs disagree, the ADRs win (the
issue's own last section says so). The readings this plan is written
against:

1. **The API sketch in the issue is superseded.** There is no
   `FeaturedImage` enum of widths, no `context.variantURL`, no `FormFile`.
   It is `enum ImageVariant: AttachmentVariant`, `image.url(ImageVariant.column)`,
   `image.srcset([ImageVariant.card, .column, .retina])`, and
   `Post.Draft.featuredImage: UploadedFile?` (ADR 0069 "The app
   developer's code", ADR 0082 decision 9).
2. **"An image over the size cap is refused: 422" is two answers.** A body
   over the route's 10 MiB limit is **413**, answered by the framework
   before any filter or action (ADR 0069 decision 4). An image over 40
   megapixels is **422** with a field error (decision 8). Both keep the old
   image. The test pins each. The issue's "422" for the byte cap is wrong.
3. **Body images are in scope, narrowly.** The issue's "Out of scope" says
   images inside the body wait for #255, but its ADR section adds
   "`BlobFigure` and `ProseAttachments` loader, plus `contain: paint`",
   ADR 0075 assigns "T1 with a private file" and the `contain: paint`
   check to #450, and #496 says `.post` gains `.blob` "in #450 for
   images". The pulling need is real: once storage is configured,
   `AttachmentMiddleware` owns `/uploads/` and never falls through
   (`AttachmentMiddleware.swift`, the first `guard`s), so the seeded
   inline `<img src="/uploads/inline-diagram.png">` would 404. This plan
   ports the `.blob` kind only, on the post page and the admin preview
   only, with no gallery branch (phase 5). Uploading an image *into* a
   body stays with #255. **Flagged for the owner:** if this reading is
   wrong, drop phase 5 and seed the inline image as a plain
   `<img src="/uploads/<key>/original.png">`.
4. **The other seeded `/uploads/` images.** The three avatars and the
   default OG image are held by `Identity.avatarPath` and
   `SiteSetting.defaultOGImagePath`, whose move to `Attachment?` belongs
   to #449 and #447 (both open, both being worked in sibling worktrees).
   They cannot stay as flat files for the same reason as point 3. In #450
   the seeds store all six images through `attachments.store`; for the
   avatar and OG fields, which are still strings, the seed writes the
   stored original's path (`attachment.url.description`,
   `/uploads/<key>/original.png`). #449 and #447 change the field types
   later. If either has merged first, assign the `Attachment` instead.
5. **The autosave script is shared with the pages editor**, whose route
   takes no uploads (multipart there is 415). So the script cannot post
   `FormData` unconditionally as Prose does. It posts `FormData` when the
   form's `enctype` is `multipart/form-data` and `URLSearchParams`
   otherwise. A port divergence, recorded in the script's comment.
6. **A refused upload must not be retried.** Prose's script retries every
   failed save after 5 s. Prose never refuses a file; the port does (422,
   413), and a retry would re-upload the same file for ever. On 413 or 422
   the script clears the file input and shows the message, then retries
   the rest. A port divergence caused by owner decision 2 (raster only).
7. **Prose's "a non-image blob falls back to the original"** for the OG
   image is dead code here: every `Attachment` is raster (ADR 0069
   decision 3).
8. **"The admin avatar is the WebP variant"** in the issue's ADR section is
   #449's, not this issue's.
9. **Prose has no server-side check and no remove button**; the port adds
   the check (owner decision 2) and still has no remove button.

Prose behaviour read from source, not the issue's summary:
`app/helpers/image_optimization_helper.rb` (whole file),
`app/views/admin/posts/_settings_fields.html.erb:96-110`,
`app/controllers/admin/posts_controller.rb:71-73`,
`app/javascript/controllers/autosave_controller.js:42-82`,
`app/views/posts/show.html.erb:37-41`, `app/views/posts/_related_posts.html.erb`,
`app/views/admin/posts/_preview.html.erb:30-34`, `app/mailers/digest_mailer.rb`.
The featured image appears nowhere else in Prose's public pages (not on
index cards, not in the feed).

## Milestone

M5 ("Rails Prose can be turned off"), track B, the end of the chain
01 → 09 → 10 → 23 (#428 → #436 → #437 → #450). The Prose need:
`has_one_attached :featured_image` (`post.rb:25`) with
`ImageOptimizationHelper`'s variants. Phase 5's need is the seeded inline
image, which the storage middleware would otherwise break.

## ADR Coverage

No new app-developer API is introduced by #450 itself. Everything it uses
is accepted:

- ADR 0069: `Attachment`, `AttachmentVariant`, `ImageTransform`,
  `acceptingUploads(upTo:)`, `UploadedFile`, `req.attachments.attach` /
  `purge` / `store`, the volume at `/app/storage`, `libvips-tools`.
- ADR 0082: `configure(root:variants:)`, `store(_:filename:accepting:)`
  with `Data`, the spec names in URLs, `configureTemporaryRoot(variants:)`,
  the pre-#438 variant branch, `CumulusCore.Attachment` in test files.
- ADR 0079: `TestBrowser.multipart(fields:files:)`, `uploads: 10mb` in the
  route table.
- ADR 0075: `HTMLSanitizer(embeds:attachments:)`, `AttachmentKind`,
  `RichText`, `Attachment(rebuiltFrom:)`, `req.attachments.exists(_:)`,
  `BlobFigure` / `ProseAttachments` as app code, `contain: paint`.

**Gap G1 needs /design-api (a short record extending ADR 0028).** Proposed
cumulus issue, to be filed before phase 4 starts:

> **Testing: `RenderedForm` reads a `multipart/form-data` form with a file
> input** (`kind:gap`, `area:core`, `needs-adr`, M5; found planning #450;
> #447, #448 and #449 hit it on their forms too).
> Proposed behaviour: `enctype="multipart/form-data"` is accepted; a
> named, enabled file input contributes no entry (what a browser's empty
> file part decodes to: `nil` for `UploadedFile?`); `entries` stay the text
> fields, ready for `TestBrowser.multipart(fields:)`; the form's enctype
> and the names of its file inputs are readable so a test can assert them.
> `text/plain` stays refused. `RenderedFormTests`' two refusal cases
> change.

The exact spelling is that ADR's to decide. Phase 4 is written so that
only the names in step 4.7 depend on it.

Two smaller things are app code, not gaps: the tiny image bytes
(`TestImages` is `package` on purpose; the app's tests read
`db/seeds/uploads/*.png` and build header-only files themselves), and the
"is vips here" test gate (see Test Strategy; re-check after #438).

## Files to Touch

All paths are in prose-swift unless prefixed `cumulus:`.

Configuration and deploy
- `app/config/configure.swift` — `try app.cumulus.attachments.configure(root: app.directory.workingDirectory + "storage/", variants: ImageVariant.self)` before `FileMiddleware`; fix the comment that says `public/` serves uploads.
- `app/config/admin_posts_routes.swift` — `.acceptingUploads(upTo: "10mb")` on `adminPosts`.
- `compose.yaml` — `uploads:/app/storage` and its comment.
- `Dockerfile` — `install -d -o 1000 -g 1000 /app/storage` replaces the `public/uploads` line; `libvips-tools` in the runtime `apt-get` **[needs #438 for the exact package list]**; comments.
- `.gitignore`, `.dockerignore` — `storage/` replaces `public/uploads/`.
- `bin/demo-m1` — the writable-directory assertion, the inline-image row and the `/uploads/og-default.png` row follow the new layout; one new row fetches the 768 variant and expects `image/webp` **[needs #438]**.
- `README.md` — Setup (`brew install vips`), Posts (featured image, limits, refusals), Seeds (`storage/`, reseed recipe), Deploy (volume, `libvips-tools`), the body-image note.

Model
- `app/models/ImageVariant.swift` (new) — `card`, `column`, `retina`, `og`, `related`, `digest` with ADR 0069's transforms. No avatar or gallery cases.
- `app/models/Post.swift` — `featuredImage: Attachment?` replaces `featuredImagePath`.
- `app/models/Post+Write.swift` — the `init(authorID:)` argument.
- `app/models/Post+Draft.swift` — `featuredImage: UploadedFile?`; doc comment (permit list now has `:featured_image`). `apply` does not touch the image.
- `app/models/Post+View.swift` — `ogImagePath(default:)`: the `.og` variant's path, else the site default.
- `app/models/Post+Destroy.swift` — `destroy(on:purging:)`: purge the image after the post's delete reports a removal.
- `app/models/Post+Sanitizer.swift` — `.post` gains `attachments: [.blob]`; `AttachmentKind.blob` (phase 5).

Controllers, views, script
- `app/controllers/admin/AdminPostsController.swift` — `create` and `update` save through `req.attachments.attach`; `destroy` passes the store; `preview` loads body attachments.
- `app/controllers/PostsController.swift` — `show` loads body attachments (phase 5).
- `app/views/components/responsive_image.html` (new) — the one `<img>` Prose's `optimized_featured_image_tag` writes; used by the post page and the preview.
- `app/views/posts/show.html` — the component; `RichText` for the body (phase 5).
- `app/views/admin/posts/preview.html` — the featured image block replaces the `TODO(cumulus#450)`; `RichText` (phase 5).
- `app/views/components/related_posts.html` — `image.url(ImageVariant.related)`.
- `app/views/components/post_meta_tags.html` — reads `post.ogImagePath(default:)` in its three places.
- `app/helpers/Schema.swift` — JSON-LD `image` is the absolute `.og` URL; fix the comment.
- `app/views/components/admin/post_settings_fields.html` — the label, current image and file input, where Prose has them (after "Table of Contents", before the meta description).
- `app/views/admin/posts/edit.html`, `new.html` — `enctype="multipart/form-data"` on `#post_form`.
- `app/javascript/controllers/autosave_controller.js` — `FormData` for a multipart form with empty files dropped; 413/422 handling.
- `app/mailers/DigestMailer.swift` — `imageURL(of:)` is the absolute `.digest` URL; the WebP skip and `TODO(M5)` go.
- `app/views/rich_text/ProseAttachments.swift`, `app/views/components/blob_figure.html` (new, phase 5).
- `app/assets/tailwind/components/_post-detail.css` — `contain: paint` on `.post-detail__content` (phase 5).

Seeds
- `app/seeds/DevUploads.swift` — `copy` and `path` go; a `store` helper reads `db/seeds/uploads/<name>` and stores it.
- `app/config/seeds.swift`, `app/seeds/DevData.swift`, `app/seeds/DevPosts.swift` — store each image only when its record is about to be inserted; the inline image becomes an attachment element.

Tests (`Tests/AppTests/`)
- `AdminPostsFeaturedImageTests.swift` (new, an `extension AdminPostsTests`).
- `FeaturedImageVariantTests.swift` (new, vips-gated) **[needs #438]**.
- `BodyAttachmentsTests.swift` (new, phase 5).
- `Support/Fixtures.swift` — `featuredImage:` parameter; `Fixtures.attachment(…)`; image byte helpers.
- `Support/AdminPostsTestDatabase.swift`, `Support/PostsTestDatabase.swift`, the seeds helper — `configureTemporaryRoot(variants: ImageVariant.self)` after `configureServices`.
- Pins that move: `PostsViewTests`, `PostsControllerTests`, `SchemaTests`, `ScopeTests`, `DigestsTests`, `SeedsTests`, `AdminPostsViewTests`, `AdminPostsFormTests`, `AdminPostPreviewTests`, `AdminPostsTests` (route table), `PostViewsTests` (`destroy` call), `PostSanitizerTests`, and any suite that prints the route table's filters column.

cumulus
- `cumulus: docs/plans/issue-450.md` — this file.
- `cumulus: docs/issues/m5/README.md` — tick "prose-swift: the `uploads` volume moves…" (about line 455) and "#450" (about line 473) with the prose-swift PR number; add boxes for G1 and the follow-up issue below.

## Order of Operations

Step 0 applies to both repos. Phases 1-3 and 5 can be built and tested
(except the vips-gated cases) before #438 and G1 land. Phase 4 needs G1.
Phase 6 needs #438.

**0. Ground state.**
1. `git -C /Users/nwwatson/Projects/full-stack-vapor/cumulus pull --ff-only` on `master` (prose-swift builds against that checkout). Record its SHA.
2. In `prose-swift-450`: `git fetch && git rebase origin/master`. Then check whether a sibling port landed first: `grep -rn "attachments.configure" app/config; ls app/models/ImageVariant.swift; grep -n "avatar\|defaultOGImage" app/models/Identity.swift app/models/SiteSetting.swift`. If `configure` or `ImageVariant` exists, extend it instead of creating it. If a path field is already `Attachment?`, the seeds assign the attachment (Understanding 4).
3. Check #438: `gh issue view 438 --json state` and `git -C ../cumulus log --oneline -5 -- Sources/CumulusCore/Storage`. If merged, read its PR body and re-check the list under "Risks → what to re-check when #438 merges" before writing any code that depends on it.
4. Check G1: is the issue filed and merged? If not filed, file it (text in "ADR Coverage") and tell the coordinator.
5. Start the private Mongo if it is not up: `docker run -d --rm --name mongo-450 -p 27040:27017 mongo:8`. Every test command below runs with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27040/prose_swift_test`.

**Phase 1: storage, the model, the seeds.**

1.1 `ImageVariant.swift` with the six cases. `configure.swift`: the
`configure(root:variants:)` line before `FileMiddleware`. `.gitignore`
and `.dockerignore`: `storage/`.

1.2 `Post.featuredImage: Attachment?`; fix `Post+Write.swift`'s
initializer. Build errors now list every reader of the old field; fix
them in phase 2, but make the tree compile first by updating
`Fixtures.post` (parameter `featuredImage: CumulusCore.Attachment? = nil`).

1.3 `Fixtures.attachment(key:filename:type:byteSize:)`: `Attachment` has
no public memberwise initializer, so build it by decoding JSON
(`{"key": "<32 hex>", "filename": …, "contentType": "image/png", "byteSize": …}`).
View, schema and mailer tests that need no file on disk use it. In test
files the type is written `CumulusCore.Attachment` (Swift Testing has its
own `Attachment`; ADR 0082 Consequences).

1.4 Test apps must not write under the repository. `configure` creates
nothing, but `store` and every multipart request (the spool is
`<root>tmp/uploads/`) do, and tests run with the package root as the
working directory. Call
`try app.cumulus.attachments.configureTemporaryRoot(variants: ImageVariant.self)`
right after `configureServices(app)` in `AdminPostsTestDatabase.withApp`,
`PostsTestDatabase.withApp` and `SeedsTests.withSeededApp`. After a full
test run, `git status --porcelain` and `ls storage` in the worktree must
show nothing new.

1.5 Seeds. `DevUploads.store(_ name:, with: AttachmentStore, from: directory) async throws -> Attachment`
reads `db/seeds/uploads/<name>` and calls
`store(_:filename:accepting: .images)`. `seeds(_:_:)` passes
`app.cumulus.attachments` down. `store` draws a random key each call, so
to keep "a second run changes nothing" each image is stored **only when
its record does not exist yet**: check `Post.where(\.slug == slug).exists(on:)`
(or the identity's handle, or any `SiteSetting`) first, store, then
`firstOrInsert` as today. `DevPosts.all` takes the stored attachments as
arguments rather than calling storage itself.
- The featured post: `featuredImage: <attachment>`.
- Avatars and the default OG image: `attachment.url.description` into the
  string fields (Understanding 4).
- The inline image: see 5.5. Until phase 5 is built, write it as
  `<img src="/uploads/<key>/original.png" …>` so phase 1 is testable alone.
- `DevUploads.copy` and `DevUploads.path` are deleted.

1.6 `SeedsTests`: the upload assertions change from "copied into
`public/uploads/`" to "every stored attachment exists":
`await app.cumulus.attachments.exists(_:)` for the featured image, and a
`GET` of each `/uploads/<key>/original.png` path answering 200
`image/png`; a second `db seed` leaves the file count under the temp root
unchanged (walk `<root>public/`); `defaultOGImagePath` and `avatarPath`
match `^/uploads/[0-9a-f]{32}/original\.png$`. `withSeededApp` still
points `app.directory` at a temp directory holding `db/seeds/uploads`.

Verify: `swift build --build-tests` compiles; `SeedsTests` pass.

**Phase 2: every reader of the image.**

2.1 `responsive_image.html`, `@template(image: Attachment, alt: String, cssClass: String)`:
```html
<img src={ image.url(ImageVariant.column) } srcset={ image.srcset([ImageVariant.card, .column, .retina]) } sizes="(max-width: 768px) 100vw, 768px" class={ cssClass } alt={ alt } loading="lazy" decoding="async">
```
`posts/show.html` uses it with `post-detail__featured-image-img`; the
admin preview uses it with `w-full rounded-lg` inside `<div class="mb-8">`
(Prose's `_preview.html.erb:30-34`), replacing the TODO comment.

2.2 `related_posts.html`: `src={ image.url(ImageVariant.related) }`; class,
alt and `loading="lazy"` as today (Prose sets no `decoding` here).

2.3 `Post.ogImagePath(default:) -> String?`:
`featuredImage?.url(ImageVariant.og).description ?? defaultPath`.
`post_meta_tags.html` calls it once (`og:image`, the `twitter:card` choice,
`twitter:image`). `Schema.swift`: `image = post.featuredImage.map { baseURL + $0.url(ImageVariant.og).description }`
(no site default there, as today and as `structured_data_helper.rb:18`).

2.4 `DigestMailer.imageURL(of:)`:
`post.featuredImage.map { baseURL.absolute($0.url(ImageVariant.digest)) }`.
Delete the WebP skip, the `http(s)://` branch and the `TODO(M5)`.

2.5 `Post.destroy(on:purging:)`: when `try await delete(on: db)` reports
a removal (ADR 0067), `await attachments.purge(featuredImage)`; then the
sweeps run as today, whatever the delete reported. Purging right after
the delete means a failing sweep cannot strand the file. Update the controller and `PostViewsTests.swift:331`.
Images inside the body are not purged (ADR 0069, out of scope).

2.6 Move the pins (see Test Strategy for which are expected to change).

Verify: full `swift test` green except the not-yet-written upload tests.

**Phase 3: the route and the controller.**

3.1 `adminPosts … .acceptingUploads(upTo: "10mb")`. `NestedResources(under: adminPosts)`
and the other values built on it keep compiling (`acceptingUploads`
returns `Self`). The versions, restore and preview routes stay at 1 MiB.

3.2 `Post.Draft.featuredImage: UploadedFile?`.

3.3 `update`:
```swift
let draft = try req.form(Post.Draft.self)
post.apply(draft)
try await post.keepKnownMailingLists(on: req.db)
try await post.keepKnownTags(on: req.db)
do {
    try await req.attachments.attach(draft.featuredImage, to: \.featuredImage, of: &post) {
        try await $0.save(on: req.db)
    }
} catch let failed as ValidationFailed<Post> { /* the existing .invalid(…, json:) */ }
```
The lookup through `Post.editable(by:)` stays the first line, so another
writer's post is a 404 before the file is looked at; the route wrapper
removes the spool file. `create` is the same with `$0.create(on:)`. The
notify and version calls after the save are untouched.

3.4 `destroy` calls `destroy(on: req.db, purging: req.attachments)`.

3.5 Write `AdminPostsFeaturedImageTests` (Test Strategy). These send
`TestBrowser.multipart` bodies and need neither G1 nor vips.

**Phase 4: the form and the script. [needs G1]**

4.1 `post_settings_fields.html`, after the "Table of Contents" checkbox:
```html
<div>
  <label class="block text-sm font-medium text-gray-900" for="featuredImage">Featured image</label>
  <div class="mt-2">
    @if let image = post.featuredImage {
      <div id="featured-image-preview" class="mb-3"><img src={ image.url } class="max-h-48 rounded-md"></div>
    }
    <input id="featuredImage" type="file" name="featuredImage" form="post_form" accept="image/jpeg,image/png,image/gif,image/webp" class="…Prose's classes…">
    <p class="mt-1 hidden text-xs text-red-600" data-autosave-target="fileError"></p>
  </div>
</div>
```
The preview is the original, as Prose's `image_tag post.featured_image`
(so it shows without vips). `accept` names the four types instead of
Prose's `image/*` (ADR 0069's form sample). No AI button (#467).

4.2 `enctype="multipart/form-data"` on `#post_form` in `edit.html` and
`new.html`. The Save button (a port-only keep) and Turbo then send the
file with `_method=patch` in the body, which the upload route reads.

4.3 `autosave_controller.js`:
- `handleChange` already saves at once for a file input; keep.
- In `save()`: if `form.enctype === "multipart/form-data"`, send the
  `FormData` after deleting every `File` entry with `size === 0`
  (Prose `:75-80`); otherwise build `URLSearchParams` as today. Replace
  the comment with one that says why the branch exists (the pages form
  posts to a route without uploads).
- Read `response.status` before `response.json()`. On 413 or 422: clear
  every file input the form owns (`form.elements`, which covers
  `form="post_form"` controls), write the message into the `fileError`
  target when there is one ("The image is larger than 10 MB." for 413;
  the JSON `errors` joined for 422) and unhide it. Then the existing
  error status and retry run, now without the file. A later successful
  save hides the message. Add `fileError` to `static targets`.
- `lib/request.js` needs no change: it leaves `Content-Type` unset for
  `FormData`, so the browser writes the boundary.

4.4 The 422 page (no-JS save of a refused file) re-renders with the
stored image, because `attach` restored the field.

4.5 Move `AdminPostsViewTests`' whole-document pins for the new and edit
pages (the settings block and the `<form>` line). Regenerate from rendered
output; do not hand-edit.

4.6 Manual check in a browser (`cumulus dev`): choose a file, watch the
status go Saving… → Saved, reload, see the image in the drawer and on the
post; choose a `.txt` renamed `.png`, see the message and no retry loop in
the network panel; edit the title of a page (`/admin/pages/…/edit`) and
see its autosave still send URL-encoded and save.

4.7 With G1's spelling: the existing `RenderedForm(…, id: "post_form")`
tests keep passing unchanged; add one assertion that the edit form is
multipart and owns the `featuredImage` file input, and that
`decode(Post.Draft.self)` gives `featuredImage == nil`.

**Phase 5: the seeded body image (ADR 0075, `.blob` only).**

5.1 `Post+Sanitizer.swift`:
`HTMLSanitizer(embeds: [.youTube], attachments: [.blob])` and
`extension HTMLSanitizer.AttachmentKind { static let blob = HTMLSanitizer.AttachmentKind("blob") }`.
`.xPost`, `.youTubeVideo` and `.remoteImage` are #452's and #255's.

5.2 `ProseAttachments` (images only): `load(for:req:)` collects
`RichText.attachments(in:)`, and for each `.blob` keeps
`Attachment(rebuiltFrom:)` only when `await req.attachments.exists(_:)`;
`web(_:)` returns `BlobFigure` for a known `.blob` and `nil` otherwise.
`RichText.Attachment` exposes the key as `id: String?`; look it up with
`AttachmentKey(id)`.

5.3 `blob_figure.html`: ADR 0075's component **without** the `inGallery`
branch and without `.gallery` (issue "Out of scope"; #255 adds both). The
figure class, the `card/column/retina` `<img>` with `sizes`, lazy, async,
`alt={ alt ?? "" }`, and the caption or filename-and-size fallback.
`humanSize` is a small app helper if `_blob.html.erb`'s
`number_to_human_size` output is ported; read that partial first.

5.4 `PostsController.show` and `Admin.PostsController.preview` load
`ProseAttachments` (only when the body will be rendered: `canView`), and
both templates render `<RichText html={ post.bodyHTML } attachment={ attachments.web } />`
in place of `{ post.bodyHTML }` (two places in `show.html`).

5.5 Seeds: the inline post's body holds
`<action-text-attachment sgid="blob:<key>" content-type="image/png" alt="A placeholder diagram" caption="A placeholder diagram." filename="inline-diagram.png" filesize="1213" width="640" height="360"></action-text-attachment>`
in place of the `<figure>`. Write it in the canonical form the sanitizer
stores: a `SeedsTests` case asserts
`HTMLSanitizer.post.sanitize(body.value) == body` for that post, so an
admin save does not change it. `bodyPlain` for that post loses the
caption sentence (ADR 0075 decision 10: a caption is not plain text);
adjust the seed's `plain:` and word count.

5.6 `_post-detail.css`: `contain: paint` on `.post-detail__content`, with
a comment naming ADR 0075 decision 8. The admin preview's body container
gets the same through a class or a Tailwind arbitrary property. **Named
check (ADR 0075 check 4), recorded in the PR:** open the seeded
inline-image post, a post with a wide code block and a post with a table
of contents, at a narrow and a wide window; nothing that showed before is
clipped. If a full-bleed style is clipped, stop and report rather than
dropping the rule.

5.7 Tests: `BodyAttachmentsTests` (Test Strategy), `PostSanitizerTests`
gains "a `blob` reference is kept, an `x_post` one is still stripped".

**Phase 6: variants, the image, the demo. [needs #438]**

6.1 Re-run step 0.3's re-check list. Pull cumulus master, rebuild.

6.2 `Dockerfile`: add #438's package list (ADR 0069 says `libvips-tools`)
to the runtime `apt-get install`; `install -d -o 1000 -g 1000 /app/storage`;
drop the `public/uploads` line; `public/` is now wholly read-only to uid
1000, so fix the two comments. Keep `COPY … /build/db/seeds ./db/seeds`.
`compose.yaml`: `- uploads:/app/storage` and a comment that originals,
variants and the upload spool live there (backup is #477).

6.3 `bin/demo-m1`: `touch storage/x` succeeds and `touch public/x` still
fails; the inline-image row expects `<figure class="attachment` (or the
`<img src="/uploads/` prefix); the `/uploads/og-default.png` row is
replaced by reading the featured post's page, taking its `src` URL and
fetching it, expecting 200 `image/webp`; and one check that `vips --version`
runs in the image as uid 1000.

6.4 `FeaturedImageVariantTests` (vips-gated).

6.5 Build the image and run the demo through the gate:
`/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 450-demo bin/demo-m1`.
Record the image size before and after `libvips-tools`.

6.6 The manual check the issue asks for, recorded in the PR: upload a
large JPEG (over 1536 px wide), open the post in a narrow and a wide
window with the network panel open, and note which `limit-w…` file each
loaded.

**Phase 7: gates and delivery.**

7.1 README (sections listed in Files to Touch). The reseed recipe becomes
"drop the development database, `rm -rf storage`, prepare, seed". Say that
an existing development database must be reseeded (old paths 404) and that
a compose volume created before this change holds stale flat files
(`docker compose down -v`; nothing was ever in production).

7.2 prose-swift gate:
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27040/prose_swift_test /Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 450-check bin/check`.
State in the PR whether vips was present (so whether the gated suite ran
or skipped) and where the variant tests did run.

7.3 prose-swift PR (one): body lists the divergences of Understanding 2-6,
the manual checks, the demo transcript lines, the cumulus SHA built
against.

7.4 cumulus PR: this plan, the two ledger ticks with the prose-swift PR
number, boxes for G1 and the follow-up below; `bin/check` through the
gate script; `Closes #450`.

7.5 File the follow-up port issue (not built here): "Port: expand body
attachments in pages, the feed's `content:encoded` and the newsletter
mail" (ADR 0075 Consequences: every HTML consumer needs a closure; until
then a `blob` element there renders nothing).

## Test Strategy

Swift Testing in prose-swift's `AppTests`, against a real MongoDB: the
private container `mongo-450` on port 27040
(`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27040/prose_swift_test`).
Mongo suites keep their `.enabled("MongoDB unreachable …")` gate. Storage
is the framework's temp root (`configureTemporaryRoot(variants:)`), never
a mock and never the repository. Heavy runs (`bin/check`, `swift test`,
image builds) go through
`/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <label> <cmd…>`.
No template-compiler goldens and no generator tests change.

Test images: real PNGs from `db/seeds/uploads/` read through `#filePath`
(`featured-harbour.png` is 960×540); a header-only PNG declaring
7000×6000 (signature plus `IHDR`, built in the test) for the pixel cap;
`"hello"` bytes named `x.png`, `%PDF-1.4…` and an `<svg …>` document for
the refusals.

**`AdminPostsFeaturedImageTests`** (`extension AdminPostsTests`, so it
shares the serialized suite and `AdminPostsTestDatabase`); no vips needed:
- `uploadSavesTheImage`: multipart PATCH as the autosave sends it (`Accept: application/json`, `X-CSRF-Token`), answer 200 with `{slug,url,edit_url}`; the stored post has `featuredImage` with `contentType == .png`; `GET` of its original is 200 `image/png`; the edit page then shows `#featured-image-preview` and the file input.
- `uploadOnCreate`: multipart POST to `/admin/posts` stores the image on the new post.
- `emptyFileFieldKeepsTheImage`: a second multipart save with an empty file part (`filename=""`, zero bytes) and one with no file part both leave `featuredImage` equal and the file on disk.
- `everyFieldSavesThroughMultipart`: the same field list the URL-encoded autosave test sends, including two `tagIDs[]`, two `mailingListIDs[]`, the checkbox pair, `publishedAt` and a body with `\r\n`, sent as multipart; the stored post equals the one the URL-encoded request stores. The existing URL-encoded autosave tests stay as they are (the criterion's "URL-encoded path keeps working").
- `replacingPurgesTheOldImage`: after a second upload the first key's original is 404.
- `refusedUploadsKeepTheOldImage`, parameterised over text, PDF, SVG and the 42 MP header: 422; JSON `errors` holds exactly the framework's message with the field name (pin the string from a run; ADR 0082 decision 5 gives the two sentences); the HTML twin re-renders 422 with the old preview; the stored `featuredImage` is unchanged and the temp root's `public/` holds only the old key.
- `bodyOverTheLimitIs413`: a body just over 10 MiB answers 413 and changes nothing (the upload wrapper counts in memory too; if the in-memory tester does not show it, use `app.testing(method: .running(port: 0))`). A sibling case: a 2 MiB multipart POST to `/admin/pages/…` is still refused (the limit did not leak).
- `writerCannotUploadToAnothersPost`: 404, the other post unchanged, no file under the root's `public/`, no spool file left; paired with the same request on the writer's own post succeeding (the pattern of `AdminPostsOwnershipTests`).
- `deletingAPostPurgesItsImage`: after DELETE the original and its directory are gone.
- `routeTableShowsTheUploadLimit`: the three `/admin/posts` write rows carry `uploads: 10mb`; no other row does.

**`FeaturedImageVariantTests`** **[needs #438]**, gated
`.enabled("vips not installed") { … }` as well as on Mongo. Until #438
says how the framework finds `vips`, plan on an app helper that runs
`vips --version` the same way; if #438 ships a public gate, use it. It
uploads `featured-harbour.png` (960 wide) and a generated image wider
than 1536, then:
- `postPageVariantsAreWebP`: each URL in the rendered `src` and `srcset` answers 200 `image/webp`; decoded widths are 400, 768 and min(source, 1536); the 960 source's "1536" is 960 (never enlarged). Width is read from the WebP header by a small test helper (`VP8 `, `VP8L`, `VP8X`).
- `ogVariant`: 1200-limit WebP.
- `relatedVariantIsA400x225Fill`: `fill-400x225.png`, `image/png`, exactly 400×225 (PNG `IHDR`).
- `digestVariantKeepsTheFormat`: `limit-w1072-mail.png` for a PNG; for a WebP original the URL ends `.png` and answers `image/png`.
- `deletingAPostRemovesItsVariants`: build one variant, delete the post, the variant URL is 404.
vips is not installed on this Mac today (`which vips` finds nothing).
These cases must be seen to run, not only skip: either `brew install vips`
(what the README will tell developers to do; ask the coordinator before
changing the machine) or run them where #438's own tests ran. The
production image is covered end to end by `bin/demo-m1` (step 6.3).

**View and unit pins that change, and why none is a regression** (each
moves from an original's path to a variant URL or from a path string to
an `Attachment`):
- `PostsViewTests` and `PostsControllerTests`: the featured `<img>` line gains `srcset`/`sizes` and a `limit-w768-webp80.webp` `src`; `og:image` and `twitter:image` become `http…/uploads/<key>/limit-w1200-webp80.webp`; the JSON-LD `image` likewise; the related card's `src` becomes `fill-400x225.png`; the no-image fallbacks to the site default stay byte-identical. Add `srcsetListsThreeWidths` asserting the exact `srcset` string with `400w, 768w, 1536w`.
- `SchemaTests`: the `image` value.
- `DigestsTests.featuredImage`: PNG → `…/limit-w1072-mail.png`; a WebP original is now linked, as `.png` (the old test asserted it was left out; owner decision 2026-12-15, `.mailSafe`). Its `post(…, image:)` helper takes an `Attachment`.
- `ScopeTests:108`, `Fixtures`: the field rename.
- `AdminPostPreviewTests`: the TODO comment line goes; a post with an image shows the same `<img>` as the post page (class aside).
- `AdminPostsViewTests`: the settings block and `<form>` line, on both pages.
- `SeedsTests`: as in step 1.6 and 5.5; `everyPublicRoute`'s inline-image assertion becomes the figure; the counts line is unchanged.
- `PostSanitizerTests`: `.post` now keeps a `blob` attachment element. (If this suite is already red on cumulus master because of #443's table change, that is #496's; do not fix it here beyond what `.blob` needs, and say so in the PR.)

**`BodyAttachmentsTests`** (phase 5; no vips):
- `storedBlobRendersAFigure`: a post whose body names a stored image renders `<figure class="attachment attachment--preview attachment--png">` with the three-width `srcset` and the caption escaped.
- `forgedKeyRendersNothing`: a well-formed key with no file leaves no figure and no `action-text-attachment` in the page.
- `privateFileRendersNothing` (ADR 0075 T1): `storePrivate` a file, reference its key as `blob:`, the page renders nothing and `/uploads/<key>/original.png` is 404.
- The admin preview expands the same body.

Gates: prose-swift `bin/check`; cumulus `bin/check` for the docs PR (no
generator change, so no `CUMULUS_GENERATOR_BUILD` run). Linux: the
production image build and `bin/demo-m1` are the Linux proof. A
`swift:6.2-noble` build of the test target is not attempted: 6.2 is known
to time out type-checking `SubscriberGrowthQuery.swift:68` and
`PostViewsQuery.swift:76` on master, out of scope here.

## Non-Goals

- A "remove image" button, drag-and-drop, client-side resizing, or showing the new image in the drawer without a reload. Prose has none.
- AI-generated featured images and the `ai-image-modal` markup (#467).
- Uploading images into a body, Lexxy, direct uploads, the gallery branch of `BlobFigure`, `ImageVariant.gallery`, `RemoteImageFigure`, X and YouTube embeds (#255, #452).
- Expanding body attachments in pages, the feed, newsletters or any mail (follow-up issue, step 7.5). Do not add closures there "while here".
- Changing `Identity.avatarPath` or `SiteSetting.defaultOGImagePath` to `Attachment?`, avatar variants, the settings and profile forms (#449, #447, #448). Only their seeded values change.
- Purging body images when a post is deleted, an orphan sweeper, stripping EXIF from originals (ADR 0069 out of scope).
- Putting the image in the feed, on index cards or in `PostVersion`: Prose does not.
- A warm-up job or eager variants. If #438's numbers add one, it is framework work.
- Giving `acceptingUploads` to the pages, versions or preview routes, or raising any other limit.
- Working around G1 by rewriting the `RenderedForm` tests, by leaving `enctype` off the form, or by keeping the file input outside the form.
- Editing cumulus sources or any accepted ADR. Framework faults found here are filed.
- The backup of the volume and production deploy (#477).
- Fixing the Swift 6.2 type-check timeouts, or #496's table pins.
- Keeping any `/uploads/<name>` path working. Nothing is imported or migrated.

## Risks

- **#438 is unmerged and may amend ADR 0069.** What to re-check when it
  merges, before phase 6 and before trusting phases 1-5:
  - the names: `AttachmentVariant`, `ImageTransform.limit/.fill`, `Format.webp(quality:)/.original/.mailSafe`, the spec strings in URLs (`limit-w768-webp80`, `fill-400x225`, `limit-w1072-mail`) and `.mailSafe`'s PNG for a WebP original;
  - whether WebP save works on noble (the ADR's fallback is `.original` for every WebP variant, which would change four criteria);
  - the apt package list and the image size;
  - the vips boot check: outside development and testing boot is refused without `vips`. The build stage runs `App assets build` in `swift:6.2-noble`, which has no vips, and the entrypoint runs `db prepare`. Confirm `assets` is exempt and that the runtime image satisfies the rest;
  - how the framework finds `vips` (PATH or a fixed path), for the test gate and for macOS;
  - whether tests in the testing environment still fall back to the original when vips is absent (the gated suite must not run then);
  - whether decision 6 changed to a warm-up job (does `store` or `attach` change shape?);
  - any environment settings it asks compose to carry, and its memory numbers against the container;
  - GIF originals: what an animated GIF's variants are.
- **G1 blocks phase 4** and needs its own ADR. The same gap blocks the forms of #447, #448 and #449; whoever files it first should say so on the others.
- **Three sibling ports are open in parallel** (`prose-swift-447`, `-448`, `-449`; all clean at `f1b54a0` when this was planned). Each needs the `configure` line and, once it has it, the seed changes of step 1.5. Expected conflicts: `configure.swift`, `ImageVariant.swift` (#449 adds avatar cases), `DevData.swift`, `DevUploads.swift`, `SeedsTests`, `compose.yaml`, `Dockerfile`, `README.md`, `AdminPostsTests.onlyThePostsRoutesWrite`. The volume move is this issue's (the ledger says so): tell the siblings not to do it twice. Rebase late and keep both sides' lines.
- **`/uploads/` is owned the moment `configure` runs.** Any flat path left anywhere (a test fixture served over HTTP, a README example, a development database) 404s. Grep `"/uploads/` after phase 2; fixtures that only print a path in HTML are fine.
- **Whole-document pins.** `AdminPostsViewTests` pins the new and edit pages line by line, and `PostsViewTests` pins the head. Keys are random, so pins must take the key from the fixture (`Fixtures.attachment` with a fixed key) rather than from a stored upload.
- **Seeds can leave orphans** if a run fails between `store` and the insert. Accepted (seed data; the README's reseed recipe removes `storage/`).
- **`contain: paint` can clip** anything positioned outside the body box (step 5.6's named check).
- **The `.post` sanitizer is shared** by pages and newsletters: after 5.1 a writer can store a `blob` reference there, where nothing expands it. It renders nothing (ADR 0075 Consequences). The follow-up issue closes it.
- **The autosave script has no automated test** in this repo. Its two branches and the 413/422 path are covered by the request tests' shapes plus step 4.6's manual check; say so in the PR.
- **An unauthenticated client can make the server spool up to 10 MiB per request** on the post routes before the filters run (ADR 0069 decision 4, documented and bounded). Nothing to do; do not "fix" it in the app.
- **Existing compose volumes and development databases** hold the old layout. Documented in the README; no migration.

## Complexity Assessment

high — `complexity:high` is right: about forty files in prose-swift across
the model, two controllers, six templates, a Stimulus controller, the
seeds, the image and a dozen pinned suites, with one dependency not yet
merged (#438), one framework gap that needs an ADR (G1), three sibling
ports touching the same files, and a body-image phase the issue text and
its ADR section disagree about.
