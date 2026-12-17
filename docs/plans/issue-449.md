# Issue #449: Port: admin profile — name, handle, Markdown bio, links and an avatar with square variants

Planned 2026-12-16 against cumulus `origin/master` 977ea6b, prose-swift
`origin/master` f1b54a0 and prose-rails c176ff7; **amended the same day
after #438 merged (cumulus 9ea4f40), and again on 2026-12-17 after #450
merged (prose-swift `origin/master` 6cb459b, with #447 and #448 in it;
cumulus main checkout 6b657ae, with #527, #537 and #535)**. The two
amendments are summarised at the end. Every prerequisite has landed.

Paths: `cumulus/` is the framework repo; `prose-swift/` is the port (the
worktree for this issue is `~/Projects/full-stack-vapor/prose-swift-449`,
branch `issue-449-admin-profile`); `prose-rails/` is
`~/Projects/full-stack-vapor/prose-rails`, read-only.

## Understanding

Port Prose's `Admin::ProfilesController` (`edit`, `update` on
`resource :profile`) with `Identity::Handleable` and `Identity::Profileable`:
a signed-in admin **or writer** edits their own identity's name, handle,
Markdown bio, website, X and GitHub handles, and uploads an avatar. The
author pages then print a square WebP variant of the avatar (96 on
`/authors`, 128 on `/authors/:handle`) where they print the original file
today. `Identity.avatarPath` becomes `avatar: Attachment?`, `Identity` gains
`bio` (the Markdown) with `bioHTML` derived on save, and the three seeded
avatars are stored through the attachment store.

