# Issue #451: Port: the full-screen editor layout — top bar, settings drawer (pin, tabs), post preview — and the mobile admin sidebar (#251)

Planned 2026-12-16 against cumulus `22c495e` (the shared checkout
`/Users/nwwatson/Projects/full-stack-vapor/cumulus`, which prose-swift
builds against), prose-swift `f3a9753` (branch `issue-451-editor-layout`)
and prose-rails `c176ff7`. Template-compiler claims marked **probed** were
run through the shared checkout's `cumulus-template-compiler`. Nothing was
built with `swift build` (the prose-swift worktree has no `.build`);
claims that need a build are marked **unprobed** and step 2 checks them
first.

## Understanding

Two pieces of admin chrome are ported from Prose into prose-swift.

1. **The editor layout.** Posts, pages and newsletters get a second
   layout, `Layouts.AdminEditor`, for their `new` and `edit` pages and the
   422 re-render of each. It has no sidebar. It has a sticky top bar (back
   link, save status, the page's own actions, a drawer toggle), a centred
   `max-w-3xl` writing area, and a drawer fixed to the right that holds the
   settings. On a saved post the drawer also has a Versions tab, and the
   top bar has a Preview button that swaps the editor for
   `GET /admin/posts/:slug/preview`.
2. **The mobile sidebar (#251).** Below Tailwind's `lg` width,
   `Layouts.Admin` gets a header with a menu button, and a slide-over copy
   of the sidebar with a close button and a backdrop.

**Where the code goes.** All app code lands in prose-swift, in the
worktree `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-451`
(branch `issue-451-editor-layout`). Nothing changes under cumulus
`Sources/`. The cumulus side is the ledger tick and this plan.

**What Prose does, read from source** (paths under
`/Users/nwwatson/Projects/full-stack-vapor/prose-rails`):

- The issue cites `editor/_top_bar.html.erb` and `editor/_head.html.erb`.
  The files are `app/views/layouts/editor/_top_bar.html.erb`,
  `_head.html.erb`, `_overlay.html.erb` and `_discard_modal.html.erb`.
- The three layouts (`layouts/admin_editor.html.erb`,
  `admin_page_editor.html.erb`, `newsletter_editor.html.erb`) are the same
  shell. They differ in: the back label and path, the autosave selectors,
  the discard texts, `post-preview` in `data-controller` (posts only),
  fonts in the head (not for newsletters), and the drawer's content.
- The editor flash is the default variant of
  `layouts/shared/_flash.html.erb`: notice then alert, each
  `border-b … px-4 py-3` with an inner `<div class="mx-auto max-w-3xl">`.
- The drawer shell is
  `fixed top-14 right-0 bottom-0 z-50 flex w-full translate-x-full flex-col border-l border-gray-200 bg-white shadow-xl transition-transform duration-300 ease-in-out sm:w-[28rem]`
  with a header (title, pin button `hidden … sm:inline-flex`). Titles:
  "Editor Panel" (posts), "Page Settings", "Newsletter Settings".
- Post drawer (`admin/posts/_editor_panel.html.erb`): a tab bar with
  Settings and, when persisted, Versions. Tab contents are
  `data-editor-drawer-target="tabContent" data-tab="…"` and start `hidden`;
  the controller shows the active one when the drawer opens. The Settings
  tab content carries
  `data-action="change->autosave#handleChange input->autosave#scheduleAutosave"`,
  because the fields are outside the form and their events do not bubble
  through it. The Versions tab is the lazy `version-detail` frame with
  `class="flex-1 flex flex-col overflow-y-auto"`.
- Page drawer: no tab bar, one `tabContent` (`data-tab="settings"`, not
  hidden). Newsletter drawer: a one-button tab bar and one `tabContent`.
- `_settings_fields.html.erb` puts `form="post_form"` on every control and
  ends with the delete `button_to` (its own form, legal because the drawer
  is outside `post_form`).
- Preview (`posts_controller.rb:52-54`, `_preview.html.erb`): no layout.
  A "Preview" badge; title; subtitle if present; "By **name**"; the long
  date in a `<time>` when `published_at` is set (so a scheduled post shows
  its date), else an italic "Draft"; "N min read"; the category name if
  any; the featured image if attached; the body in
  `prose prose-lg max-w-none prose-headings:font-display prose-a:text-ink-blue`
  with `data-controller="code-highlight"`; the tags as grey pills if any.
- `post_preview_controller.js` builds the URL as
  `` `${autosave.urlValue}/preview` ``, so the preview route must be the
  post's update path plus `/preview`.
- `editor_drawer_controller.js` imports `lib/storage`;
  `post_preview_controller.js` imports `request` from `lib/request`, which
  the port already has, byte for byte.
- #251 (`layouts/admin.html.erb:15-40`,
  `_admin_sidebar_content.html.erb:5-12`): `data-controller="admin-sidebar"`
  on the outer `div`; a backdrop; a second `<aside>` with
  `show_close: true`; a `lg:hidden` header with the menu button and the
  site name. #251's one comment says the posts pages already have Prose's
  mobile markup, so only the navigation is missing, and that the port
  moves the whole-document pins in `AdminPostsViewTests.swift` and
  `AdminLayoutTests.swift`.

**What prose-swift has today** (worktree at `f3a9753`):

- The pages editor is there (#445 merged): `app/views/admin/pages/new.html`
  and `edit.html`, with autosave, in `Layouts.Admin`. So pages take the new
  layout in this issue.
- The newsletter editor is there (`app/views/admin/newsletters/new.html`,
  `edit.html`), **without autosave**: `Admin.NewslettersController` says
  "autosave and the JSON branch are not ported (cumulus#310 decision 3)",
  and its `create`/`update` pass no `json:`.
- Every post lookup goes through `Post.editable(by: Current.user.value)`
  (`app/models/Post+Editable.swift`, #483). The new `preview` action does
  the same.
- The post form keeps a Save button that Prose's editor does not have;
  `AdminPostsAutosaveTests.pagesWireAutosave` pins that `preventSubmit` is
  not wired. `autosave_controller.js` has two port-only additions for it
  (`_method` insertion, `data-autosave-rebase`).
- `Post.Draft` has no tags, visibility or featured image. Those belong to
  #444, #453 and #450, none of which has merged.

**The issue's API sketch, checked against the framework:**

| Sketch | Verdict |
|---|---|
| `drawer: Slot` in the layout header | **Refused by the compiler** (ADR 0009, "Only `Slot?` declares a named slot"; probed: `Prop 'drawer' is typed 'Slot' — a named slot is optional, write drawer: Slot?`). The header says `drawer: Slot?`. A spelling correction, not a gap. |
| `topBarActions: Slot?`, `@slot(…)`, `@fill(…) { … }` | Supported (ADR 0009). Probed: a layout with both slots and a page with two `@fill` blocks compile; a fill may hold a component call with children and controls with `form="post_form"`. |
| `autosave: AutosaveTarget` | An app type as a layout prop is fine. It must be **optional** here, because newsletters have no autosave (flag 1). |
| `Get("admin/posts/:slug/preview", Admin.PostsController.preview)` | Supported (ADR 0057 decision 5). `Routes.adminNewsletterPreview` is the same shape. The parameter must be named `slug`, as `adminPosts`' is (routing-kit refuses two names at one position). |
| "each template names its layout" | ADR 0006. No runtime switch is needed. |

**No framework gap was found.** `RenderedForm` already reads controls
anywhere on the page whose `form` attribute names the form
(`Sources/CumulusTesting/RenderedForm.swift`, ADR 0028), so the round-trip
tests work with the fields in the drawer.

**Interpretations this plan is written against (flagged):**

1. **Newsletters use the layout without autosave.** The layout takes
   `autosave: AutosaveTarget?`; newsletters pass `nil`, and the layout then
   mounts only `editor-drawer`. Adding newsletter autosave here would mean
   a JSON twin on the controller, and it would interact with the send and
   schedule forms, which carry the audience the page showed and refuse
   when the stored one has changed. No M5 issue owns newsletter autosave.
   The PR body says so and asks the owner whether to file one.
2. **The Save button stays** on all three forms, under the body, as today.
   Newsletters cannot save without it, and the criterion says "autosave
   and the Save path".
3. **"Tags" in the round-trip criterion cannot be a form test.** The form
   has no tag control until #444. This plan tests instead that a save from
   the new form leaves `tagIDs` untouched, and that the preview prints
   tags. Visibility (#453) and the featured image (#450) are likewise left
   to their issues; each adds its control to the drawer component this
   issue creates.
4. **No `turbo-refresh-method=morph` meta tags.** Prose's editor head has
   `turbo_refreshes_with method: :morph, scroll: :preserve`. Prose's editor
   never submits its form; the port's Save button redirects to the same
   URL, and a morph would then reset the drawer's classes without
   reconnecting the controller. Without the tags the page is replaced, the
   controller reconnects, and a pinned drawer reopens from localStorage.
5. **The back link keeps a real `href`** (the index path), with
   `click->autosave#handleBack`, as the port has today. Prose's is `#`.
6. **One layout serves all three editors** and always lists `post-preview`
   in `data-controller` when autosave is on. The controller does nothing
   without an `editor` target, which only the post edit page has. Prose's
   own post `new` page is in the same position.

## Milestone

M5, track B (admin parity). Ledger lines in `docs/issues/m5/README.md`:
`- [ ] #451 (24-port-editor-layout-preview-and-drawer)` and
`- [ ] #251 — mobile admin sidebar (closed by 24's PR)`. The Prose need:
Rails cannot be switched off while the Swift admin's editor is worse than
Prose's and the admin cannot be used at all below 1024px (no navigation,
no "Sign out").

## ADR Coverage

No new app-developer-facing framework API. The app code is written
against accepted ADRs:

- ADR 0004 and ADR 0009: layouts, `children`, named slots (`Slot?`,
  `@slot`, `@fill`).
- ADR 0006: a template names its layout at compile time.
- ADR 0010 and ADR 0057 decision 5: `Get("admin/posts/:slug/preview", …)`.
- ADR 0011: `pinAll` already pins every file under
  `app/javascript/controllers` and `app/javascript/lib`.
- ADR 0028: forms are plain HTML; `RenderedForm` honours `form="…"`.

ADR coverage is complete. `/design-api` is not needed.

**Framework gaps:** none found. If the build in step 2 shows one (for
example, the `AutosaveTarget` call site does not type-check), stop and
file it in nwwatson/cumulus. Do not work around it in the app.

**One correction to the issue's sketch:** `drawer: Slot` must be
`drawer: Slot?` (ADR 0009). **One addition:** `autosave` is optional.

## Files to Touch

Paths are in `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-451`
unless they start with "cumulus".

New app files:

- `app/views/layouts/admin_editor.html` — `Layouts.AdminEditor`:
  `@template(title: String, backLabel: String, backPath: String, autosave: AutosaveTarget?, drawer: Slot?, topBarActions: Slot?, children: Slot)`.
  Head, wrapper with the Stimulus wiring, top bar, editor flash, writing
  area, overlay, `@slot(drawer)`.
- `app/helpers/AutosaveTarget.swift` — what the layout writes into the
  `data-autosave-*` attributes: `url`, `method` (`"POST"`/`"PATCH"`),
  `persisted` (`"false"`/`"true"`, a `String` so the attribute's text is
  not left to how a `Bool` renders), `formSelector`, `titleSelector`.
  Built with `.create(_ path: RoutePath, form: String = "#post_form", title: String = "#title")`
  and `.update(…)`. Imports CumulusCore, so no template names `RoutePath`.
- `app/views/components/admin/editor_drawer.html` — `AdminEditorDrawer`,
  `@template(title: String, children: Slot)`: the drawer shell
  (`data-editor-drawer-target="panel"`), its header and pin button, then
  `@children`. Each page's `@fill(drawer)` wraps its tabs in it.
- `app/views/components/admin/post_settings_fields.html` —
  `AdminPostSettingsFields(post:categories:lists:savedSlug: String?)`: the
  settings half of today's `post_fields.html`, every control with
  `form="post_form"`, in Prose's order, and the delete form when
  `savedSlug` is set.
- `app/views/components/admin/page_settings_fields.html` — the same for
  pages (`form="page_form"`, the navigation note and its TODO, delete).
- `app/views/components/admin/newsletter_settings_fields.html` — template,
  accent colour, preheader, list and segment (`form="newsletter_form"`).
- `app/views/admin/posts/preview.html` — `AdminPostsPreview(post:authorName:category:tags:)`,
  no `@layout`.
- `app/javascript/controllers/editor_drawer_controller.js`,
  `post_preview_controller.js`, `admin_sidebar_controller.js` and
  `app/javascript/lib/storage.js` — copied from prose-rails unchanged.

Edited app files:

- `app/views/layouts/admin.html` — #251: the controller on the outer
  `div`, the backdrop, the second `<aside>`, the `lg:hidden` header.
- `app/views/components/admin_sidebar.html` — `@template(mobile: Bool)`:
  the close button when `mobile`, and the sign-out form's id is
  `sign_out_form` on the desktop copy and `mobile_sign_out_form` on the
  mobile one.
- `app/views/admin/posts/new.html`, `edit.html` — use the new layout; the
  heading row and the autosave wrapper `div` go; `edit.html` fills
  `topBarActions` with the Preview button and wraps the form in
  `data-post-preview-target="editor"`, followed by the empty `preview`
  target; both fill `drawer`.
- `app/views/admin/pages/new.html`, `edit.html` — the same, with
  `form: "#page_form"`, back label "Pages", no tab bar, no preview.
- `app/views/admin/newsletters/new.html`, `edit.html` — the same with
  `autosave: nil`, back label "Newsletters". The audience box, the status
  boxes, the send and schedule forms, the Preview link and the delete form
  move into the drawer, in Prose's order.
- `app/views/components/admin/post_fields.html`, `page_fields.html`,
  `newsletter_fields.html` — keep only the writing area (title, subtitle,
  body).
- `app/helpers/Flash+Variant.swift`, `app/views/components/flash.html` —
  add the `editor` variant and correct the doc comment that says it is
  left out.
- `app/helpers/ThemeStyles.swift` — move the typography `<style>` text
  into a `static` function that `ThemeStyles` and a new
  `struct TypographyStyle: Template` both call. `ThemeStyles`' output must
  not change by a byte (`ComponentTests` pins it).
- `app/config/admin_posts_routes.swift` —
  `static let adminPostPreview = Get("admin/posts/:slug/preview", Admin.PostsController.preview)`
  with a `///` naming the Rails analogue (`member { get :preview }`,
  `preview_admin_post_path`).
- `app/config/routes.swift` — list `adminPostPreview` after
  `restoreAdminPostVersion` in the signed-in group.
- `app/controllers/admin/AdminPostsController.swift` — add `preview`;
  update the type's doc comment ("`preview` … not ported" is no longer
  true).
- `app/javascript/controllers/autosave_controller.js` — comments only: the
  note at the `data-autosave-rebase` loop says the delete form and the
  versions frame "sit on this page (Prose keeps them in its drawer)". They
  are now in the drawer; the loop is still needed and stays.
- `README.md` — the paragraph that says the slide-over "is not ported, so
  below that width there is no navigation and no 'Sign out'" (line 100);
  add a short description of the editor.

Tests:

- `Tests/AppTests/AdminEditorLayoutTests.swift` — **new**, suite
  "Layouts.AdminEditor", no database.
- `Tests/AppTests/AdminPostPreviewTests.swift` — **new**,
  `extension AdminPostsTests` (shares its serialized suite and database).
- `Tests/AppTests/AdminLayoutTests.swift` — the whole-document pin, its
  doc comment (the slide-over is no longer "left out"), and the sign-out
  tests.
- `Tests/AppTests/AdminPostsViewTests.swift` — the index pin gains the
  mobile chrome; the new and edit pins are rewritten for the editor
  layout.
- `Tests/AppTests/AdminPostsFormTests.swift`,
  `AdminPostsAutosaveTests.swift`, `AdminPagesAutosaveTests.swift`,
  `PostVersionsTests.swift`, and wherever the build or a run shows a moved
  string in `AdminPagesTests.swift` and `NewslettersTests.swift` — see
  Test Strategy.

Cumulus:

- cumulus `docs/issues/m5/README.md` — tick `#451` (line 439) and `#251`
  (line 440), each with the prose-swift PR number.
- cumulus `docs/plans/issue-451.md` — this file, in the same cumulus PR.

No change: `app/config/importmap.swift` (`pinAll` covers the new files),
`app/assets/tailwind/application.css` (`.animate-pulse-subtle` is already
there), `Post.Draft`, `Page.Draft`, `Newsletter.Draft`, the versions
controller and views, `LoadAdminLayout`.

## Order of Operations

0. In the prose-swift worktree: `git fetch origin && git rebase
   origin/master`. Sibling sessions are open on the same files (#453 edits
   `post_fields.html`; any new sidebar link edits `admin_sidebar.html` and
   the sidebar pins). If #444, #450 or #453 has merged, its control moves
   into `post_settings_fields.html` with `form="post_form"` and joins the
   round-trip tests. Check that `../cumulus` is on `origin/master`.
1. Copy the three controllers and `lib/storage.js` from prose-rails.
   Verify: `diff` against the originals is empty.
2. Add `AutosaveTarget.swift`, `TypographyStyle`, the `editor` flash
   variant, `editor_drawer.html` and `layouts/admin_editor.html`. Convert
   `pages/new.html` first, as the smallest page. Verify with a build
   (through the gate script, see Test Strategy). This is the probe for the
   two unprobed claims: `.create(Routes.adminPages.path(), form: "#page_form")`
   type-checks from a template, and a `String` prop renders in
   `data-autosave-persisted-value`. If either fails for a framework
   reason, stop and file the gap.
3. Layout details, in this order inside `<body class="h-full">`:
   - the wrapper `div`, `class="relative min-h-full"`,
     `data-controller` = `autosave editor-drawer post-preview` or, with no
     autosave, `editor-drawer`; inside an in-tag `@if let autosave { … }`
     (probed: compiles) the attributes `data-autosave-back-url-value`,
     `-url-value`, `-method-value`, `-persisted-value`,
     `-form-selector-value`, `-title-selector-value`; then
     `data-editor-drawer-active-tab-value="settings"`;
   - the top bar from `layouts/editor/_top_bar.html.erb`, with
     `href={ backPath }` and `@slot(topBarActions)` between the status
     span and the toggle;
   - `<Flash variant={ .editor } />`;
   - `data-editor-drawer-target="mainContent"` around
     `<main class="mx-auto w-full max-w-3xl px-4 py-8">@children</main>`;
   - the overlay;
   - `@slot(drawer)`.
   The head is `layouts/editor/_head.html.erb` as `Layouts.Admin` ports it
   (no `csp_meta_tag`, no `lexxy` stylesheet), plus
   `<FontLinks typography={ Current.site.value.typography } />` and
   `<TypographyStyle … />`, and without the morph tags (flag 4).
   `<html class="h-full bg-white">`. Fonts are rendered for newsletters
   too: one layout, and a font link is harmless there. Say so in the PR.
   The discard modal stays where it is today: `<AdminDiscardModal … />` in
   the body of the two autosaving `new` pages.
4. Convert the post pages. Split `post_fields.html`. In the drawer:
   `<AdminEditorDrawer title="Editor Panel">`, the tab bar (Settings;
   Versions on `edit.html` only), the Settings `tabContent` (`hidden`,
   with the two autosave actions) holding `AdminPostSettingsFields`, and
   on `edit.html` the Versions `tabContent` with the frame. Keep
   `data-autosave-rebase="src"` on the frame and
   `data-autosave-rebase="action"` and `id="delete_post_form"` on the
   delete form. Verify: `AdminPostsFormTests` round-trip tests pass
   without edits to their assertions.
5. Convert `pages/edit.html` and the newsletter pages. Verify: the pages
   and newsletters suites.
6. Add the preview route, action and template. The action:
   `Post.editable(by: Current.user.value).find(\.slug, slug, on: req.db)`,
   then the author's name (`Identity.where(\.id == post.authorID).first`,
   `""` when missing, as the versions list does), the category
   (`post.category.first` when `categoryID` is set) and the tags in
   `tagIDs` order (as `PostsController.show` does). The date is
   `<time datetime={ publishedAt.iso8601 }>{ publishedAt.longDate }</time>`.
   The featured image block is left out with a `TODO(cumulus#450)`
   comment. Verify: the new preview tests.
7. #251: `admin_sidebar.html` takes `mobile: Bool`; `admin.html` renders
   it twice and gains the controller, backdrop and header. Verify: a
   build, then regenerate the pins (step 8).
8. Update the moved pins. Regenerate each whole-document pin from the
   rendered output, then read it line by line against the ERB before
   committing it. Component calls add blank lines; that is expected.
9. Mutant checks, by hand, each restored afterwards:
   - remove `form="post_form"` from one settings control → a round-trip
     test fails;
   - change the preview lookup to `Post.find(\.slug, …)` → the writer test
     fails;
   - give both sidebar copies `sign_out_form` → the uniqueness test fails;
   - drop `@slot(drawer)` from the layout → a layout test fails.
10. Run prose-swift `bin/check` through the gate script with Mongo on the
    private container. Do the manual browser checks and record them. Open
    the prose-swift PR with "Closes nwwatson/cumulus#451" and
    "Closes nwwatson/cumulus#251", the `bin/check` result, the manual
    record, and the flagged interpretations.
11. After it merges: the cumulus PR that ticks #451 and #251 and commits
    this plan. Run cumulus `bin/check` first and state the result. The
    commit message says it serves M5. Check that #251 closed; close it by
    hand with a link if the cross-repo keyword did not.

## Test Strategy

Swift Testing in prose-swift's `AppTests`, against a real MongoDB; no
driver is mocked. Mongo-backed suites are already gated with
`.enabled("MongoDB unreachable …") { await TestDatabase.isReachable() }`
and skip cleanly without it. View tests render inside `AdminScope.run`,
because reading an unset `Current` value ends the whole test process.

**How to run.** Mongo is a private container on port 27026:
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27026/prose_swift_test`.
Every heavy run (build, `swift test`, `bin/check`, container builds) goes
through the shared throttle:

```
/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 451-check \
  env CUMULUS_TEST_MONGO_URL=mongodb://localhost:27026/prose_swift_test bin/check
```

### New: `AdminEditorLayoutTests.swift` (suite "Layouts.AdminEditor")

- `rendersTheEditorShell` — the whole document for a fixture layout with
  both slots filled and `.update(…)`: no `<aside`, no `sign_out_form`, the
  wrapper's attributes, the top bar, the flash, `max-w-3xl`, the overlay,
  the drawer content. Read against the ERB before pinning.
- `topBarHasBackStatusActionsToggle` — in order: the back link with
  `href` = `backPath` and `click->autosave#handleBack`, the
  `data-autosave-target="status"` span, the filled actions, the
  `click->editor-drawer#toggle` button with both icons.
- `unfilledSlotsRenderNothing` — no `topBarActions` and no `drawer`: the
  toggle is still there, no `data-editor-drawer-target="panel"`.
- `withoutAutosaveOnlyTheDrawerIsMounted` — `autosave: nil`:
  `data-controller="editor-drawer"` and no `data-autosave-` attribute on
  the wrapper.
- `createAndUpdateTargets` — `.create` gives `POST`/`false`, `.update`
  gives `PATCH`/`true`; the page selectors come through.
- `editorFlash` — notice then alert, each with the inner `max-w-3xl`.
- `titleAndNamesAreEscaped`.
- `TypographyStyle` equals the third `<style>` block of `ThemeStyles` for
  the same site (in `ComponentTests.swift`, beside the existing pins).

### New: `AdminPostPreviewTests.swift` (`extension AdminPostsTests`)

- `previewIsTheFragment` — a published post with subtitle, category and
  two tags: 200, no `<html`, no `<aside`; the title, subtitle, "By" and
  the author's name, the `<time>` with the long date, "N min read", the
  category name, the body HTML raw, the tags in `tagIDs` order.
- `draftSaysDraft` — a post with no `publishedAt`: `Draft`, no `<time`, no
  subtitle paragraph, no category, no tags footer.
- `scheduledShowsItsDate`.
- `previewEscapes` — a title and subtitle with `<` and `&`.
- `unknownSlugIs404`.
- `signedOutIsRedirected` — 303 to `/admin/session/new`.
- `writerCannotPreviewAnothersPost` — a writer gets 404 on another
  writer's post and 200 on their own (the positive control); an admin gets
  200 on both. Use `AdminBrowser.signIn(… role: .writer)` as
  `AdminPostsOwnershipTests` does.
- `previewPathIsTheUpdatePathPlusPreview` —
  `Routes.adminPostPreview.path(slug)` equals
  `Routes.adminPosts.path(slug)` + `/preview`, because the script builds
  it that way.

### Changed tests, and why none is a regression

- `AdminPostsFormTests` — `newFormRoundTrips` and `editFormRoundTrips`
  keep their assertions: `RenderedForm(html, id: "post_form")` now reads
  the drawer's controls through `form="post_form"`, and
  `unsetFields(of:)` still must be empty. That is the per-field proof for
  status, publish time, slug, category, featured, TOC, meta description
  and, with `lists:` passed, the mailing lists. Add
  `everySettingsControlNamesThePostForm`: each of those names appears in a
  control that is outside `<form id="post_form">…</form>` and has
  `form="post_form"`. Add `saveLeavesTagsAlone` (a request test in the
  posts suite: a post with `tagIDs`, submit the edit form, `tagIDs`
  unchanged). `deleteFormDeletes` keeps its pins; the delete form is still
  after `</form>`. `publishTimeIsToggled` and the status tests keep
  working if the status block's markup is moved unchanged.
- `AdminPostsViewTests` — `indexPage`: the sidebar part gains the mobile
  chrome. `newPage` and `editPage`: whole-document pins rewritten for the
  editor layout (no sidebar; drawer; on edit the Preview button, the two
  preview targets, the Versions tab). Layout changed on purpose.
- `AdminLayoutTests` — `rendersTheRailsHeadAndBodyStructure` gains the
  controller, backdrop, mobile `<aside>` and header.
  `signOutFormRoundTrips` keeps `HTTP.count(#"id="sign_out_form""#) == 1`
  and adds the same three checks for `mobile_sign_out_form`. Add
  `mobileSidebarHasCloseAndBackdrop`: one `click->admin-sidebar#close`
  button inside the mobile `<aside>` and none in the desktop one, the
  backdrop target, one `click->admin-sidebar#open`, and both copies list
  the same hrefs. `sidebarLinksOnlyWhatIsPorted` reads the first `<nav>`
  and needs no change.
- `AdminPostsAutosaveTests.pagesWireAutosave` and
  `AdminPagesAutosaveTests.pagesWireAutosave` —
  `data-controller="autosave"` becomes
  `data-controller="autosave editor-drawer post-preview"`; add pins for
  the importmap entries `controllers/editor_drawer_controller`,
  `controllers/post_preview_controller`, `lib/storage`. The
  `!contains("preventSubmit")` pin stays. The page suite keeps its
  `#page_form` selector pin and `data-autosave-rebase="action"`.
- `PostVersionsTests.editPageHasTheFrame` — the frame's tag gains the
  `class`; add that it sits in the `data-tab="versions"` content and that
  the new page has neither the tab nor the frame.
  `restoreThroughTheAdmin`, `saveVersionAlwaysCreates` and
  `destroyDeletesVersions` must pass unchanged: that is the "Restore still
  works" proof on the server side.
- Pages and newsletters — add one test each that `new` and `edit` render
  without `<aside` and with the drawer title, and that their settings
  round-trip through `page_form` / `newsletter_form`; add the 422
  re-render of each (posts included) to those tests. Any `contains` pin
  on a heading this issue removes ("Edit Post" `<h1>` and the like) is
  updated to the new markup.
- `AdminPostsTests.onlyThePostsRoutesWrite` does not change: the new route
  is a GET.

### Manual checks, recorded in the PR body

The JS is checked by hand. Use a build with a real Tailwind v4
stylesheet: the drawer and the slide-over are nothing but utilities. The
`tailwindcss` on this machine's `PATH` is v3.4.19 and must not be used;
the Docker image build is the known-good route.

Desktop width (1280px or more):
- open and close the drawer; switch Settings and Versions; the versions
  list loads when its tab is first shown; Restore works from inside it;
- pin the drawer, reload: it is open and pinned, and the writing area is
  pushed left; unpin, reload: closed;
- change a setting in the drawer: the status shows a save, and a reload
  shows the stored value; Save does the same; after Save a pinned drawer
  is open again;
- Preview on a saved post shows an unsaved title edit (the controller
  saves first); the button reads Edit; Cmd/Ctrl+Shift+P toggles both
  ways; there is no Preview button on a new post;
- the back link on an untitled new post opens the discard modal;
- a page and a newsletter: drawer, settings, Save; on the newsletter the
  send, schedule and delete forms work from the drawer.

Phone width (390px):
- the admin shows the header; the menu button opens the sidebar; the
  close button, the backdrop and Escape close it; a link navigates; "Sign
  out" works from the slide-over;
- in the editor the drawer is full width with the overlay, there is no
  pin button, and a stored pin is ignored (set it at desktop width first,
  then narrow the window and reload).

## Non-Goals

- **No framework change.** Nothing under cumulus `Sources/`. A gap is
  filed, not worked around.
- **No AI tab, chat or shortcut wiring** (#466) and **no AI image modal**
  (#467). `editor_drawer_controller.js` is copied whole; its AI branch is
  inert without an `ai` tab button.
- **No Lexxy** (#255): the body stays the sanitized textarea, and
  `paste-embed` is not wired.
- **No tag picker** (#444), **no visibility select** (#453), **no
  featured image** field or preview block (#450).
- **No `custom_select`**: plain selects in the drawer.
- **No newsletter autosave** and no JSON twin on
  `Admin.NewslettersController` (flag 1).
- **No `submit->autosave#preventSubmit`** and no removal of the Save
  button or of `autosave_controller.js`'s two port additions.
- **No morph refresh** (flag 4), no `csp_meta_tag`, no `lexxy` stylesheet.
- **No new sidebar links**, no Published/Scheduled/Drafts sub-links.
- **No change to `Post.editable(by:)`**, the versions controller, or any
  `Draft` type.
- **No shared "editor page" abstraction** beyond the layout,
  `AdminEditorDrawer` and `AutosaveTarget`. Three settings components,
  one per resource, as Prose has three partials.
- **Do not widen `private` test helpers** or move existing tests.

## Risks

- **Three whole-document pins and several string pins move.** Regenerate
  from output, then read against the ERB; a pin copied from wrong output
  proves nothing.
- **Parallel sessions.** #453 is editing `post_fields.html`, and any
  sidebar change collides with the four sidebar pins, which this issue
  rewrites. Rebase late and keep both sides' lines; tell the coordinator
  when this PR opens so siblings rebase onto it.
- **Hidden is not disabled.** The Settings tab starts `hidden` and the
  drawer starts off-screen; the controls still submit, which the server
  tests rely on. Do not "fix" this with `disabled`.
- **`@fill` placement.** Fills go between `@layout` and the body, at top
  level (ADR 0009); a condition goes inside the fill. This plan needs no
  conditional fill: `new.html` simply does not fill `topBarActions`.
- **Stimulus scope.** The back link's `autosave#handleBack` and the
  drawer's `autosave#…` actions bind only inside the element that carries
  `data-controller="autosave"`. The drawer, the top bar and the modal must
  all stay inside the layout's wrapper `div`.
- **The slug changes under the page.** After an autosave renames a post,
  `autosave_controller.js` rewrites the form action, the address bar and
  every `data-autosave-rebase` element; the preview URL follows because it
  is built from `urlValue`. Losing a `data-autosave-rebase` attribute in
  the move breaks delete and Versions after a rename, and no server test
  sees it. It is on the manual list implicitly: rename, then open
  Versions.
- **Tailwind classes set only from JS** (`border-blue-500`,
  `text-blue-600`, `translate-x-0`) are found by Tailwind v4's source
  scan of `app/javascript`. If the built stylesheet lacks them, the
  manual check shows it at once (the active tab has no colour).
- **Manual checks need a styled build**, which on this machine means the
  Docker image; budget time for it through the gate script.
- **Cross-repo close keywords** may not close #251 and #451; step 11
  checks.

## Complexity Assessment

medium — no framework work and no new model behaviour, but six pages move
to a new layout, three components are split, one route and three scripts
are added, three whole-document pins are rewritten, and the proof of the
JS is a manual pass at two widths. This agrees with the issue's
`complexity:medium` label.
