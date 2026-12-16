# Issue #445: Port: pages admin — list, write, autosave, publish and delete static pages

Planned 2026-12-16 against cumulus `e898a5e` (master), prose-swift
`deb6eb8` (origin/master, branch `issue-445-pages-admin`), prose-rails
`c176ff7`. Everything below was read from those trees; nothing was built
or run for this plan (the prose-swift worktree has no `.build`). Claims
that need a build to confirm are marked **unprobed** and step 2 probes
them first.

## Understanding

Add `/admin/pages` to prose-swift: index, new, create, edit, update and
destroy for `Page`, keyed by slug, with no `show`. It is a straight port
of Prose's `Admin::PagesController` (`app/controllers/admin/pages_controller.rb`)
and `page.rb`, built as a twin of the port's existing
`Admin.PostsController`: the same `FormOutcome` answers (browser redirect
or 422 page; `Accept: application/json` gets `{slug, url, edit_url}` or
422 `{errors}`), the same autosave wiring, the same `beforeSave`
publishing fix.

**Where the code goes.** All Swift lands in **prose-swift**, in the
worktree `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-445`
(branch `issue-445-pages-admin`). It consumes Cumulus by path dependency
`../cumulus` = `/Users/nwwatson/Projects/full-stack-vapor/cumulus`
(master `e898a5e`), which is read-only for this issue. The only cumulus
change is the ledger tick (and this plan file) from the cumulus worktree.

**No framework gap was found.** Every API the port needs exists at
`e898a5e` and is already used by the posts admin: `Resources(in:param:…)`,
`FormOutcome.redirect(to:notice:json:)` and `.invalid(_:json:)`
(`Sources/CumulusCore/FormOutcome.swift:88,114`), `req.form`,
`ValidationRule` `.presence/.length/.unique/.format/.custom`, the
`beforeValidation`/`beforeSave` hooks, `HTMLSanitizer`, the
`new`/`edit` alias of ADR 0037. Cumulus has no `.exclusion` rule; the
reserved-slug check is a `.custom` rule, which is the designed escape
hatch (the post model already uses `.custom` for its blank-slug message),
not a workaround. If the build shows otherwise, **stop and file the gap
in nwwatson/cumulus** (prose-swift `CLAUDE.md`, "The one rule"); do not
work around it in the app.

**What Prose actually does** (read from source, where it differs from or
sharpens the issue text):

- Any signed-in user may use the pages admin, writers included
  (`Admin::BaseController` has only `require_authentication`; there is no
  `require_admin` on `PagesController`). Only the "Manage navigation"
  link is admin-only.
- Validation order, which is the order of the error list:
  `validates :title, presence`; `validates :meta_description, length: {
  maximum: 160 }`; `slugged_from` (`presence`, `uniqueness`, `format`, in
  that order, `concerns/sluggable.rb:15`); then `validates :slug,
  exclusion: { in: RESERVED_SLUGS, message: "is reserved" }`. Messages:
  `Title can't be blank`, `Meta description is too long (maximum is 160
  characters)`, `Slug can't be blank`, `Slug has already been taken`,
  `Slug must be URL-safe (lowercase letters, numbers, hyphens)`, `Slug is
  reserved`.
- The format rule has no `allow_blank`, so a blank slug (blank title too)
  gets both "can't be blank" and the URL-safe message, exactly as for
  posts (`Post+Write.swift` handles this with a `.custom` rule because
  Cumulus `.format` passes blank).
- Two reserved slugs, `subscriber_session` and `handle_availability`,
  contain `_` and so also fail the format rule: they answer with both
  "must be URL-safe" and "is reserved".
- Slug generation does not avoid reserved words: a blank slug with the
  title "Admin" becomes `admin` and the save is refused with "Slug is
  reserved". The port keeps that.
- `published_at` is permitted but no field sends it, and nothing sets it
  to nil when a page goes back to draft. The port's `Page.Draft`
  therefore has no `publishedAt`, and `apply` never touches it: a page
  returned to draft keeps its date and is off `/:slug` because of its
  status; republishing it makes it live again at once with the old date.
- `index` is `Page.order(:title)`. Prose runs on SQLite (binary
  collation), and MongoDB's default sort is binary too, so the order is
  the same (uppercase before lowercase).
- Notices: "Page created.", "Page updated.", "Page deleted."
  (`config/locales/en.yml:1068-1071`). Other strings are listed under
  step 5.
- The sidebar link is "Pages", icon `document-text`, in the Content
  section after "All Posts" and its sub-links
  (`app/views/layouts/_admin_sidebar_content.html.erb:31`; the issue
  cites the file under `shared/`, which is wrong).