Everything the port's app code needs from the framework is on cumulus
master at 6b657ae: the variant builder (#438, ADR 0084), `RenderedForm`
reading an upload form (#527, ADR 0085) and templates naming `Attachment`
(#537, ADR 0086). **No framework gap was found, and none is open against
this port.**

### What the Rails code does (read from the files, not the issue's summary)

- `admin/profiles_controller.rb`: `Admin::BaseController` only calls
  `require_authentication`; there is **no `require_admin`**, so writers reach
  both actions (`test/controllers/admin/profile_controller_test.rb`, "GET
  edit renders for writer"). Both actions load `current_user.identity`; no
  parameter names an identity. Success is `redirect_to
  edit_admin_profile_path, notice: "Profile updated."`; failure is
  `render :edit, status: :unprocessable_entity`.
- `identity/handleable.rb`: `normalizes :handle` with `strip.downcase`; then
  uniqueness ignoring case, format `/\A[a-zA-Z0-9_]+\z/` with the message
  "can only contain letters, numbers, and underscores", length 3–30. All
  `allow_nil`, so a blank submission (`""`) fails the length rule.
- `identity/profileable.rb`: `normalizes :twitter_handle` with
  `strip.delete_prefix("@")` (one `@`), `normalizes :github_handle` with
  `strip`; formats `website_url` `URI::DEFAULT_PARSER.make_regexp(%w[http
  https])`, `twitter_handle` `/\A[a-zA-Z0-9_]{1,15}\z/`, `github_handle`
  `/\A[a-zA-Z0-9\-]+\z/`, each `allow_blank`. `identity.rb:12`:
  `validates :name, presence: true`.
- `bio_html` is `MarkdownRenderer.to_html(bio)` on every read; `authors/show`
  prints it through Rails' default `sanitize`; `authors/index`, the meta
  description and the Person JSON-LD use `strip_tags(bio_html).truncate(n)`,
  each guarded by `bio.present?`.
- `admin/profiles/edit.html.erb` (108 lines) is the markup to transcribe;
  its strings are `config/locales/en.yml` `admin.profiles.edit.*` (listed in
  step 7). Sidebar: `layouts/_admin_sidebar_content.html.erb:63`, first link
  under System, icon `user-circle` (`helpers/admin_helper.rb:17`), shown to
  every role.

### Where the issue's text does not match the code (interpretations planned against)

1. **The variant spelling in the issue is not the API.** The issue's
   `context.variantURL(identity.avatar, .fill(width: 96, height: 96), format:
   .webp)` does not exist. ADR 0069 decision 6 and ADR 0082 decision 9
   settled: the app declares an `enum ImageVariant: AttachmentVariant` and a
   template writes `avatar.url(ImageVariant.avatar96)`. The URL is
   `/uploads/<key>/fill-96x96-webp80.webp`. The issue itself defers to
   "whatever draft 01 settles".
2. **The route spelling.** The issue's `Resource("admin/profile", …)` is
   written here as `Resource("profile", in: admin, …).acceptingUploads(upTo:
   "10mb")` (the doc comment of `Resource.acceptingUploads` in
   `cumulus/Sources/CumulusCore/Routing/Resource.swift` shows this exact
   route). The edit page is `GET /admin/profile/edit` (Rails
   `edit_admin_profile_path`); the write is `PATCH`/`PUT /admin/profile`.
   The criterion's "`/admin/profile` (edit)" is read as that.
3. **`RequireAdmin` must not guard this route.** The coordinating note says
   to reuse `prose-swift/app/filters/RequireAdmin.swift`; that filter
   redirects every writer to the dashboard, and the acceptance criterion
   (and Prose) lets writers edit their own profile. The two sibling forms
   that landed (`adminSettings`, `adminNewsletterSettings`) are admin-only
   by recorded owner decisions (#447, #448); no such decision exists for
   the profile, and the criterion says the opposite, so do not copy their
   `Group(before: RequireAdmin())`. The route goes in the
   `RequireAuthentication(), LoadAdminLayout()` group, **outside** both
   `Group(before: RequireAdmin())` blocks. `RequireAdmin` is not touched.
4. **"A file over draft 10's size cap is refused with an error."** Two caps
   exist and they answer differently (ADR 0069 decisions 4 and 8):
   - a request body over the route's 10 MiB limit is a **413** before any
     filter or action (not a 422 with the form);
   - an image declaring more than 40,000,000 pixels is a **422** with the
     form and "Avatar has too many pixels (the limit is 40 megapixels)".
   Both are tested; in both the stored avatar is kept.
5. **The Markdown library.** The issue says swift-markdown; the port's
   dependency is `swiftlang/swift-cmark` (cmark-gfm), called by
   `prose-swift/app/helpers/CommentMarkdown.swift`. That helper is reused
   as it is (hardbreaks, raw HTML omitted, autolink, strikethrough; it also
   attaches `table` and `tasklist`, which `HTMLSanitizer.comment` flattens).
6. **Prose's website check is weaker than the issue says.** Ruby's
   `make_regexp` is unanchored, so Prose accepts
   `javascript:alert("https://e.com")` as a `website_url` (checked with
   `ruby -ruri`), and the author pages put it in an `href`. The port matches
   the **whole** string against `NavigationItem.httpURL` (already in
   prose-swift, `app/models/NavigationItem.swift`), which refuses it. This
   is a deliberate tightening in the spirit of owner decision 2; record it
   in the model's doc comment. The upstream defect belongs in
   `nwwatson/prose` as an issue describing Prose's code only (not part of
   this work; say so in the PR).
7. **Cited lines** `Identity.swift:15-20,24-25,31` and
   `authors/index.html:16-17` were checked and are accurate at f1b54a0.

### Prerequisites: all landed (verified 2026-12-17)

**A. The storage switch in prose-swift — merged (#450, prose-swift#59;
#447 and #448 are on master too).** What is there at 6cb459b, and what
this port reuses instead of writing:

- `app/config/configure.swift` calls `app.cumulus.attachments.configure(
  root: … + "storage/", variants: ImageVariant.self)`; `.gitignore` has
  `storage/`; the `Dockerfile` installs `libvips-tools` and creates
  `/app/storage`; `compose.yaml` mounts the volume there; the README
  documents `brew install vips`. **None of these is touched.**
- `app/models/ImageVariant.swift` has `card, column, retina, og, related,
  digest` and the comment "The avatar sizes belong to cumulus#449". This
  port adds `avatar96` and `avatar128`.
- Seeds already store through attachments: `DevUploads.store(_:with:from:)`
  and `DevData.seed(on:now:attachments:from:)`, whose local `store(_:)` and
  `identityExists(_:on:)` already store each avatar only when its identity
  is about to be inserted. Because the field was still a string, the seed
  writes the stored original's path into `avatarPath` through a local
  `storedPath(_:unless:)` ("cumulus#449 changes its type"). So
  `avatarPath` holds `/uploads/<key>/original.png` today and the author
  pages print the original.
- Test support that exists: `Tests/AppTests/Support/TestImages.swift`
  (`png`, `jpeg`, `gif`, `webp`, `svg`, `text`, `upload(_:filename:
  contentType:)`, and `attachment(key:filename:type:byteSize:)`, which
  decodes a `CumulusCore.Attachment` for tests that only print URLs);
  `Vips.isAvailable` and the static `fetch(_:_:)`, `webPWidth(_:)`,
  `pngSize(_:)`, `harbour()` in `Tests/AppTests/FeaturedImageVariantTests.swift`;
  `AdminPostsFeaturedImageTests.pngHeader(width:height:)` for the pixel
  cap; `AdminSettingsTestDatabase` (`withApp`, `withSignedIn`, a `Booted`
  value carrying the storage root) as the shape of an upload suite's
  database; `AdminSettingsTests.submit` as the shape of a multipart
  submit; `SeedsTests.storedFiles(under:)`. `PostsTestDatabase.withApp`
  and `SeedsTests.withSeededApp` already call
  `configureTemporaryRoot(variants: ImageVariant.self)`.
- The sidebar's System section is now Settings and Navigation (admins),
  API Tokens, Webhooks (admins); `AdminIcon` has gained `adjustments`,
  `cog` and `bolt`.

**B. #438 (variant builder) — merged (cumulus #532).** What landed, read
from ADR 0084 and the storage sources:

- **No app-developer spelling changed.** `AttachmentVariant`,
  `ImageTransform`, `avatar.url(ImageVariant.avatar96)` and the URL
  `/uploads/<key>/fill-96x96-webp80.webp` are as ADR 0082 decision 9 wrote
  them. Lazy building is confirmed; nothing is built on `store`.
- A registered variant not on disk is **built by `vips` on its first
  request**. In development and testing with no working `vips` on `PATH`
  the original is served with `no-cache`. Elsewhere **boot is refused**
  (`AttachmentError.vipsUnavailable`) without it.
- `fill` scales a smaller original **up**; variants carry no EXIF, GPS or
  ICC profile. `avatar96` and `avatar128` were measured as 96×96 and
  128×128 WebP (ADR 0084).
- **#535 ("variant slots", cumulus #542) changes nothing here.** It is the
  builder's queue, not how variants are declared: a build waits at most
  10 s for one of the two build slots (then 503), and a variant whose
  child was killed at 30 s answers 503 for 10 minutes without a new child
  (ADR 0084's amendment). Declaration is still the app's enum and
  reference is still `url(_:)`. The only consequence for this port is in
  Risks (a variant request can be a 503).

**C. #527 (`RenderedForm` reads an upload form) — merged (cumulus #538,
ADR 0085).** `RenderedForm(html, id:)` now reads a
`multipart/form-data` form; a named file input decodes as an empty input
(`UploadedFile?` is `nil`), `unsetFields(of:)` counts its name as sent,
and a file input in a form that is not multipart throws. The profile
form's round-trip test is an ordinary test.

**D. #537 (a template can name `Attachment`) — merged (cumulus #541, ADR
0086).** CumulusData re-exports `CumulusCore.Attachment`, so
`Identity.swift` writes `var avatar: Attachment?` with its existing
`import CumulusData`, and a template header may name the type. This port
names it nowhere in a template (it binds `identity.avatar` and calls
`url(_:)`, which #450's `components/responsive_image.html` already does
with `image.url(ImageVariant.column)`), so the computed-property fallback
this plan once carried is removed. In a test file that imports both
`Testing` and `CumulusData`, bare `Attachment` now means CumulusCore's
type; the port's tests write `CumulusCore.Attachment`, which stays right.

## Milestone

**M5** ("The long tail … Active-Storage-equivalent file attachments + image
variants", PRD §5; accept: "Rails Prose can be turned off"), track B, wave 3
of `docs/issues/m5/README.md` (draft 22). The Prose need: an author cannot
change their name, handle, bio, links or picture in the Swift admin, so
Rails Prose cannot be turned off; `Admin::ProfilesController` and
`has_one_attached :avatar` are the code being replaced.

## ADR Coverage

**No new app-developer-facing API in cumulus.** Every framework surface the
port calls is accepted and on master:

| Used | ADR |
|---|---|
| `Attachment`, `attach(_:to:of:accepting:save:)`, purge-after-save, raster-only sniffing, 40 MP cap, `acceptingUploads(upTo:)`, multipart `req.form`, `UploadedFile`, the form token and `_method` in a multipart body | 0069 decisions 3, 4, 5, 8, 9, 10; 0079 |
| `AttachmentVariant`, `ImageTransform.fill(width:height:format:)`, spec `fill-96x96-webp80`, `configure(root:variants:)`, `store(_:filename:accepting:)`, `configureTemporaryRoot(variants:)` | 0082 decisions 1, 2, 9, 10; 0069 decisions 6, 11 |
| variants built lazily by `vips`, the no-vips fallback in development and testing, the boot refusal `vipsUnavailable`, `libvips-tools` | 0084 (G1, G3, G5, G8, G9); 0069 decisions 1, 6 as amended |
| the profile form's `RenderedForm` round-trip test (multipart, a file input decoding as `nil`) | 0028 decision 2; 0085 |
| `Attachment` nameable with `import CumulusData` | 0086 |
| `HTMLSanitizer.comment` for Markdown-in HTML | 0065 |
| `Resource`, `FormOutcome.redirect(to:notice:)` / `.invalid`, plain-HTML forms | 0027, 0028 |
| `ValidationRule` (`presence`, `format`, `length`, `unique`), `beforeValidation` / `beforeSave`, the duplicate-key mapping | 0026, 0030 |
| form token, flash, `TestBrowser.multipart(fields:files:)` | 0029, 0032, 0069 decision 11 |
| seeds | 0025 |

ADR 0069 names this port directly: "The avatar (draft 22) is the same three
lines with `\.avatar` on `Identity`, on `ProfilesController.update`
(`Resource(…).acceptingUploads(upTo: "10mb")`)", and its variant mapping
merges the admin form's 96×96 into `.avatar96` (owner confirmed 2026-12-15:
"the admin profile's avatar is the WebP variant").

Verdict: **covered; `/design-api` is not needed.**

## Files to Touch

### prose-swift (PR 1, the port)

App:

- `app/models/Identity.swift` — add `var bio: String?`; replace
  `avatarPath: String?` with `avatar: Attachment?` (no new import: ADR
  0086); add `static var validations`; add `beforeValidation`
  (normalization) and `beforeSave` (derive `bioHTML`); update
  `init(staffNamed:)` and the doc comments (the "whichever issue adds a
  profile form must sanitize on save" note is now done).
- `app/models/Identity+Draft.swift` (new) — `Identity.Draft` (what the form
  sends), `mutating func apply(_:)`, the pure `mutating func normalize()`
  and `static func bioHTML(from:)`.
- `app/models/Identity+Profile.swift` — doc comment only.
- `app/models/ImageVariant.swift` — `case avatar96, avatar128` with
  `.fill(width: 96, height: 96, format: .webp(quality: 80))` and
  `.fill(width: 128, height: 128, format: .webp(quality: 80))`; the "belong
  to cumulus#449" comment becomes their doc comment (author index and
  admin profile; author page).
- `app/models/Subscriber.swift` — `init(subscriberEmail:now:)` passes
  `bio: nil` and `avatar: nil` in place of `avatarPath: nil`.
- `app/controllers/admin/ProfilesController.swift` (new) — `extension Admin
  { struct ProfilesController }` with `edit` and `update`.
- `app/config/admin_profile_routes.swift` (new) — `Routes.adminProfile`,
  the twin of `admin_settings_routes.swift`.
- `app/config/routes.swift` — list `adminProfile` in `Routes.body`; update
  the comment above the admin group.
- `app/views/admin/profiles/edit.html` (new) — the form, transcribed from
  `prose-rails/app/views/admin/profiles/edit.html.erb`.
- `app/views/components/admin_sidebar.html` — "Profile" as the first link
  under System, for every role.
- `app/helpers/AdminIcon.swift` — `case userCircle` and its path.
- `app/views/authors/index.html`, `app/views/authors/show.html` — the avatar
  `<img>` uses the 96 and 128 variants with `loading="lazy"
  decoding="async"`.
- `app/seeds/DevData.swift` — the identity helper takes `avatar:
  Attachment?` (the local `store` result) in place of `avatarPath`;
  `storedPath(_:unless:)` goes; bios become Markdown with `bioHTML`
  derived by the function the model uses.
- `README.md` — the admin section gains the profile page.

Not touched (already right after #450): `app/config/configure.swift`,
`app/config/seeds.swift`, `app/seeds/DevUploads.swift`, `.gitignore`,
`Dockerfile`, `compose.yaml`, `bin/demo-m1`.

Tests:

- `Tests/AppTests/AdminProfileTests.swift` (new) — the request suite, with
  its own `submit` helper shaped like `AdminSettingsTests.submit`.
- `Tests/AppTests/Support/AdminProfileTestDatabase.swift` (new) —
  `prose_swift_admin_profile_test`, shaped like
  `AdminSettingsTestDatabase` (`withApp`, `withSignedIn(role:)`, `Booted`
  with the storage root), with `configureTemporaryRoot(variants:
  ImageVariant.self)`.
- `Tests/AppTests/Support/Fixtures.swift` — `Fixtures.identity` gains
  `bio:` and takes `avatar: CumulusCore.Attachment? = nil` in place of
  `avatarPath:`.
- `Tests/AppTests/FeaturedImageVariantTests.swift` — one added helper,
  `webPSize(_:) -> [Int]?` (width and height), beside `webPWidth`; nothing
  else in that suite changes.
- `Tests/AppTests/IdentityProfileTests.swift` — pure cases for
  normalization and bio rendering.
- `Tests/AppTests/AuthorsControllerTests.swift` — the avatar pins move to
  variant URLs; the bio XSS case; the blank-handle case; the vips-gated
  bytes case.
- `Tests/AppTests/SeedsTests.swift` — the two `avatarPath` reads become
  `avatar`; the authors page carries three variant sources.
- `Tests/AppTests/AdminLayoutTests.swift` — the sidebar whole-document pins
  (two) and `sidebarLinksOnlyWhatIsPorted`; a writer still sees Profile.
- `Tests/AppTests/AdminPostsViewTests.swift` — its sidebar pins.
- `Tests/AppTests/AdminPostsTests.swift` — `onlyThePostsRoutesWrite` gains
  `PATCH /admin/profile` and `PUT /admin/profile`.

Not touched: `Tests/AppTests/Support/{AdminBrowser,TestImages,
PostsTestDatabase}.swift` (the last already has a temporary root with the
variant set).

### cumulus (PR 2)

- `docs/plans/issue-449.md` — this file.
- `docs/issues/m5/README.md` — tick `- [ ] #449
  (22-port-admin-profile-and-avatar)` in wave 3 and append
  ` — nwwatson/prose-swift#<n>`, as the #456 line does. One line; expect a
  rebase (many PRs edit this file).
- No source change. PR body: `Closes #449`, the `bin/check` result.

## Order of Operations

1. **Verify the bases** (no decision left here; each line is a check).
   - prose-swift worktree at or after 6cb459b:
     `grep -n "attachments.configure" app/config/configure.swift`,
     `ls app/models/ImageVariant.swift Tests/AppTests/Support/TestImages.swift`,
     `grep -n libvips-tools Dockerfile`.
   - The cumulus checkout the port builds against
     (`~/Projects/full-stack-vapor/cumulus`, `Package.swift`'s
     `path: "../cumulus"`) at or after 6b657ae:
     `ls Sources/CumulusCore/Storage/VariantBuilder.swift`,
     `grep -n "import struct CumulusCore.Attachment" Sources/CumulusData/Macros.swift`,
     and `grep -c 'unsupported("enctype' Sources/CumulusTesting/RenderedForm.swift`
     no longer matching a multipart refusal (#527).
   - `bin/check` passes before any edit, so later failures are this
     change's.
   Then add `avatar96` and `avatar128` to `ImageVariant`.
2. **Model.** In `Identity.swift` add `bio`, replace `avatarPath` with
   `avatar: Attachment?`, fix every initializer call the compiler names
   (`init(staffNamed:)`, `Subscriber.swift`, `DevData.swift`,
   `Fixtures.swift`). Field order in the struct: put `bio` directly before
   `bioHTML`. Verify: `swift build` fails only where step 3 onwards will
   edit.
3. **Draft, normalization, bio.** `Identity+Draft.swift`:
   - `struct Draft: Decodable, Sendable { var name: String?; var handle:
     String?; var bio: String?; var websiteURL: String?; var twitterHandle:
     String?; var githubHandle: String?; var avatar: UploadedFile? }`. Form
     field names are the property names, as every prose-swift Draft does
     (`name="websiteURL"`). No `id` field exists, so no parameter can name
     another identity.
   - `apply(_:)` copies the six text fields (`name = draft.name ?? ""`); it
     does not touch `avatar` (the controller attaches it).
   - `normalize()` (pure, called by `beforeValidation`): `handle` trimmed
     and lowercased, then `nil` when blank; `twitterHandle` trimmed with
     **one** leading `@` dropped, `nil` when blank; `githubHandle` trimmed,
     `nil` when blank; `websiteURL` and `bio` `nil` when blank. `name` is
     not trimmed (Rails does not).
   - `static func bioHTML(from markdown: String?) -> SafeHTML?`: `nil` for
     `nil`/blank, else
     `HTMLSanitizer.comment.sanitize(CommentMarkdown.html(markdown))`
     (the same two calls as `Comment+Body.swift`).
   - `beforeSave` sets `bioHTML = Identity.bioHTML(from: bio)`.
4. **Validations**, in Rails' order, on `Identity`:
   `.unique(\.handle)`, `.format(\.handle, /[a-zA-Z0-9_]+/, message: "can
   only contain letters, numbers, and underscores")`, `.length(\.handle,
   min: 3)`, `.length(\.handle, max: 30)`, `.format(\.websiteURL,
   NavigationItem.httpURL)`, `.format(\.twitterHandle,
   /[a-zA-Z0-9_]{1,15}/)`, `.format(\.githubHandle, /[a-zA-Z0-9\-]+/)`,
   `.presence(\.name)`. `Regex` is not `Sendable`: pass a literal in place
   or a computed `static var`, never a `static let` (ADR 0030 §2). The
   optional overloads pass `nil` and blank, which is `allow_nil` /
   `allow_blank`. Uniqueness "ignoring case" is met by storing lowercase:
   `Ada` normalizes to `ada` before the check, and the existing
   `Index(\.handle, unique: true, sparse: true)` is unchanged (a `nil`
   handle is left out of the document, so any number of identities have
   none). Do not switch to `caseSensitive: false`; it would need a
   collated index that `Identity.authors.find(\.handle, …)` would not use.
   Verify with the pure and request tests of step 10.
   Then read the two existing `identity.create(on:)` callers
   (`app/controllers/admin/SetupController.swift`,
   `app/models/Subscriber+Authentication.swift`): both always pass a
   non-blank name and no handle, so the new rules never fire there; if
   either can pass a blank name, say so in the PR rather than weakening
   the rule (Prose has the same validation).
5. **Route.** `admin_profile_routes.swift`:
   ```swift
   extension Routes {
       static let adminProfile = Resource(
           "profile", in: admin, edit: Admin.ProfilesController.edit,
           update: Admin.ProfilesController.update
       ).acceptingUploads(upTo: "10mb")
   }
   ```
   In `Routes.body`, list `adminProfile` directly after `adminApiTokens`,
   inside `Group(before: RequireAuthentication(), LoadAdminLayout())` and
   outside the `RequireAdmin` groups. Verify: `swift run App routes` shows
   `GET /admin/profile/edit`, `PATCH /admin/profile`, `PUT /admin/profile`
   with the 10 MiB limit column.
6. **Controller.** `Admin.ProfilesController`:
   - both actions load `try await Identity.find(\.id,
     Current.user.value.identityID, on: req.db)`; a user whose identity is
     missing is a 404 (`ModelNotFound`), where Rails would raise;
   - `edit` renders `AdminProfilesEdit(identity:, publicHandle:
     identity.handle, errors: [])`;
   - `update`: keep `let publicHandle = identity.handle`; `let draft = try
     req.form(Identity.Draft.self)`; `identity.apply(draft)`; then
     ```swift
     do {
         try await req.attachments.attach(draft.avatar, to: \.avatar, of: &identity) {
             try await $0.save(on: req.db)
         }
     } catch let failed as ValidationFailed<Identity> {
         return .invalid(render(AdminProfilesEdit(
             identity: identity, publicHandle: publicHandle, errors: failed.errors.fullMessages)))
     }
     return .redirect(to: Routes.adminProfile.editPath(), notice: "Profile updated.")
     ```
     `attach` gives "old avatar kept" for free: a refused file throws before
     `save`; a failed `save` deletes the new file and restores the field; a
     successful one purges the replaced file. A refused file reports only
     the avatar message (the other rules did not run); that is `attach`'s
     documented behaviour.
7. **View.** `app/views/admin/profiles/edit.html`,
   `@template(identity: Identity, publicHandle: String?, errors: [String])`,
   `@layout(Layouts.Admin(title: "Author Profile — \(Current.site.value.name)"))`.
   Transcribe the ERB's structure and classes. Details:
   - `<form id="profile_form" class="mt-8 space-y-6" action={ Routes.adminProfile.path() }
     method="post" enctype="multipart/form-data">`, `{ context.csrfTokenField }`,
     `<input type="hidden" name="_method" value="patch">`;
   - the error box is written inline (heading plus list, wrapper class
     `rounded-md bg-red-50 p-4` with no `mb-6`): the shared `FormErrors`
     component's heading form adds `mb-6`, which Prose's
     `wrapper_class: ""` removes here. Do not change the component.
     Heading: "1 error prevented your profile from being saved:" /
     "N errors prevented …" (the count idiom of `Page+View.swift`);
   - avatar: `@if let avatar = identity.avatar { <img src={
     avatar.url(ImageVariant.avatar96) } alt={ identity.name } class="h-16
     w-16 rounded-full object-cover"> } @else { the `h-16 w-16` grey circle
     with `{ identity.initial }` }`, then `<input type="file" name="avatar"
     accept="image/jpeg,image/png,image/gif,image/webp">` (ADR 0069's
     `accept`, narrower than Prose's `image/*`);
   - strings (`en.yml` `admin.profiles.edit`): title "Author Profile";
     subtitle "Manage your public author profile. This information appears
     on your author page and posts."; avatar help "Square image
     recommended. Will be cropped to a circle."; label "Display name";
     handle prefix `/authors/`, placeholder `your_handle`, help "Letters,
     numbers, and underscores only. This is used in your author page URL.";
     bio placeholder "Tell readers about yourself...", help "Supports
     Markdown formatting (bold, italic, links, etc.)."; legend "Social
     Links", "Optional links displayed on your author profile."; labels
     "Website" (placeholder `https://example.com`), "X (Twitter) handle"
     (prefix `@`, placeholder `username`), "GitHub username" (prefix
     `github.com/`, placeholder `username`); submit "Save Profile"; link
     "View public profile" (`target="_blank"`), shown when `publicHandle`
     is present and pointing at `Routes.authors.path(publicHandle)`: the
     stored handle, so a refused form never links to an unsaved one;
   - the bio `<textarea name="bio" rows="5">` holds `identity.bio` (the
     Markdown), never `bioHTML`.
   Everything the template uses is a member of `identity` or an app type;
   it names no framework type in its header.
8. **Author pages.** In `authors/index.html` and `authors/show.html` replace
   the `avatarPath` branch with
   `@if let avatar = card.identity.avatar { <img src={
   avatar.url(ImageVariant.avatar96) } alt={ … } class="author-card__avatar"
   loading="lazy" decoding="async"> }` (and `avatar128`,
   `author-profile__avatar` on the profile). This is the spelling #450's
   `components/responsive_image.html` already compiles
   (`image.url(ImageVariant.column)`), so no helper property is needed.
   `show.html` keeps printing `identity.bioHTML`, now sanitized on save.
9. **Sidebar.** `AdminIcon.userCircle` with the path from
   `prose-rails/app/helpers/admin_helper.rb:17` (after `cog`). In
   `admin_sidebar.html`, first inside the System `div`, **above** the
   `@if Current.user.value.role == .admin {` that holds Settings and
   Navigation, as Prose orders it:
   `<AdminNavLink label="Profile" path={
   Routes.adminProfile.editPath().description } icon={ .userCircle } />`.
   Regenerate the whole-document sidebar pins from rendered output
   (component calls add blank lines) and add `"/admin/profile/edit"` before
   `"/admin/settings/edit"` in `sidebarLinksOnlyWhatIsPorted`.
10. **Seeds.** In `DevData.seed`, replace `storedPath(_:unless:)` with one
    that returns the attachment (`guard let name, !exists else { return
    nil }; return try await store(name)`), and pass it as `avatar:` to the
    private `identity(…)` helper, whose parameter and `Identity(…)` call
    change from `avatarPath` to `avatar`. The "store only when the
    identity is about to be inserted" rule is #450's and stays. Bios
    become Markdown strings ("Ada writes about the document mapper and the
    deploy. A seeded author.") with `bio:` set and `bioHTML:
    Identity.bioHTML(from:)`, because `firstOrInsert` inserts and `insert`
    runs no hooks. The non-author identity keeps no avatar and no bio.
    Verify with `SeedsTests`, and by hand: drop the development database
    and `storage/`, `swift run App db prepare && swift run App db seed`,
    open `/authors`.
11. **Tests** (see Test Strategy), written against the helpers #450 left;
    no new support file except `AdminProfileTestDatabase`.
12. **Gate and PRs.** `bin/check` in prose-swift (and in cumulus for PR 2).
    Run `bin/demo-m1` only if you want the deploy proof; this PR changes
    no Dockerfile or compose line. PR 1 (prose-swift) body: the cumulus
    SHA it was built against, the `bin/check` result, whether vips was
    installed (so whether the vips-gated case ran or skipped), the
    website-URL tightening, and "drop the development database and
    `storage/` and reseed" (old documents hold `avatarPath` and no `bio`).
    PR 2 (cumulus): this plan, the ledger tick, `Closes #449`. No merge is
    waiting on another issue.

## Test Strategy

Swift Testing, prose-swift `AppTests`, real MongoDB through the existing
gate `.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }`. No mocked driver. Test databases are built
from `SiteTestDatabase.withApp(database:dropping:)` with
`SiteTestDatabase.contentModels + [User.self, App.Session.self]` (the
`AdminNavigationTestDatabase` shape); nothing references `ProseImporter`.

Support (reuse what #450, #447 and #448 left; do not duplicate it):

- `AdminProfileTestDatabase` (new), shaped like `AdminSettingsTestDatabase`:
  `configureServices`, `configureTemporaryRoot(variants:
  ImageVariant.self)`, in-process `App db prepare` (the unique handle
  index must exist), one `SiteSetting`; `withSignedIn(role:)` gives a
  signed-in `TestBrowser`.
- A `submit(_:_:_:files:)` helper in the suite, as `AdminSettingsTests.submit`:
  `browser.multipart(fields:files:)` sent with `AdminBrowser.send`.
  `AdminBrowser` itself is not edited.
- Image bytes: `TestImages.png` (2×3) for "a PNG is stored",
  `TestImages.svg` and `TestImages.text` for the refusals,
  `TestImages.upload(_:filename:contentType:)` to build the part,
  `AdminPostsFeaturedImageTests.pngHeader(width: 50_000, height: 50_000)`
  for the pixel cap, `FeaturedImageVariantTests.harbour()` (960×540) and
  `db/seeds/uploads/avatar-ada.png` (128×128) for real variants. For a
  test that only prints a URL, `TestImages.attachment(key:)` gives an
  `Attachment` without storage.
- The vips gate is the existing `Vips.isAvailable`, with the port's
  message, `.enabled("vips not installed (brew install vips)")`. Bytes are
  fetched with `FeaturedImageVariantTests.fetch` and measured with the new
  `webPSize`. No test runs `vips` itself.
- Test files write `CumulusCore.Attachment` when they name the type.

Suite `AdminProfileTests` ("Admin profile", `.serialized`, Mongo-gated),
one case per line, mapped to the acceptance criteria:

| Criterion | Test |
|---|---|
| 1. edit shows the identity, avatar at 96 or the placeholder | `editFormRoundTrips` (ADR 0028 decision 2, ADR 0085): `let form = try RenderedForm(html, id: "profile_form")`, `let draft = try form.decode(Identity.Draft.self)`, `draft.avatar == nil`, `form.unsetFields(of: draft).isEmpty` for an identity with every field set, and applying the draft to a copy leaves it equal. `editShowsTheSignedInIdentity`: `GET /admin/profile/edit` is 200, `<h1>` "Author Profile", every field holds the stored value, the bio textarea holds the Markdown, no `<img>`, the initial in the placeholder. `editShowsTheAvatarAt96`: after an upload the page has `src="/uploads/<key>/fill-96x96-webp80.webp"` and no placeholder. `editLinksThePublicProfile`: "View public profile" → `/authors/<handle>` only with a stored handle. |
| 2. update saves and redirects with the notice | `updateSavesEveryField`: URL-encoded POST with `_method=patch`; 303 to `/admin/profile/edit`; the next page shows "Profile updated."; the document holds name, handle, bio, website, twitter, github. `updateThroughMultipartSavesEveryField`: the same through `multipart(fields:files:)` with no file. |
| 3. each validation, 422 with the form | `refusedUpdates`, one parameterised case (`arguments:`) per row: blank name → "Name can't be blank"; handle `ab` → "Handle is too short (minimum is 3 characters)"; `a b` → "Handle can only contain letters, numbers, and underscores"; 31 characters → "Handle is too long (maximum is 30 characters)"; `Ada` while another identity has `ada` → "Handle has already been taken"; website `javascript:alert(1)` → "Website url is invalid"; twitter `@toolongtwitterhandle` → "Twitter handle is invalid"; github `a_b` → "Github handle is invalid". Each asserts 422, the message in the page, the typed value still in its field, and the stored document unchanged. `twitterAtSignIsDropped`: `@ada` stores `ada`. Add `websiteWithAnEmbeddedURLIsRefused` for `javascript:alert("https://e.com")` (Understanding 6). |
| 4. blank handle stores nil; author leaves `/authors` | `blankHandleClearsIt`: an author with handle `ada` submits `handle=` (and a second case `handle=%20%20`); the stored `handle` is `nil` (read back with `Identity.where(\.handle == nil)`), `GET /authors` no longer lists them, `GET /authors/ada` is the 404 page, and a second identity can also clear its handle (the sparse index admits two). |
| 5. bio is Markdown; `bioHTML` derived; no script or `javascript:` on the author page | `bioIsRenderedOnSave`: bio `"**bold** ~~gone~~ https://example.com\nline two"` stores that string in `bio`, and `bioHTML` contains `<strong>bold</strong>`, `<del>gone</del>`, an `<a` with `href="https://example.com"`, and a `<br`. `hostileBioNeverReachesTheAuthorPage`: bio with `<script>alert(1)</script>`, `[x](javascript:alert(1))` and `<img src=x onerror=alert(1)>`; `GET /authors/<handle>` and `GET /authors` contain none of `<script`, `javascript:`, `onerror`. `blankBioClearsBioHTML`. Pure twins in `IdentityProfileTests`: `bioHTMLFromMarkdown`, `normalizeHandles` (trim, lowercase, one `@`, blanks to `nil`). |
| 6. avatar | `pngAvatarIsStored`: `submit` with `TestImages.upload(TestImages.png, filename: "me.png", contentType: "image/png")`; 303; `identity.avatar` has `contentType == .png`, the client filename and the byte size; `GET avatar.url` is 200 `image/png`; one file under the storage root's `public/`. `authorPagesUseSquareVariants` (in `AuthorsControllerTests`, Bea's avatar stored with `app.cumulus.attachments.store`): `/authors` has `src="/uploads/<key>/fill-96x96-webp80.webp"`, `/authors/<handle>` has `fill-128x128-webp80.webp`, both with `loading="lazy"` and `decoding="async"`, `alt` the name, and the existing classes; `GET` of each variant URL is 200 and `GET /uploads/<key>/fill-97x97-webp80.webp` is 404 (status only: true with or without vips on the host). `refusedAvatars`, parameterised: `TestImages.svg` declared `image/png`, `TestImages.text` named `a.png`, `AdminPostsFeaturedImageTests.pngHeader(width: 50_000, height: 50_000)` → 422, "Avatar must be a JPEG, PNG, GIF or WebP image" (or "Avatar has too many pixels (the limit is 40 megapixels)"), the stored `avatar` equal to the one before and its original still served. `bodyOverTheUploadLimitIs413`: a multipart body of 10 MiB + 1 file bytes → 413, avatar unchanged (the shape of `AdminPostsFeaturedImageTests`' 413 case). `replacingTheAvatarRemovesTheOldFile`: after a second upload the first `avatar.url` is 404. `invalidFormDiscardsTheNewAvatar`: a valid PNG with a blank name → 422, the stored avatar unchanged, and exactly one file under the storage root's `public/`. `avatarVariantsAreSquareWebP` (in `AuthorsControllerTests`, the one case gated `.enabled("vips not installed (brew install vips)") { Vips.isAvailable }`): stores `FeaturedImageVariantTests.harbour()` (960×540, so the centre crop is proved) as an author's avatar, takes both variant URLs from the rendered pages, fetches them with `FeaturedImageVariantTests.fetch`, and asserts 200, `image/webp` and `webPSize == [96, 96]` / `[128, 128]`; a second source, `avatar-ada.png` (128×128), gives 96×96. A failed build would be the 500 page, so the status assertion comes first. |
| 7. token, sign-in, writers, no other identity | `writeWithoutAFormTokenIsRefused`: URL-encoded POST with `AdminBrowser.cookiesOnly`, and a multipart body built by a fresh `TestBrowser()` (no token part) sent with the signed-in cookies → 422 each, nothing written, no file stored. `signedOutIsSentToSignIn`: `GET` edit and the POST → 303 `/admin/session/new`. `writerEditsTheirOwnProfile`: signed in with `role: .writer`, edit is 200 and update saves (no "not authorized" redirect). `noRouteEditsAnotherIdentity`: two users; the writer posts with extra fields `id=<admin identity id>` and `identityID=<…>`; only the writer's identity changes, the admin's is byte-equal; and `app.cumulus.routeTable` has exactly three entries under `/admin/profile` (`GET …/edit`, `PATCH`, `PUT`), none with a parameter. |
| 8. seeds move to attachments | `SeedsTests` (its temporary root and `storedFiles(under:)` are #450's): `coversEveryCase` asserts every author has `avatar != nil`, `bio != nil` and `bioHTML != nil`, and the six-path loop reads `compactMap(\.avatar).map(\.url.description)` in place of `avatarPath` (still six stored PNGs, each 200); `seedingTwiceChangesNothing` is unchanged (six stored files before and after); `everyPublicRoute` asserts `/authors` carries three `fill-96x96-webp80.webp` sources. |
| 9. sidebar | `AdminLayoutTests`: the regenerated pins; `sidebarLinksOnlyWhatIsPorted` with `/admin/profile/edit`; `writersSeeProfile` beside `writersDoNotSeeNavigation`; the link is active on `GET /admin/profile/edit`. |

Existing pins that change, and why none is a regression:

- `AdminPostsTests.onlyThePostsRoutesWrite`: two new write routes exist
  (`"PATCH /admin/profile", "PUT /admin/profile"` after `"DELETE
  /admin/api_tokens/:id"`, the registration order of step 5); the test's point, that nothing else writes a
  post, still holds.
- The sidebar whole-document pins and the href list: a link was
  added.
- `AuthorsControllerTests` Bea's `src="/uploads/bea.png"`: the field it
  pinned no longer exists; Bea's avatar is stored in the test and the pin
  becomes the variant URL.
- `SeedsTests`' two `avatarPath` reads: the field changed type; the same
  six files are stored.
- `IdentityProfileTests`, `PageMetaTagsTests`, `SchemaTests`: unchanged
  behaviour (`Fixtures.identity(bioHTML:)` stays for pure view tests).
- `AdminSettingsTests.formFieldsAreTheFormTypes` is a stand-in written
  while #527 was open; turning it into a round trip is not this issue's.

No template-compiler golden and no generator test is involved.

## Non-Goals

- **`RequireAdmin` on the profile**, or any role check: writers edit their
  own profile, unlike the settings and newsletter settings forms.
- **Touching what #450 landed**: `configure.swift`, the `Dockerfile`,
  `compose.yaml`, `bin/demo-m1`, `.gitignore`, `DevUploads.swift`, the
  other `ImageVariant` cases, the README's vips text.
- **Any cumulus source change.** In particular: no public `Attachment`
  initializer for fixtures, no making cumulus's `TestImages` public, no
  fallthrough in `AttachmentMiddleware`, no `vips` code. If something here
  seems to need one, stop and file a `kind:gap` issue.
- **New test support that duplicates #450's**: a second vips gate, a
  second image fixture file, a second WebP reader, a shared multipart
  helper on `AdminBrowser`. Use `Vips`, `TestImages`,
  `FeaturedImageVariantTests`' helpers and a suite-local `submit`.
- **Moving `Vips` and the fetch helpers into `Support/`**, or converting
  `AdminSettingsTests`' stand-in into a `RenderedForm` round trip: tidy
  follow-ups, not this port.
- **A helper property for the avatar URL** on `Identity`: templates call
  `avatar.url(ImageVariant.avatar96)` directly.
- **Reader handles and the availability check** (#471), **passkeys and
  password change** (#465), **cropping in the browser**, a **remove-avatar
  button** (Prose has none).
- **Renaming `CommentMarkdown`** to something bio-neutral, or giving bios
  their own renderer or sanitizer preset. Reuse both as they are; a rename
  is a follow-up if a third caller appears.
- **Changing the `FormErrors` component** for the heading-without-margin
  shape; the profile page writes its box inline.
- **A case-insensitive handle index**, or changing `Identity.authors`.
- **Trimming `name`**, validating the website's length, or storing `nil`
  for a bio whose sanitized HTML is empty (Prose prints the empty bio
  too).
- **A data migration** from `avatarPath` or old `bioHTML`: nothing is
  imported (owner, 2026-12-15); development databases are dropped and
  reseeded.
- **Pinning the no-vips fallback** (the original served for a variant URL
  in testing): whether a test host has `vips` decides which bytes come
  back, so always-run tests assert status only.
- **The seeded inline image and other ledger carry-overs** of #447/#450.
- **Fixing Prose's unanchored website regexp upstream** in this PR; note it
  for a `nwwatson/prose` issue.

## Risks

- **Shared pins moved under this plan.** #447, #448, #450 and the webhooks
  port all edited `admin_sidebar.html`, `AdminIcon.swift`, the sidebar
  pins, `routes.swift` and `onlyThePostsRoutesWrite`. Regenerate pins from
  rendered output at build time; do not trust line numbers in this plan.
- **vips is not installed on the development Mac** (`which vips` was empty
  on 2026-12-16). `avatarVariantsAreSquareWebP` skips there, and the only
  proof of real bytes is a run where vips exists: after `brew install
  vips`, or in `swift:6.2-noble` with `libvips-tools` (8.15.1, the version
  ADR 0084 measured). Say in the PR which one was run. If vips writes a
  WebP form `webPSize` does not expect, extend the reader, not the
  assertion.
- **A variant request can be a 503** (ADR 0084 as amended by #535): after
  10 s waiting for a build slot, or for 10 minutes after that variant's
  child was killed at 30 s. A 96×96 fill of a small PNG builds in
  milliseconds, so the status assertions should not meet it; if one does
  on a loaded host, that is the cause, not the port.
- **New validations on an existing model.** `Identity.create` is called by
  setup and by subscriber sign-up; a `ValidationFailed<Identity>` there is
  an uncaught 500. Both pass non-blank names today (step 4); a handle is
  never set there.
- **`beforeSave` overwrites `bioHTML` from `bio`.** A document that has
  `bioHTML` and no `bio` (an old development database, or a test fixture
  inserted with `bioHTML:` only) loses its `bioHTML` on the next `save`.
  Seeds set both; request tests that save must set `bio`.
- **Old development data.** Documents seeded before this change hold
  `avatarPath` (a string the new model ignores) and no `avatar`: authors
  show placeholders until the database and `storage/` are dropped and
  reseeded. Say so in the PR.
- **A 10 MiB test body** is held in memory once per run; keep it to the one
  413 test.
- **The unique-handle race** (two saves passing the query) ends at the
  index, whose refusal becomes the same field error (ADR 0026 §6); not
  tested here.
- **`docs/issues/m5/README.md`** is edited by many open PRs; the tick is a
  one-line edit and will need a rebase.

## Complexity Assessment

**medium** — agreed, now without conditions. With #450's storage base,
#438, #527 and #537 all landed, this is one model with eight rules, one
two-action controller, one form, two enum cases, two `<img>` edits, a
three-line seed change and about twenty-five request tests, on framework
API that exists and is covered by accepted ADRs, with test helpers already
in the port and no cumulus source change. The remaining cost is the shared
pins (sidebar, route table) that four sibling ports have also moved.

## Amended after #438 (9ea4f40) — superseded

*Superseded by "Amended after #450" below, and kept only as history. Do
not build from this section: `Support/TestVips.swift`, the "#527 is open"
prerequisite, the merge-order rule and the `[#438]` step it describes no
longer exist in the plan above.*

Re-read at cumulus `origin/master` 9ea4f40: ADR 0084, the two dated notes
in ADR 0069, ADR 0085, `Sources/CumulusTesting/TestImages.swift`,
`VipsCommand.swift`, `VariantBuilder.swift`, `AttachmentMiddleware.swift`,
`AttachmentBootHandler.swift`, `Tests/CumulusCoreTests/VipsTestSupport.swift`,
`docs/plans/issue-438.md`, the root `README.md` and the M5 ledger.

- **Variant URL and spelling: no change.** `avatar.url(ImageVariant.avatar96)`
  and `/uploads/<key>/fill-96x96-webp80.webp` stand; lazy building is
  confirmed.
- **Prerequisite B is closed.** #438 is merged; the `[#438]` markers are
  gone and step 12 is an ordinary step. The "do not merge before #438"
  rule became "not before #450's prose-swift PR and #527".
- **Vips gate in tests.** Nothing public was added, so the app-local gate
  stays, now specified: `Tests/AppTests/Support/TestVips.swift`, a `PATH`
  lookup matching ADR 0084 G8 (no child process), with the framework's
  skip message. `TestImages` is still `package`; the port keeps reading
  its own seed PNGs.
- **Apt package and README line.** `libvips-tools` with
  `--no-install-recommends`, and `brew install vips`; both are ledgered to
  #450, so this plan no longer adds them, only checks them.
- **Dockerfile expectations.** Outside development and testing a
  registered variant set refuses to boot without `vips`
  (`AttachmentError.vipsUnavailable`); the old 503 arm is gone. Added to
  Risks.
- **ADR 0085.** A new prerequisite C (#527, open: the ADR is accepted, the
  code is not on master). The form gets `id="profile_form"` and a
  `RenderedForm` round-trip test, `editFormRoundTrips`, which waits for
  #527. The 422 re-render and the upload tests (`TestBrowser.multipart`)
  are unchanged.
- **Tests.** `variantsAreSquareWebP` also checks `nosniff` and a
  128×128 source; always-run variant assertions remain status only, for a
  new reason (vips present or absent on the host).
- **Prerequisite A (#450's storage switch) is unchanged** and still
  unmerged.

## Amended after #450 (prose-swift 6cb459b, cumulus 6b657ae)

Re-read on 2026-12-17: in prose-swift, `ImageVariant.swift`,
`configure.swift`, `DevData.swift`, `DevUploads.swift`, `seeds.swift`, the
`Dockerfile`, `README.md`, `.gitignore`, `routes.swift`,
`admin_sidebar.html`, `AdminIcon.swift`, the settings controller and
routes, and in `Tests/AppTests` `Support/TestImages.swift`,
`Support/AdminSettingsTestDatabase.swift`, `Support/PostsTestDatabase.swift`,
`FeaturedImageVariantTests.swift`, `AdminPostsFeaturedImageTests.swift`,
`AdminSettingsTests.swift` and `SeedsTests.swift`; in cumulus, ADR 0086,
ADR 0084's #535 amendment, ADR 0069's #502 notes and the M5 ledger. This
section supersedes the earlier amendment where they differ (the
`TestVips.swift` file and the "#527 is open" prerequisite are gone).

- **Prerequisite A (#450) is closed.** Step 1 only verifies the bases.
  The "shared base" file list, the stop-and-ask gate and the merge-order
  rule are removed; `configure.swift`, the Dockerfile, compose, the
  README's vips text and `.gitignore` are not touched.
- **Variants are declared as before**: add `case avatar96, avatar128` to
  #450's `ImageVariant` (its comment reserves them for this issue).
- **#535 / #542 ("variant slots") changes nothing in declaration or
  reference.** It bounds the builder's queue (10 s slot wait, a 10-minute
  memory of a timed-out variant). One risk line added: a variant request
  can be a 503.
- **#537 / ADR 0086: the computed-property fallback is dropped.** The
  templates call `avatar.url(ImageVariant.avatar96)` directly, as #450's
  `responsive_image.html` does; `Identity.swift` needs no `import
  CumulusCore`.
- **#527 / ADR 0085: `editFormRoundTrips` is unblocked** and is an
  ordinary test; prerequisite C is closed.
- **Seeds.** #450 already stores the avatars and passes the store into
  `DevData.seed`; it writes the stored path into `avatarPath`. Step 10
  shrinks to changing that helper to return the attachment, plus the
  Markdown bios. `seeds.swift` and `DevUploads.swift` drop out of Files
  to Touch.
- **Tests reuse #450's helpers.** `TestImages` (the port's own),
  `Vips.isAvailable`, `FeaturedImageVariantTests.fetch` / `harbour()`,
  `AdminPostsFeaturedImageTests.pngHeader`, the `AdminSettingsTestDatabase`
  shape and a suite-local `submit`. Dropped from the plan:
  `Support/TestVips.swift`, the `AdminBrowser` multipart helper, the
  temporary-root edits to `PostsTestDatabase` and `SeedsTests` (already
  there), the hand-written PNG header. Added: one `webPSize` helper beside
  `webPWidth`. The header (`nosniff`) assertions are left to cumulus's own
  serving tests, since the port's fetch helpers return no headers.
- **Sidebar and routes.** Profile goes above the admin-only block that now
  holds Settings and Navigation; the href pin gains `/admin/profile/edit`
  before `/admin/settings/edit`. `RequireAdmin` is still not used, and the
  plan now says why the two admin-only sibling forms are not the model.
- **Order of Operations** is twelve steps; the old step 12 (variant bytes,
  round trip, deploy) folded into the tests and the gate.
- **Complexity:** medium, unconditional.
- **Framework gaps:** none new.

## Amendment: review fixes

Written 2026-12-17 after the review of prose-swift#62 (b75c0f2) and
cumulus#559: no blockers, two should-fix items and three nits. The
re-gate runs against the cumulus checkout at f6ea85d (#551's
variant-builder fix and #555's `req.back(or:)`; neither changes anything
this port calls). Fix 1 and the nits are planned in full. **Fix 2 cannot
be planned as the review words it: it meets an accepted ADR and a
framework gap, so it stops here for a decision** (see Fix 2).

### Fix 1: the bio sanitizer deviation is documented and pinned

The code stays: `Identity.bioHTML(from:)`
(`prose-swift/app/models/Identity+Draft.swift:65-68`) cleans the rendered
Markdown with `HTMLSanitizer.comment` (the issue's own "Rails analogue /
deliberate divergence" asks for that preset), where Prose prints
`bio_html` through Rails' default `sanitize`. Two visible results are not
written down anywhere: a Markdown image in a bio is dropped (the comment
preset has no `img`; Rails' default list has), and every bio link gets
`rel="nofollow noopener" target="_blank"`.

Files:

- `prose-swift/README.md`, section "### Profile", list "Where it differs
  from Prose" — add one item:
  "The bio is cleaned with the comment sanitizer, not Rails' default
  `sanitize`: an image in a bio (`![alt](url)`) is dropped, headings below
  `h3`, tables and task lists are flattened to their text, and every link
  gets `rel="nofollow noopener" target="_blank"`. Prose keeps the image
  and adds nothing to links." Check the "flattened" wording against what
  the test below renders before committing it; write only what is seen.
- `prose-swift/app/models/Identity+Draft.swift` — in `bioHTML(from:)`'s doc
  comment, one sentence naming the same two results as a deliberate
  divergence (owner-reviewed, cumulus#449). No code change.
- `prose-swift/Tests/AppTests/IdentityProfileTests.swift` — a new pure
  case. The existing `bioHTMLFromMarkdown` pins bold, strikethrough, the
  autolink's `href`, the hard break and the three hostile inputs; it pins
  neither the image nor the link attributes.

Test (Swift Testing, no Mongo), `bioDropsImagesAndMarksLinks`, "a bio's
image is dropped and its links open in a new tab, unfollowed":

- `Identity.bioHTML(from: "![a cat](https://example.com/cat.png) and [site](https://example.com)")`
  does not contain `<img` and does not contain `cat.png`;
- it contains `href="https://example.com"`, `rel="nofollow noopener"` and
  `target="_blank"`, each asserted as its own substring (attribute order
  is the sanitizer's, not this test's);
- an autolink (`https://example.org` alone) carries the same `rel` and
  `target`.

If the image's alt text survives as text, pin that too (`a cat`), so the
README line can say so.

### Fix 2: an absent form key clears its field — stopped, needs a decision

**What the review saw is real.** `Identity.apply`
(`Identity+Draft.swift:26-33`) copies every optional as decoded, and
`req.form` decodes an absent key and a blank value both as `nil`. A PATCH
carrying only `name` therefore clears handle, bio and the three links,
where Rails' `update(permit(...))` leaves unsent attributes alone. The
browser form is not affected: it always sends all six text fields.

**Why it is not planned as "fix to Rails semantics":**

1. **It is ADR 0027 decision 3, settled and on purpose**, not an oversight
   of this port: "A `Draft` is the whole form. An absent optional decodes
   as nil and an absent `Bool` as false, and `apply` writes both. Rails
   leaves an attribute alone when its param is absent. A form that shows
   fewer fields therefore needs its own `Draft`". `req.form`'s doc comment
   repeats it ("the Draft is applied whole, so an absent field is written,
   not skipped"), and every other form in the port (`Post`, `Page`,
   `NavigationItem`, `SiteSetting.Form`, `EmailSettings`) behaves the same
   way. A profile-only exception would contradict the ADR.
2. **Cumulus has no accepted way to tell absent from present-blank in a
   form.** Read at f6ea85d:
   - `Patch<Value>` (`Sources/CumulusCore/JSON/Patch.swift`) does exactly
     this, but ADR 0070 decision 3 accepts it for `req.json` bodies only
     and says of sharing types between the two readers "allowed, not
     offered".
   - Its `KeyedDecodingContainer` overload is decoder-agnostic, so a
     `Patch<String?>` field in a form Draft would probably compile and
     read presence (`FormDecoder`'s keyed container answers `contains`
     from the sent keys). **Not probed.** Two things read from the source
     say it would not behave under the form rules: a present blank value
     would arrive as `.set("")`, not `.set(nil)` (the blank-is-nil rule
     lives in the keyed `decodeNil(forKey:)`, which this path does not
     call), and `RenderedForm.unsetFields(of:)` reflects optionals and
     `Bool`s only, so a `Patch` field is never listed and the ADR 0028
     round-trip check silently stops catching a misspelt field name.
   - A hand-written `init(from:)` on `Identity.Draft` calling
     `container.contains(_:)` would work today. It is the app-side
     workaround the port rules forbid: it re-decides ADR 0027 decision 3
     in one model, and it defeats `unsetFields` the same way.

   So this is a **framework gap that needs an ADR** before any code:
   "partial form updates: `Patch` in a form Draft" (`kind:gap`,
   `area:core`, `needs-adr`, extending 0027 decision 3 and 0070 decision
   3, touching 0028 decision 2 / 0085). Nothing is worked around in
   prose-swift.
3. **Prime directive 2 (no speculative features) applies to that ADR.**
   The pulling need would have to be named: no Prose page and no API
   client sends a partial profile form (the JSON API of #463 has `Patch`
   already). Prose's own partial PATCHes are in its test file only.

**What the owner decides** (the coordinator relays; this plan does not
choose):

- **(a) Keep ADR 0027's semantics and say so.** Then the fix is
  documentation and a pin, no framework work:
  - `prose-swift/README.md`, "### Profile", "Where it differs from Prose":
    "The form is applied whole (cumulus ADR 0027): a request that leaves a
    field out clears it, where Rails leaves an unsent attribute alone. The
    page always sends every field.";
  - `Identity.apply`'s doc comment says the same and cites the ADR;
  - `AdminProfileTests`, `anAbsentFieldIsClearedLikeABlankOne`: a PATCH
    with only `_method` and `name` leaves `name` saved, the handle, bio
    and links `nil`, **and the avatar unchanged** (`attach` with a `nil`
    file keeps it: the one part of the review's requested test that holds
    today).
- **(b) Rails semantics.** File the gap above, run `/design-api`, land the
  ADR and the framework change, then return here. The ADR must decide at
  least: whether a form Draft may hold `Patch` fields; what a present
  blank is (`.set(nil)` for `Patch<String?>`, to keep "a blank handle
  clears it"); how `RenderedForm.unsetFields(of:)` and the round-trip
  test treat a `Patch` field; whether `Bool` (absent is `false` today)
  can be a `Patch`. Only then are the port's steps writable; in outline:
  `Identity.Draft`'s six text fields become `Patch<String?>` (name
  included: an absent name would then keep the stored one, as Rails
  does), `apply` calls `patch.x.apply(to: &x)`, `normalize()` is
  unchanged, and the tests are the review's two (`name` alone keeps the
  handle, bio, links and avatar; `handle=` still stores `nil` and takes
  the author off `/authors`) plus the existing round trip, still passing
  with every field set.

**Owner decision (2026-12-17): (a).** Keep ADR 0027's semantics, document the difference from Prose, and pin it with a test. No gap is filed.

**Recommendation: (a) now, and file the gap for (b) only if a real caller
appears.** The observable defect needs a hand-written request, the
behaviour is the framework's recorded choice for every form, and (b) is
new framework API with no Prose page pulling it. If the owner still wants
(b), it is its own issue and ADR, not a review fix on this PR.

Until that decision, **do not change `Identity.apply`**.

### Nits (do with Fix 1)

- **README, "### Profile", the avatar paragraph.** "of at most 10 MB and
  40 megapixels" is wrong about the first number: the cap is on the whole
  request body (the multipart form, every field included), answered with
  413 before the form is read, not on the file. Rewrite as: "The avatar
  must be a JPEG, PNG, GIF or WebP image of at most 40 megapixels,
  recognised by its contents; anything else is refused and the stored
  avatar kept. A request over 10 MB in all is refused with 413 before the
  form is read." (README line 250 already words the posts form this way;
  line 416 has the same "at most 10 MB" slip for another form and is not
  this issue's.)
- **`app/models/Identity+Profile.swift:39`.** The doc comment line
  "derives from the Markdown ``bio`` and sanitizes. Every `<…>` run is
  removed and the five" is 98 columns where its neighbours wrap near 78.
  Re-wrap the paragraph by hand; `swift format` does not re-flow comments
  and the limit (110) is not exceeded, so this is cosmetic only.
- **This plan.** The first amendment ("Amended after #438") is now marked
  superseded in its heading and first paragraph.

### Order

1. Fix 1's test first (`bioDropsImagesAndMarksLinks`); read its rendered
   HTML and settle the README wording from it.
2. README: the sanitizer item and the avatar paragraph. Doc comments in
   `Identity+Draft.swift` and `Identity+Profile.swift`.
3. Fix 2: nothing, until the owner picks (a) or (b). If (a), add its
   README item, doc comment and `anAbsentFieldIsClearedLikeABlankOne` in
   the same commit.
4. Fast-forward nothing by hand: the coordinator has the cumulus checkout
   at f6ea85d. `bin/check` in prose-swift against it; state the result
   and whether vips was installed in the PR.
5. cumulus#559: this amended plan only; no source change. If (b) is
   chosen, the gap issue gets its own ledger line under #449.

### Non-goals of this amendment

- Changing the sanitizer preset, or adding a bio preset that keeps
  images.
- A custom `init(from:)` on `Identity.Draft`, a `Patch` field in a form
  Draft, or any other way of reading key presence from `req.form` before
  an ADR allows it.
- Fixing README line 416's "at most 10 MB" for the other form.