**A second Prose defect, flagged (read, not run).** Prose's
`admin_page_editor.html.erb` never sets
`data-autosave-form-selector-value` or `…-title-selector-value`, so
`autosave_controller.js` uses its defaults `#post_form` and
`#post_title`. The page form's id is `page_form`, so
`querySelector("#post_form")` is null and `new FormData(null)` throws:
as written, Prose's page autosave cannot save (and the form has
`submit->autosave#preventSubmit` and no button). Only the newsletter
layout sets the selectors. The port sets both values on the page
templates (`#page_form`, `#title`), which satisfies "the port's
`autosave_controller.js` works on the page form unchanged": the script
file is not edited. This falls under owner decision 2 (fix Prose's
defects); say so in the PR body.

**Interpretations this plan is written against (flagged):**

1. **Seeds.** The criterion "Seeds include a draft page" is already
   satisfied: `app/seeds/DevData.swift:100-102` seeds "Colophon"
   (`Slugs.draftPage`, status draft) and `SeedsTests.swift:230` pins it.
   No seed file is edited. The implementer re-checks this in step 1 and
   states it in the PR body.
2. **"Manage navigation" link.** Draft 19's route
   (`Routes.adminNavigationItems`, cumulus #446) does not exist in
   prose-swift at `deb6eb8` (`grep -rn "adminNavigation" app` is empty).
   The note "Pages aren't added to the site menu automatically." is
   rendered without the link, with a `TODO(cumulus#446)` comment holding
   the link's markup. Step 1 re-checks; if #446 has merged by then, the
   link is rendered for admins only (branch B in step 5 and in the
   tests).
3. **No drawer.** The full-screen `admin_page_editor` layout is draft 24.
   The page form is one form in `Layouts.Admin`, writing area first, the
   settings fields below it, a Save button, and the delete form at the
   foot of the edit page: the shape the port's post form has today.
4. **Shared files that must change.** The sidebar link and the new write
   routes move three existing pins (see Files to Touch). These edits are
   the minimum; no shared helper is changed, and every new helper is a
   new file.

## Milestone

M5, track B (admin parity), `docs/issues/m5/README.md` ledger line
`- [ ] #445 (18-port-pages-admin)`. The Prose need: the port serves
static pages at `/:slug` but they can only be written in Rails
(`app/controllers/admin/pages_controller.rb`); Rails cannot be switched
off until "About" can be edited in the port. Owner decisions that apply
(M5 ledger, 2026-12-15): keep all features, fix Prose's defects
(decision 2), English only.

## ADR Coverage

No new app-developer-facing API surface. The issue's "App-developer API"
block is app code in prose-swift written against accepted ADRs:

- ADR 0010 (routes builder) and ADR 0037 (`new`/`edit` alias):
  `Resources(in:param:…)`.
- ADR 0027 (form requests and responses) and ADR 0063 decision 6 (the
  JSON twin of `FormOutcome`): `req.form`, `.redirect(to:notice:json:)`,
  `.invalid(_:json:)`.
- ADR 0026 and ADR 0030 (writes, hooks, validation rules): `validations`,
  `beforeValidation`, `beforeSave`, `.custom`.
- ADR 0031 (HTML sanitizer): `HTMLSanitizer.post` for the body.
- ADR 0032 (form token, `TestBrowser`): the tests.

Nothing is missing; `/design-api` is not needed.

## Files to Touch

All paths are relative to
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-445` unless they
start with `docs/` (cumulus worktree).

**New files (prose-swift):**

- `app/config/admin_pages_routes.swift` — `extension Routes { static let
  adminPages = Resources(in: admin, param: "slug", index:, new:, create:,
  edit:, update:, destroy:) }`, a copy of the first declaration in
  `app/config/admin_posts_routes.swift` with the Rails analogue
  (`resources :pages`, `routes.rb:132`, `Page#to_param` is the slug, no
  `show`).
- `app/controllers/admin/AdminPagesController.swift` — `extension Admin {
  struct PagesController: Controller }` with `SavedPage: Content`
  (`slug`, `url`, `edit_url`), `index`, `new`, `create`, `edit`,
  `update`, `destroy`, and private `renderNew`/`renderEdit`. Named like
  its sibling `AdminPostsController.swift`.
- `app/models/Page+Write.swift` — `Page.init(authorID:)`,
  `Page.reservedSlugs`, `validations`, `beforeValidation` (slug from
  title), `beforeSave` (publish date, clean body, `bodyPlain`).
- `app/models/Page+Draft.swift` — `Page.Draft` and `mutating func
  apply(_:)`.
- `app/models/Page+View.swift` — `Page.errorHeading(count:)`,
  `Page.Status.label` ("Draft", "Published") and the ordered list of
  statuses the select offers. In a new file so `Page.swift` is not
  edited (draft 19 edits `Page.swift`).
- `app/views/admin/pages/index.html` — the list (mobile cards and desktop
  table) and the empty state; generates `AdminPagesIndex`.
- `app/views/admin/pages/new.html` — `AdminPagesNew`; autosave wrapper,
  form `page_form`, discard modal.
- `app/views/admin/pages/edit.html` — `AdminPagesEdit`; autosave wrapper,
  form `page_form` with `_method=patch`, delete form.
- `app/views/components/admin/page_fields.html` — `AdminPageFields`:
  title, body, status, slug, navigation note, meta description.
- `app/views/components/admin/page_status_badge.html` —
  `AdminPageStatusBadge(status: Page.Status, shrink: Bool)`. A new
  component because `admin/status_badge.html` takes `Post.Status` and is
  shared with the posts admin.
- `Tests/AppTests/AdminPagesTests.swift` — the request suite.
- `Tests/AppTests/AdminPagesAutosaveTests.swift` — the JSON twin, as an
  `extension AdminPagesTests` (same serialized suite, same database), as
  `AdminPostsAutosaveTests.swift` is to `AdminPostsTests`.
- `Tests/AppTests/Support/AdminPagesTestDatabase.swift` — the suite's own
  database `prose_swift_admin_pages_test`, a copy of
  `AdminPostsTestDatabase.swift` (drops `User`, `App.Session`,
  `Identity`, `SiteSetting`, `Page`, `Post`; runs the in-process `App db
  prepare`; inserts the site setting).

**Edited files (prose-swift), each the minimum:**

- `app/config/routes.swift` — one line: `adminPages` in the inner admin
  `Group`, directly after `restoreAdminPostVersion` and before
  `adminComments` (Rails' order, and away from the end of the list where
  sibling branches append).
- `app/views/components/admin_sidebar.html` — one line: `<AdminNavLink
  label="Pages" path={ Routes.adminPages.path().description } icon={
  .documentText } />` after the "All Posts" link, before "Comments".
- `app/helpers/AdminIcon.swift` — a `documentText` case and its `path`
  arm (Rails `AdminHelper::ICONS["document-text"]`, copied from
  `prose-rails/app/helpers/admin_helper.rb`), both placed directly after
  `document`, not at the end of the enum. An enum case cannot be added
  from another file, so this shared file must be edited.
- `Tests/AppTests/AdminPostsTests.swift` — `onlyThePostsRoutesWrite`
  (line ~782) pins every non-GET route in registration order. Add four
  entries after `"POST /admin/posts/:slug/post_versions/:id/restore"`:
  `"POST /admin/pages"`, `"PATCH /admin/pages/:slug"`, `"PUT
  /admin/pages/:slug"`, `"DELETE /admin/pages/:slug"`. Not a regression:
  the pin exists to make a new write route a deliberate edit.
- `Tests/AppTests/AdminLayoutTests.swift` — the whole-document pin
  (around line 76-90) gains the Pages link's lines between "All Posts"
  and "Comments"; `sidebarLinksOnlyWhatIsPorted` (line ~216) and its doc
  comment gain "Pages". Not a regression: the sidebar gained a link.
- `Tests/AppTests/AdminPostsViewTests.swift` — the same sidebar lines in
  its three whole-document pins (around lines 108, 380, 641). Write the
  new lines from the rendered output, not by hand (component calls add
  blank lines).
- `README.md` — a short "### Pages" paragraph after "### Posts" (line
  ~146): what `/admin/pages` does, the reserved slugs, the publish-now
  rule, that a writer may use it. Additive only.

**Not edited, on purpose:** `app/models/Page.swift`,
`app/controllers/admin/AdminPostsController.swift`,
`app/models/Post+Write.swift`, `app/javascript/controllers/autosave_controller.js`,
`app/views/components/admin/status_badge.html`,
`app/views/components/admin/discard_modal.html` (used, not changed),
`app/config/seeds.swift`, `app/seeds/DevData.swift`,
`Tests/AppTests/SeedsTests.swift`, `bin/demo-m1`,
`Tests/AppTests/Support/AdminBrowser.swift`,
`Tests/AppTests/Support/Fixtures.swift`.

**Cumulus worktree**
(`/Users/nwwatson/Projects/full-stack-vapor/cumulus/.claude/worktrees/cranky-hawking-1fe28a`):

- `docs/issues/m5/README.md` — tick `- [ ] #445 (18-port-pages-admin)`
  (line ~435) and name the prose-swift PR on that line; add a box for
  any follow-up issue filed.
- `docs/plans/issue-445.md` — this file (already present).

## Order of Operations

1. **Re-check the ground** (both repos, no edits). In the prose-swift
   worktree: `git fetch origin && git rebase origin/master`. Confirm
   `../cumulus` is on master at or after `e898a5e`. Then:
   - `grep -rn "adminNavigation" app` — empty means branch A (note
     without link); a hit means #446 landed, use branch B.
   - `grep -n "draftPage" app/seeds/DevData.swift Tests/AppTests/SeedsTests.swift`
     — the seeded draft page is still there.
   - `grep -n "adminPages\|/admin/pages" -r app Tests` — nobody else
     added it.
   - Re-read `Admin.PostsController`, `Post+Write.swift`,
     `Post+Draft.swift` and the three shared test pins named above;
     sibling branches (#483 posts, #462, #454, #475, #476, #388) may
     have moved them.
2. **Baseline and probe.** Run `bin/check` on the untouched branch with
   MongoDB up and record the result (the suite has one known
   intermittent failure, `TaxonomyControllerTests.swift:94`; name it if
   it appears). This also builds `.build`, which the worktree lacks.
3. **Model** (`Page+Write.swift`, `Page+Draft.swift`, `Page+View.swift`).
   - `init(authorID:)`: a new draft, empty title, slug and body
     (`SafeHTML(trusted: "")`), `showInNavigation` and `position` left
     at the model's defaults (`false`, `0`), `publishedAt` nil. Rails:
     `current_user.pages.build(status: :draft)`. `authorID` is an
     **Identity** id (the importer maps `author_identity_id`).
   - `Page.reservedSlugs: Set<String>`, the 17 words of `page.rb:16-20`
     exactly: `admin posts authors categories tags subscriptions feed
     sitemap robots up mcp subscriber_session handle handle_availability
     unsubscribe webhooks reading-list email-preferences`. Also keep
     them as an ordered array if the tests need a stable order; the
     words for routes the port does not have yet (`mcp`, `webhooks`,
     `handle`, `handle_availability`, `reading-list`) stay in.
   - `validations`, in this order: `.presence(\.title)`,
     `.length(\.metaDescription, max: 160)`, `.presence(\.slug)`,
     `.unique(\.slug)`, `.format(\.slug, Slug.format, message:
     Slug.formatMessage)`, a `.custom` adding `Slug.formatMessage` when
     the slug is blank, a `.custom` adding `"is reserved"` on `\.slug`
     when `reservedSlugs.contains(page.slug)`. Reuse the existing
     `enum Slug` from `Post+Write.swift` (read, do not move).
   - `beforeValidation`: fill a blank slug from `title.parameterized`
     with `-1`, `-2`, … while another **page** has it
     (`Page.where(\.slug == slug, \.id != id).exists`), a copy of the
     post hook. Posts and pages have separate slug spaces, as in Rails.
     `parameterized` does not transliterate (cumulus #254); do not fix
     that here.
   - `beforeSave`: when `status == .published` and `publishedAt == nil`,
     set it to `write.now` cut to the whole second (same expression as
     `Post+Write.swift`); then clean the body with
     `HTMLSanitizer.post.sanitize(bodyHTML.value)` and set `bodyPlain =
     PlainText.from(clean.value)`. No table of contents, no reading
     time, no heading ids: pages have none. Document the Prose defect
     and owner decision 2 in the `///`, as the post hook does.
   - `Page.Draft: Decodable, Sendable` with `title: String`, `slug:
     String?`, `status: Status`, `bodyHTML: String`, `metaDescription:
     String?` (the issue's API). `apply` copies title, `slug ?? ""`,
     status, `HTMLSanitizer.post.sanitize(draft.bodyHTML)`,
     `metaDescription`. It does not touch `publishedAt`,
     `showInNavigation` or `position`.
   - `Page+View.swift`: `errorHeading(count:)` → "1 error prevented this
     page from being saved:" / "N errors prevented this page from being
     saved:"; `Status.label`; a static ordered list `[.draft,
     .published]` for the select (an explicit list, since `CaseIterable`
     cannot be synthesized from another file).
   Verify: `swift build`.
4. **Routes and controller** (`admin_pages_routes.swift`,
   `AdminPagesController.swift`, the one line in `routes.swift`). Mirror
   `Admin.PostsController` action for action, minus mailing lists,
   notifications and versions:
   - `index`: `Page.where().sort(\.title).all(on:)`.
   - `new`: `Page(authorID: Current.user.value.identityID)`.
   - `create`: build, `apply(try req.form(Page.Draft.self))`, `create`;
     on `ValidationFailed<Page>` return `.invalid(renderNew…, json:
     ["errors": failed.errors.fullMessages])`; else `.redirect(to:
     Routes.adminPages.editPath(page.slug), notice: "Page created.",
     json: SavedPage(page))`. The JSON create answers 200, as posts do
     (ADR 0063 decision 6; Prose answers 201 and its script reads only
     `response.ok`).
   - `edit`: `Page.find(\.slug, slug, on:)`; an unknown slug is
     `ModelNotFound`, a 404.
   - `update`: find, apply, `save`; 422 re-render passes `savedSlug:
     slug` so the form still posts to the stored slug; success redirects
     to the new slug's edit path with "Page updated." and `SavedPage`.
   - `destroy`: find, then the ODM's `delete(on:)`
     (`CumulusData/Model+Write.swift:225`, returns `Bool`; call it the
     way `Post+Destroy.swift:31` does). A page has no dependents in
     Prose, so no app-side `destroy` method is needed. Then
     `.redirect(to: Routes.adminPages.path(), notice: "Page deleted.")`.
   - `SavedPage`: `slug`, `url` (`Routes.adminPages.path(slug)`),
     `edit_url` (`Routes.adminPages.editPath(slug)`), with the
     `CodingKeys` `SavedPost` has.
   Verify: `swift build` (the views of step 5 are needed for it to
   link; do 4 and 5 together if simpler).
5. **Views.** Copy structure and classes from the posts views and from
   the ERB named; strings are Prose's `config/locales/en.yml` values.
   - `index.html`: title `"Pages — \(Current.site.value.name)"`, heading
     "Pages", "New Page" button; mobile cards and desktop table from
     `prose-rails/app/views/admin/pages/index.html.erb` (columns Title,
     Status, Slug, Actions; `/{ page.slug }` in `font-mono`; "Edit"
     link); empty state "No pages yet" / "Create your first page to get
     started." / "New Page" in the markup the posts index uses for its
     empty state.
   - `page_status_badge.html`: green for published, gray for draft, the
     class order of `admin/status_badge.html` (`… font-medium
     flex-shrink-0 bg-… text-…` when `shrink`).
   - `new.html` / `edit.html`: the posts pages with these changes:
     layout titles "New Page — …" / "Edit Page — …"; headings "New Page"
     / "Edit Page"; back link label "Pages" to `Routes.adminPages.path()`;
     on the wrapper `data-controller="autosave"`,
     `data-autosave-back-url-value`, `data-autosave-url-value`
     (`path()` for new, `path(savedSlug)` for edit),
     `data-autosave-method-value` (`POST`/`PATCH`),
     `data-autosave-persisted-value`, **`data-autosave-form-selector-value="#page_form"`**
     and `data-autosave-title-selector-value="#title"`; form
     `id="page_form"` with the same `data-action` as `post_form`;
     `FormErrors heading={ Page.errorHeading(count: errors.count) }`;
     `<AdminPageFields page={ page } />`; a Save button. `new.html` ends
     with `<AdminDiscardModal title="Discard page?" message="This page
     hasn't been saved yet. Are you sure you want to discard it?" />`.
     `edit.html` ends with the delete form: `id="delete_page_form"`,
     `class="button_to"`, `_method=delete`, the token field,
     `data-autosave-rebase="action"`, button "Delete page" with
     `data-turbo-confirm="Are you sure you want to delete this page?
     This cannot be undone."`. No versions section.
   - `page_fields.html`: title textarea (`id="title"`, `name="title"`,
     placeholder "Page title", `autogrow`), `<hr>`, body textarea
     (`id="bodyHTML"`, `name="bodyHTML"`, value `{ page.bodyHTML.value }`,
     as the post form), then status select (`id`/`name` `status`, the
     two options, no `status-toggle` controller and no date field), slug
     input (placeholder "auto-generated-from-title", help
     "URL-friendly identifier. Pages are served at /{slug}." — the
     braces are literal text and must be written `/\{slug\}` in the
     template, ADR 0002), the navigation note `<p class="text-xs
     text-gray-500">Pages aren't added to the site menu
     automatically.</p>`, and the meta description textarea
     (`maxlength="160"`, label "Meta description", placeholder "Brief
     description for search engines...", help "Up to 160 characters.
     Used by search engines.").
     - Branch A (no #446 route): the note has no link; add a template
       comment `TODO(cumulus#446)` that names the link to add: for
       `Current.user.value.role == .admin` only, `<a class="font-medium
       text-gray-900 underline hover:text-gray-600" href={
       Routes.adminNavigationItems.path() }>Manage navigation →</a>`.
     - Branch B (route exists): render that link inside `@if
       Current.user.value.role == .admin { … }` using the route name
       #446 actually declared.
   Verify: build, then load `/admin/pages`, `/admin/pages/new` under
   `cumulus dev` or through the tests of step 7.
6. **Sidebar.** Add `AdminIcon.documentText` and the one sidebar line.
   Update the four whole-document pins and `sidebarLinksOnlyWhatIsPorted`
   from the rendered output. Verify: `swift test --filter
   AdminLayoutTests` and `--filter AdminPostsViewTests`.
7. **Tests** (see Test Strategy): `AdminPagesTestDatabase`,
   `AdminPagesTests`, `AdminPagesAutosaveTests`, and the route pin in
   `AdminPostsTests.onlyThePostsRoutesWrite`. For the two body-cleaning
   calls (`apply` and `beforeSave`) remove each one alone and confirm a
   test fails; put the test's name in the PR body.
8. **README** paragraph.
9. **Gate.** `swift format --in-place --recursive app Tests`, then
   `bin/check` with MongoDB up. Because new files are added under
   `app/views/admin/pages/` beside same-named files in other folders and
   the generated type names are new, also build once in a
   `swift:6.2-noble` container on its native filesystem if Docker is
   available (path case and the Swift 6.2 existential-compile hang are
   Linux-only faults); say in the PR body whether this was run.
10. **prose-swift PR** in `nwwatson/prose-swift` from
    `issue-445-pages-admin` to `master`. Body: what was ported; the two
    Prose defects fixed (publish date; autosave selectors) under owner
    decision 2; the seeds criterion was already met; branch A or B for
    the navigation link; the shared files edited and why; the `bin/check`
    result (and the container result or "not run"). Rebase on
    `origin/master` first: the three shared test pins and
    `routes.swift`/`admin_sidebar.html` are where sibling PRs will
    conflict; resolve by keeping both sides' lines in registration and
    render order.
11. **cumulus PR** against `master` from this cumulus worktree: tick
    #445 in `docs/issues/m5/README.md`, link the prose-swift PR, include
    this plan file, `Closes #445`. Run cumulus `bin/check` and state the
    result (docs-only change). Merge it after the prose-swift PR merges,
    as M4 did with prose-swift#32 and cumulus#419. Commit messages in
    both repos: imperative subject, body says "Serves M5".

## Test Strategy

Swift Testing, real MongoDB, no mocked driver. Both new files form one
suite: `@Suite("Admin pages", .serialized, .enabled("MongoDB unreachable
(CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }) struct
AdminPagesTests`, every test inside `AdminPagesTestDatabase.withApp`,
signing in through `AdminBrowser.signIn` and loading each form page
before posting so the token is the page's (the pattern of
`AdminPostsTests.withSignedIn`, `create`, `update`). The suite brings its
own `submitted(_:form:_:)`, `sendJSON` and `jsonObject` helpers (copies
of the private ones in the posts suites, with the page form's field
names `authenticity_token, _method, title, bodyHTML, status, slug,
metaDescription`); it does not call or change the posts suites' helpers.
Public pages are read with `HTTP.get(app, "/<slug>")` in the same
process.

`AdminPagesTests` cases, by acceptance criterion:

- **Index.** `listsPagesByTitle`: pages inserted as "Zebra", "About",
  "Middle" list in title order, each with its badge ("Published" green,
  "Draft" gray), `/slug` and edit link. `emptyState`: no pages shows "No
  pages yet" and the "New Page" link. `pagesIsActiveOnTheIndex`: the
  sidebar's Pages link has the active classes on `/admin/pages` and the
  inactive ones on `/admin`.
- **Create.** `titleAloneMakesADraft`: 303 to `/admin/pages/about/edit`,
  the edit page shows "Page created.", stored `status == .draft`,
  `authorID == user.identityID`, `publishedAt == nil`,
  `showInNavigation == false`. `blankSlugGetsASuffix`: a second "About"
  becomes `about-1`. `createCleansTheBody` and `updateCleansTheBody`: a
  body with `<script>` and `onclick` is stored cleaned, `bodyPlain` is
  the text. `refusedFormShowsTheCleanedBody` (pins the `apply` call) and
  a direct model test saving a `Page` built with `SafeHTML(trusted:)` of
  dirty HTML (pins the `beforeSave` call): one pin per call, as the
  posts suite has.
- **Validation** (each answers 422 with the form and the message, and
  writes nothing): `blankTitle` ("Title can't be blank", "Slug can't be
  blank", the URL-safe message, in Prose's order, under the heading "3
  errors prevented this page from being saved:"); `longMetaDescription`
  (161 characters refused, 160 accepted); `badSlugs` (parameterized over
  `"About"` and `"about us"`: URL-safe message); `takenSlug` ("Slug has
  already been taken"); `reservedSlugs`, a parameterized test over a
  **literal list of the 17 words written out in the test** (not
  `Page.reservedSlugs`), each expecting "Slug is reserved", plus one
  `#expect(Page.reservedSlugs == Set(literal))` so neither side can
  drift from `page.rb:16-20`; `reservedTitle` (blank slug, title "Admin"
  is refused with "Slug is reserved").
- **Publish.** `publishingMakesThePageLive`: a draft is 404 at `/slug`;
  saving it as published answers 303 and "Page updated.", `publishedAt`
  is between the instant before the save (cut to the second) and after
  it and has no fraction, and `/slug` is 200 with the title and body.
  `createAsPublishedIsLive`: the same from the new form.
  `backToDraftHidesThePage`: saving back to draft makes `/slug` 404 and
  keeps the stored date; `republishingKeepsTheDate`.
- **Slugs.** `renamingMovesThePublicURL`: a published page renamed
  `about` → `about-us` is 200 at `/about-us`, 404 at `/about`, the edit
  page moved, one page stored. `refusedUpdatePostsToTheStoredSlug`.
  `clearingTheSlugGivesItBack`. `theSlugNewWorks`: a page titled "New"
  can be opened at `/admin/pages/new/edit` (ADR 0037).
- **Destroy and 404.** `deleteRemovesThePage`: the edit page's
  `delete_page_form` has the `data-turbo-confirm` text; posting it
  answers 303 to `/admin/pages`, the index shows "Page deleted.", the
  page is gone and `/slug` is 404. `unknownSlugIs404`: GET edit, PATCH
  and DELETE of an unknown slug answer 404. `noShowPage`: GET
  `/admin/pages/about` is 404.
- **Access.** `signedOutIsRedirected`: all six routes answer 303 to
  `/admin/session/new` and write nothing. `writeWithoutTokenIsRefused`:
  create, update and delete with cookies only
  (`AdminBrowser.cookiesOnly`) answer 422 and write nothing.
  `aWriterCanWritePages`: a user with `role: .writer` creates a page
  (Prose has no admin check here).
- **Navigation note.** `navigationNote`: new and edit show "Pages aren't
  added to the site menu automatically.". Branch A: neither an admin nor
  a writer sees "Manage navigation". Branch B: an admin sees the link to
  the #446 path, a writer does not.
- **Form shape.** `formSendsOnlyDraftFields`: the form has no
  `showInNavigation`, `position` or `publishedAt` field; an update
  leaves a stored `showInNavigation`/`position` unchanged.

`AdminPagesAutosaveTests` (`extension AdminPagesTests`), sent as the
script sends them (URL-encoded fields, `Accept: application/json`, token
in body and `X-CSRF-Token`, a real PATCH after the first save):

- `jsonCreate`: 200, JSON content type, body exactly `{"slug": "hello-world",
  "url": "/admin/pages/hello-world", "edit_url":
  "/admin/pages/hello-world/edit"}`, no flash cookie.
- `followingPatchUpdates`: PATCH updates and follows a slug change.
- `invalidAnswers422`: an invalid create and an invalid update answer
  422 `{"errors": [...]}` (non-empty) and store nothing new.
- `jsonUnknownSlugIs404`, `tokenIsChecked` (JSON save without the token
  is 422).
- `pagesWireAutosave`: new and edit carry `data-controller="autosave"`,
  the url, method and persisted values, `data-autosave-form-selector-value="#page_form"`,
  `data-autosave-title-selector-value="#title"`, the status target, the
  back action and the discard modal, and the form's id is `page_form`
  with an element `id="title"` inside it. This is the proof that the
  unchanged `autosave_controller.js` finds the form; the script itself
  has no test runner in this repo, so say in the PR body that the
  browser behaviour was checked by hand under `cumulus dev` (or was
  not).

**Existing tests that change, and why none is a regression:**
`AdminPostsTests.onlyThePostsRoutesWrite` (four new write routes),
`AdminLayoutTests` whole-document pin and `sidebarLinksOnlyWhatIsPorted`,
and the three whole-document pins in `AdminPostsViewTests` (one new
sidebar link). `SeedsTests`, `PagesControllerTests` and
`ImportIntegrationTests` must pass unchanged: no model is added, no seed
changes, and the importer writes pages with `insert` (no hooks, no
validations), so an imported page with any slug still loads.

No golden files (no template-compiler change) and no generator tests (no
generator change).

## Non-Goals

- No full-screen `admin_page_editor` layout, drawer or `editor-drawer`
  controller (draft 24, #451).
- No Lexxy, attachments or embeds beyond what `HTMLSanitizer.post`
  already allows (#255, draft 10).
- No change to `showInNavigation`, `position`, `Page.navigation`, the
  masthead or the exporter rows; no navigation admin (draft 19, #446).
  Do not remove those fields from the seeds or fixtures either.
- No page versions, previews or scheduled pages: Prose has none.
  `Page.Status` stays `draft`/`published`.
- No `publishedAt` field on the form and no reset of the date on return
  to draft.
- No role check on the pages admin (Prose has none; the writers'
  permissions defect in the M5 ledger is about settings, not pages).
- No edit to `autosave_controller.js`, `Admin.PostsController`,
  `Post+Write.swift`, the shared `status_badge` or `discard_modal`
  components, `AdminBrowser`, or the posts suites' helpers. Do not
  extract a shared "editor resource" protocol or shared test helpers
  from posts and pages; two copies is the right amount now. If a third
  editor (newsletters already has its own) makes it worth it, file a
  follow-up.
- No move of `enum Slug` out of `Post+Write.swift`.
- No fix for `String.parameterized` transliteration (cumulus #254) and
  no collation work on the index sort.
- No new seed data, no change to `bin/demo-m1` or its `EXPECTED` line.
- No Published/Scheduled/Drafts sidebar sub-links for posts.
- No new Cumulus API (for example an `.exclusion` rule). If one seems
  needed, stop and file it.

## Risks

- **Merge conflicts with sibling sessions.** #483, #462, #454, #475,
  #476 and #388 edit prose-swift in parallel. The collision points are
  `routes.swift` (one line), `admin_sidebar.html` (one line),
  `AdminIcon.swift`, and the three shared test pins; any sibling that
  adds a write route or a sidebar link edits the same pins. Rebase late
  and regenerate the whole-document pins from rendered output after the
  rebase.
- **Unprobed until step 2-5 build:** that `/\{slug\}` renders as
  `/{slug}` in template text (ADR 0002 says so; `layouts/public.html`
  uses the escape inside a script); that `Page.Status` gets its label
  and list from another file without touching `Page.swift`; that a
  template prop named `page` of type `Page` compiles in the new views
  (it already does in `pages/show.html`).
- **Hidden second sanitize.** A request test passes with either body
  cleaning call removed; step 7's per-call mutant check is required.
- **Seeded pages have a `<div class="trix-content">` wrapper.** Editing
  "About" in the admin runs it through `HTMLSanitizer.post`; whatever
  the sanitizer does to that wrapper happens on first save.
  `pages/show.html` does not depend on the wrapper. Check the rendered
  page once under `cumulus dev` and note the result.
- **Importer coexistence.** `App import` refuses when `pages` is
  non-empty; a page written in the admin before an import blocks it
  (already true of posts). #476 retires the importer; nothing to do
  here.
- **A page slug that shadows a public route.** The reserved list covers
  every public literal the port has (`posts authors categories tags
  subscriptions subscriber_session unsubscribe email-preferences feed
  sitemap robots up admin`). A sibling that adds a new top-level public
  path must add its word here; a literal route beats the `:slug`
  catch-all anyway (ADR 0010 §3), so the failure mode is an unreachable
  page, not a broken route.
- **Swift 6.2 on Linux** can hang compiling a `some` action passed to an
  `any` route parameter; `Resources` with the same six actions already
  compiles for posts, so the risk is low, but the container build in
  step 9 is the only proof.
- **The known flake** `TaxonomyControllerTests.swift:94` can fail
  `bin/check` for reasons unrelated to this work.

## Complexity Assessment

medium — about thirteen new files and seven small edits, but every piece
has a working twin in the posts admin and no framework change is needed;
the effort is in the test suite and in the shared pins that sibling
branches also move.
