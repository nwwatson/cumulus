# Issue #217: Port: admin layout, flash and dashboard stub

Planned against cumulus `origin/master` 89987a4 (this branch,
`automated/issue-217-admin-layout`) and prose-swift `master` c94bdce (after
#216, prose-swift PR #10). "Read" means checked in a source file during
planning. "Probed" means built or run during planning, on Swift 6.4 / macOS,
in a scratch copy of prose-swift pointed at this worktree (the real checkout
was not touched). What was not probed is listed at the end of this section.

## Understanding

Replace the starter signed-in page #216 left at `/admin` with Prose's admin
chrome: the `admin` layout (sidebar, flash bars, CSRF meta tags) and a
dashboard stub that lists recent posts. The work lands in **two
repositories**, as #216 did:

1. **prose-swift** (`~/Projects/full-stack-vapor/prose-swift`, GitHub
   `nwwatson/prose-swift`, default branch `master`): the templates, helpers,
   one filter and the tests. PR title:
   "Port the admin layout, flash and dashboard stub (cumulus#217)".
2. **cumulus** (this branch): this plan, the M2 ledger tick, the agent-memory
   files, and comments on #166, #217 and #218. No file under `Sources/` or
   `Tests/` is expected to change.

The Rails source is `~/Projects/full-stack-vapor/prose-rails` (a plain copy,
not a git repository). Files read for this plan:
`app/views/layouts/{admin,admin_auth}.html.erb`,
`app/views/layouts/_admin_sidebar_content.html.erb`,
`app/views/layouts/shared/_flash.html.erb`,
`app/controllers/admin/{dashboard,base}_controller.rb`,
`app/views/admin/dashboard/show.html.erb`, `app/helpers/admin_helper.rb`,
`app/javascript/controllers/admin_sidebar_controller.js`,
`app/models/{current,user,post}.rb`, `config/routes.rb` (the `admin`
namespace), `config/locales/en.yml`, `app/assets/tailwind/`,
`app/views/admin/posts/index.html.erb` (for the status label and date
format), and `test/controllers/admin/dashboard_controller_test.rb`.

### What #216 already ported, and what this issue does to it (read)

| #216 left | This issue |
|---|---|
| `layouts/admin_auth.html` (`Layouts.AdminAuth`), with the `:auth` flash markup written inline | Kept. Its inline flash becomes `<Flash variant={ .auth } />`; nothing else changes |
| `admin/dashboard/show.html`: `<h1>Admin</h1>`, "Signed in as …", the sign-out form, in `Layouts.AdminAuth` | Replaced by the dashboard stub in `Layouts.Admin`. The sign-out form moves into the sidebar |
| `Admin.DashboardController.show` loads the user's `Identity` for the name | The name lookup moves to a filter, because the sidebar shows it on every admin page. The action loads posts |
| `LoadAdminSite`, `RequireAuthentication`, the routes group, `Current.session` / `Current.user` | Unchanged, except one more filter in the signed-in group |
| Pins on the old page: `AuthTests.swift:543,549` ("Signed in as …"), `SeedsTests.swift:391`, `AuthFormTests` "the sign-out form deletes the session" | Moved to the new markup (see Test Strategy). Not regressions |
| No `Flash` component, no admin layout, no sidebar | Added here |

### What the probe found

A prototype of the whole change (layout, sidebar, nav link, flash component,
filter, dashboard) was built and run in the scratch copy.

- **It compiles and the suite passes, apart from the pins that name the old
  page.** 208 tests; the failures were the three "Signed in as" pins above
  and `PagesControllerTests.swift:122-123` (`/assets/tailwind.css`), which
  fails on prose-swift `master` too because `app/assets/builds/` is
  git-ignored and empty. Every `/admin` request test from #216 passed
  through the new layout, including sign-out through the sidebar's form.
- **`<Flash variant={ .admin } />` works as the issue sketches it.** The
  component's header is `@template(variant: Flash.Variant)`; the enum is
  declared in a Swift file as `extension Flash { enum Variant { case auth,
  admin } }`; the body is one `@switch`. `Flash.Variant` is an app type, so
  the header can name it. #166 and ADR 0028 decision 5 concern types from
  *other* modules. The call site names no type at all (`.admin` is an
  implicit member). The name `Flash` is free: ADR 0029 named the framework
  type `FlashMessages` for this reason.
- **A component cannot take a `RoutePath`.** `@template(path: RoutePath)`
  fails with `cannot find type 'RoutePath' in scope` (#166: generated files
  import only CumulusView). `path={ Routes.adminRoot.path() }` into a
  `String` prop fails with `cannot convert value of type 'RoutePath' to
  expected argument type 'String'`. What compiles: a `path: String` prop and
  `path={ Routes.adminRoot.path().description }` at the call. This is new
  evidence for #166, not a blocker (step 12).
- **Reading an unset `Current` value kills the whole test process**, not one
  test (`Fatal error: RequestLocal<String> … was read before anything set
  it`). The admin layout reads four of them, so every view test of an admin
  page must set all four. One shared test helper does it (Test Strategy).
- **Moving the `:auth` flash into the component changes only whitespace** in
  the sign-in and setup pages. No existing test pins that whitespace.
- `@template()` with no props compiles (`<AdminSidebar />`), `{ icon.path }`
  (a `SafeHTML`) inside an inline `<svg>` renders raw, and `Layouts.Admin`
  does not collide with the controllers' `enum Admin`.
- `Post.where().sort(\.updatedAt, .descending).limit(5).all(on:)` compiles
  and runs.

**No framework gap blocks the port.** Nothing in cumulus needs to change.

**Not probed:**

- **Tailwind.** This machine has only Tailwind v3 (an rbenv shim), which
  cannot build Prose's v4 source. Running a freshly downloaded v4 binary was
  refused by this session's permission rules, so nothing here proves the
  admin classes compile. The proof is step 9, through the image build, which
  downloads the checksum-pinned v4.1.18 binary.
- **Swift 6.2 on Linux.** `bin/demo-m1`'s image build is the proof (step 9).
- Rails was read, never run.

### Decisions the issue leaves open

**1. The "Posts" link and the dashboard's edit links arrive with #218, not
here. (Interpretation, flagged — the one thing in this plan that departs
from the acceptance criteria as written.)**

The criteria ask for a sidebar "with Home and Posts" and for recent posts
"linking to their edit pages". Both targets are `Routes.adminPosts`, which
#218 creates. Until then any such link is dead, and the same issue requires
links to unported sections to be "absent, not dead". Planned against:

- #217's sidebar has **Home** and the user menu. #217's dashboard lists the
  five posts **without links**.
- #218 adds, in the PR that creates the routes: the "Content" heading and
  the "All Posts" link (Rails' label, `layouts.admin.all_posts`), and the
  `<a>` around each dashboard title. Step 12 records this on #217 and #218,
  and step 13 adds a ledger box under #218 so it cannot be lost.
- #217 builds and tests the link component (`AdminNavLink`, with its active
  state), so #218's sidebar change is one tag plus one icon case.

Why not placeholder routes that answer 404, as M1's #123 did for
`Routes.posts`:

- they are dead links, which is what the criterion forbids;
- #218 runs `cumulus g scaffold Post … --namespace admin --skip` (ADR 0033).
  `--skip` leaves any existing file with other bytes untouched, so a
  placeholder at `app/controllers/admin/PostsController.swift` or
  `app/config/admin_posts_routes.swift` would silently replace the generated
  one, and a placeholder anywhere else declares `Routes.adminPosts` twice;
- a placeholder has to choose the route's parameter (slug or id) before
  #218 has made that choice.

If the reviewer wants the criteria met to the letter instead, the
alternative is one extra file (a placeholder `Routes.adminPosts` with
`index` and `edit` actions that throw `Abort(.notFound)`, declared at a path
the scaffold does not write, inside the signed-in group), a
`placeholderRoutesAre404` test, and a note on #218 to delete both before it
generates. Everything else in this plan is unchanged by that choice.

**2. Sign-out is a form, not `data-turbo-method="delete"`.** The issue says
the latter; Prose has `button_to … method: :delete`
(`_admin_sidebar_content.html.erb:81`), which renders a `method="post"` form
with a hidden `_method=delete` and the token. #216 found the same and kept
the generated form. The form also matches ADR 0028 (plain HTML forms, token
field first, works without JavaScript) and avoids the pattern ADR 0031
names as the Hotwire hole. Both wire shapes are already pinned by
`AuthTests`: the POST with `_method=delete`, and a real `DELETE` with
`X-CSRF-Token`. The form keeps `id="sign_out_form"` so `RenderedForm` can
find it.

**3. The dashboard lists what the issue asks for, not what Rails lists.**
Rails' `@recent_posts` is `Post.published.by_publication_date.limit(5)`,
shown with a date, the author and a loves count; the rest of Rails'
dashboard is analytics (M5). The issue asks for "the five most recently
updated posts". Planned against the issue: every status, `updatedAt`
descending, five. A just-saved draft is then visible on the page the admin
lands on, which is the stub's purpose. Each row shows the title, the status
(Rails' `post.status.capitalize`) and the update date in Rails' `:short`
format (`%b %-d, %Y`), as `admin/posts/index.html.erb` does for an
unpublished post. No author and no loves count: they need a second query
and belong to the real dashboard. The empty text is "No posts yet."; Rails'
"No published posts yet." would be false for a list that includes drafts.

**4. The mobile sidebar is not ported, and nothing that depends on it is
rendered.** Rails' layout has a second, slide-over copy of the sidebar, a
backdrop, and a header with a menu button, all driven by
`admin_sidebar_controller.js`. The desktop `<aside>` does not depend on the
controller, and the issue puts the controller out of scope in that case. So
the slide-over, the backdrop, the mobile header, its button and
`data-controller="admin-sidebar"` are all left out: a button with no
controller is a dead control. Consequence: below Tailwind's `lg` breakpoint
the admin shows the page with no sidebar and no sign-out. Recorded in the
PR body and in a follow-up issue (step 12). Leaving the second copy out
also keeps `sign_out_form` a unique id.

**5. Where the sidebar's values come from.** The issue says the sidebar
reads `Current.user`. It does, for the email. Two more values are needed
and neither is on `User`:

- the display name. Rails' `current_user.display_name` is
  `identity&.name`. #216 decided not to put an identity on `Current`
  (Rails' `Current.identity` is the signed-in *reader*, M3). So a filter
  loads the name once per admin request into `Current.displayName`, with
  #216's fallback to the email when the identity is missing;
- the request path, for the active link. Rails' `admin_nav_link` calls
  `current_page?(path)`. Templates see no request, so the same filter sets
  `Current.pagePath`. `current_page?` is false for any request that is not
  GET or HEAD (so a form re-rendered with 422 highlights nothing); the
  filter keeps that rule. Read from Rails' documented behaviour, not run.

Both are app-side `RequestLocal`s, the same kind of thing as M1's
`Current.baseURL`. No framework API, no ADR.

**6. `admin_helper.rb`.** The issue says its class helpers become Swift
helpers in `app/helpers`. These pages use exactly one of its helpers,
`admin_nav_link`, with one entry of `ICONS`. It becomes the `AdminNavLink`
component (the classes stay in the template) plus `AdminIcon` (a Swift
enum holding the SVG path, because a template cannot build `SafeHTML`).
`admin_input_classes`, `admin_button_classes`, `status_badge` and the
colour helpers are not used by these pages and are not ported (Non-Goals).
Class strings are kept in `.html` files on purpose: whether Tailwind's
scanner reads `.swift` files was not probed, and #218 must check that
before it moves a class string into Swift (step 12 tells it so).

### Spellings in the issue that are out of date

- `@slot` in the layout sketch is `@children`, with `children: Slot` in the
  header (conventions skill).
- "Posts" is "All Posts" in Rails, under a "Content" heading (#218).

## Milestone

**M2 — Admin CRUD** (PRD §5, epic #19). The Prose need: every admin page
renders inside `layouts/admin.html.erb`, and a signed-in admin needs a page
to land on. #218 (admin posts) puts its pages in this layout (ADR 0033,
"Measured against #218", edit 8), and #219 (the M2 demo) signs in to it.

## ADR Coverage

**No new app-developer-facing API.** Everything is app code in prose-swift
on accepted decisions:

- ADR 0029: `context.flash`, `Current.user` behind `RequireAuthentication`,
  and its Consequences line for this issue ("the `currentUser` prop becomes
  `Current.user`. `<Flash variant>` is an app component that reads
  `context.flash`");
- ADR 0028: plain HTML forms, `context.csrfTokenField`, `csrfMetaTags`, and
  decision 5 (#166 stays out of M2);
- ADR 0032: the form token and `TestBrowser`;
- ADR 0010: `RequestLocal`, `BeforeFilter`, `Group(before:)`;
- ADR 0004 / 0007 / 0009: components, slots and view type names
  (`Layouts.Admin`, `AdminSidebar`, `AdminNavLink`, `Flash`).

No ADR is missing.

## Files to Touch

### cumulus (this branch)

- `docs/plans/issue-217.md` — this plan.
- `docs/issues/m2/README.md` — tick `#217`; add an unticked box under `#218`
  for the links moved there by decision 1.
- `.claude/agent-memory/issue-planner/*.md` — the memory files this session
  changed, staged by explicit path (the directory is versioned on purpose).

Nothing under `Sources/` or `Tests/`. If that stops being true, see step 2's
fallback.

### prose-swift — new

- `app/views/layouts/admin.html` — `Layouts.Admin(title:children:)`: the
  port of `layouts/admin.html.erb` without the mobile chrome.
- `app/views/components/admin_sidebar.html` — `AdminSidebar` (no props): the
  site name, the Home link, the user menu with the sign-out form.
- `app/views/components/admin_nav_link.html` —
  `AdminNavLink(label: String, path: String, icon: AdminIcon)`: Rails'
  `admin_nav_link`, large size only.
- `app/views/components/flash.html` — `Flash(variant: Flash.Variant)`: the
  `:auth` and `:admin` branches of `layouts/shared/_flash.html.erb`.
- `app/helpers/Flash+Variant.swift` — `extension Flash { enum Variant }`,
  two cases.
- `app/helpers/AdminIcon.swift` — `enum AdminIcon { case home }` with
  `path: SafeHTML`, the `"home"` entry of `AdminHelper::ICONS`.
- `app/filters/LoadAdminLayout.swift` — sets `Current.displayName` and
  `Current.pagePath` for the signed-in admin pages.
- `Tests/AppTests/AdminLayoutTests.swift` — the whole-document pin and the
  component cases. No database.
- `Tests/AppTests/AdminDashboardTests.swift` — request tests against Mongo.
- `Tests/AppTests/Support/AdminTestDatabase.swift` — the dashboard suite's
  own database.
- `Tests/AppTests/Support/AdminBrowser.swift` — the request helpers now
  private to `AuthTests` (`Answer`, `get`, `post`, `send`, `makeUser`,
  `signIn`), moved here unchanged so two suites share them.
- `Tests/AppTests/Support/AdminScope.swift` — one helper that runs a
  closure in a `RequestScope` with every `Current` value an admin page
  reads set.

### prose-swift — changed

- `app/views/admin/dashboard/show.html` — the stub: `@template(posts:
  [Post])`, `Layouts.Admin`, heading, welcome line, the recent-posts card.
- `app/controllers/admin/DashboardController.swift` — loads the five posts;
  the identity lookup goes; the doc comment drops "A stub until … (#217)"
  and says the analytics are M5.
- `app/models/Current.swift` — `displayName` and `pagePath`, each with its
  Rails analogue in the doc comment.
- `app/config/routes.swift` — `Group(before: RequireAuthentication(),
  LoadAdminLayout()) { adminRoot }`; the comment above the admin group.
- `app/views/layouts/admin_auth.html` — the inline flash block becomes
  `<Flash variant={ .auth } />`.
- `app/helpers/Date+Prose.swift` — `shortDate` (`%b %-d, %Y` →
  `Jan 5, 2024`), built like `longDate`.
- `app/models/Post+View.swift` — `Post.Status.label` ("Draft", "Scheduled",
  "Published").
- `Tests/AppTests/AuthTests.swift` — the helpers move out; "the dashboard
  names the signed-in user from their identity" pins the new markup.
- `Tests/AppTests/AuthFormTests.swift` — the sign-out form test moves to
  `AdminLayoutTests` (the form is in the sidebar now).
- `Tests/AppTests/SeedsTests.swift` — line 391's "Signed in as Ada Example"
  becomes the welcome line.
- `Tests/AppTests/ThemeHelperTests.swift` — a `shortDate` case beside the
  `longDate` one (or wherever `longDate` is pinned when the work starts).
- `README.md` — the Admin section: what `/admin` shows, where Sign out is,
  that Posts follows in #218, and the small-screen limit (decision 4).
- `bin/demo-m1` — one check that the built stylesheet holds the admin
  layout's classes (step 9).

## Order of Operations

### Before any code

1. **Baselines.**
   - prose-swift: `git checkout master && git pull --ff-only` (expect
     c94bdce or later), then branch `issue-217-admin-layout`.
   - Run prose-swift's `bin/check` on `master` with MongoDB up and record
     the result. Two failures are known before this work and are not fixed
     here: `PagesControllerTests.swift:122-123` (`/assets/tailwind.css`; no
     v4 Tailwind on this machine) and, intermittently,
     `TaxonomyControllerTests.swift:94` (prose-swift #11).
2. **Bring the main cumulus checkout up to date.** prose-swift's
   `Package.swift` says `path: "../cumulus"`: the **main** checkout at
   `~/Projects/full-stack-vapor/cumulus`. It is on `master`, clean, at
   26a9b11; `origin/master` is 89987a4.
   - `git -C ~/Projects/full-stack-vapor/cumulus pull --ff-only`.
   - Never point prose-swift's `Package.swift` at a worktree.
   - **Fallback, only if the port turns up a framework fault that blocks
     it:** stop the port. File the gap in `nwwatson/cumulus` (`kind:gap`,
     its area, `needs-adr` if it adds app-facing API — then `/design-api`
     runs first). Fix it on this branch in this worktree, with tests and
     `bin/check`. Then `git -C ~/Projects/full-stack-vapor/cumulus checkout
     --detach automated/issue-217-admin-layout`, repeat after each cumulus
     commit, and put `master` back when done. In that case the cumulus PR
     merges first. Never work round the fault in prose-swift, and never
     paste app code into a framework target.

### prose-swift

3. **The flash component.**
   - `Flash+Variant.swift` and `components/flash.html`, one `@switch` with
     two `@case`s. Copy the markup and classes from `_flash.html.erb`.
   - The order differs by variant and both orders are Rails': `.auth` shows
     the alert, then the notice; `.admin` shows the notice, then the alert.
   - Replace the inline block in `layouts/admin_auth.html` with
     `<Flash variant={ .auth } />`.
   - The `:public` and `:editor` (default) branches are not ported: no M2
     page uses them. Say so in the enum's `///` comment, not in the template
     (an HTML comment would ship in the page).
   - Verify: the `Auth` and `Auth forms` suites still pass unchanged.
4. **`Current` and the filter.**
   - `Current.displayName: RequestLocal<String>` (Rails
     `current_user.display_name`) and `Current.pagePath:
     RequestLocal<String>` (what `current_page?` compares).
   - `LoadAdminLayout.before`: reads `Current.user.value`; loads
     `Identity.where(\.id == user.identityID).first`; sets `displayName` to
     the identity's name, or the user's email when there is none (#216's
     rule, moved from `DashboardController`); sets `pagePath` through a
     static function `pagePath(method:path:)` that returns the request's
     path for GET and HEAD and `""` otherwise.
   - It runs **after** `RequireAuthentication` in the same `Group`, because
     it reads `Current.user`. Say in its doc comment that every route whose
     page uses `Layouts.Admin` must sit in this group, or the page traps.
5. **The nav link and the icon.**
   - `AdminIcon.home.path` is `SafeHTML(trusted:)` over the literal `<path
     …/>` string from `AdminHelper::ICONS["home"]`, with a one-line comment
     saying why it is trusted (a compile-time literal, no request data).
   - `AdminNavLink`: active when `Current.pagePath.value == path`. Classes
     from `admin_helper.rb:105-121` for the large size: the link's base
     classes plus `bg-gray-100 text-gray-900` (active) or `text-gray-600
     hover:bg-gray-50 hover:text-gray-900`; the `<svg>` with
     `flex-shrink-0 mr-3 h-5 w-5` plus `text-gray-500` (active) or
     `text-gray-400 group-hover:text-gray-500`. Attribute order on the
     `<svg>` as Rails' `content_tag` writes it: `class`, `xmlns`, `fill`,
     `viewBox`, `stroke-width`, `stroke`.
   - The prop is `path: String`. Callers pass
     `Routes.adminRoot.path().description` (see the probe).
   - The `small:` size is not ported: only the post-status sub-links use it
     (#218).
6. **The sidebar and the layout.**
   - `AdminSidebar`, from `_admin_sidebar_content.html.erb`: the logo row
     with `{ Current.site.value.name }` and no close button; `<nav>` with
     the Home link only; the user menu with `{ Current.displayName.value }`,
     `{ Current.user.value.email }` and the sign-out form.
   - The sign-out form: `<form id="sign_out_form" class="button_to"
     action={ Routes.adminSession.path() } method="post">`, then
     `{ context.csrfTokenField }`, the hidden `_method=delete`, and the
     button with Rails' classes and the text "Sign out".
   - `Layouts.Admin`, from `layouts/admin.html.erb`: `<html class="h-full
     bg-gray-50">`; `<title>{ title }</title>`; viewport; `noindex,nofollow`;
     `{ context.csrfMetaTags }`; **the same four stylesheet links, in the
     same order, as `layouts/admin_auth.html`**; `{ context.importmapTags }`;
     `<body class="h-full">`; the `flex h-full` wrapper; the desktop
     `<aside>` holding `<AdminSidebar />`; the content column with
     `<Flash variant={ .admin } />` and `<main class="flex-1 overflow-y-auto
     p-4 sm:p-6">@children</main>`.
   - The stylesheet set must match `admin_auth` exactly: Turbo reloads the
     page instead of rendering it when the tracked `<link>`s differ between
     two pages, and sign-in and sign-out move between these two layouts.
   - Left out, each for a stated reason: the mobile chrome (decision 4);
     `csp_meta_tag` (Prose's CSP initializer is all comments, as #216
     found); the `lexxy` stylesheet (the editor is #218's decision).
   - Read the rendered document line by line against the two ERB files
     before pinning it (step 8).
7. **The dashboard.**
   - `DashboardController.show`: `Post.where().sort(\.updatedAt,
     .descending).limit(5).all(on: req.db)`, then
     `render(AdminDashboardShow(posts: posts))`.
   - `admin/dashboard/show.html`: `@layout(Layouts.Admin(title: "Dashboard —
     \(Current.site.value.name)"))`; Rails' heading block (`<h1
     class="text-2xl font-bold text-gray-900">Dashboard</h1>` and "Welcome
     back, NAME."); one card with Rails' card classes (`bg-white shadow
     rounded-lg p-4 sm:p-6`), the `<h2>` "Recent Posts", then either "No
     posts yet." or one row per post: the title in Rails' `<p class="text-sm
     font-medium text-gray-900 truncate">` and a `<p class="text-xs
     text-gray-500">` with `{ post.status.label } · { post.updatedAt.shortDate }`.
   - No `<a>` around the title (decision 1).
   - `Post.Status.label` and `Date.shortDate`, each with its Rails analogue
     in the doc comment.
8. **Tests** (see Test Strategy), then `README.md`.
9. **Prove the Tailwind classes compile, and the Linux build.**
   - In `bin/demo-m1`, after the public route checks: fetch
     `/admin/session/new` (200 on the demo container, which has no users
     and a seeded `SiteSetting`), take the `tailwind` stylesheet's `href`
     from it, fetch that file, and fail unless it contains each of these
     selectors, which only the new files use: `lg\:block`, `w-64`,
     `border-green-200`, `border-red-200`, `overflow-y-auto`, `sm\:p-6`.
     Confirm the first step's status when writing the check; if anonymous
     `/admin/session/new` does not answer 200 there, read the stylesheet
     from the container's `public/assets/` instead.
   - Run `bin/demo-m1` to the end with Docker up (it was reachable during
     planning). The image build is also the Swift 6.2 / Linux proof for the
     new code. Give it a timeout.
   - If Docker is not reachable, say so with an unchecked box in both PR
     bodies. Do not claim the criterion.

### Close out

10. **Gates.**
    - prose-swift: `bin/check` with MongoDB up, and once more with
      `CUMULUS_TEST_MONGO_URL` pointing at a closed port to prove the new
      Mongo suite skips cleanly and the view suite still runs. State the
      two known failures from step 1 by name if they appear.
    - cumulus: `bin/check` on this branch. The generator did not change, so
      the `CUMULUS_GENERATOR_BUILD=1` run is not needed, unless step 2's
      fallback touched `Sources/cumulus`.
11. **Mutants worth running by hand before the PR** (revert each): swap the
    notice and alert blocks in the `.admin` case; drop `LoadAdminLayout`
    from the group (the request tests must fail, not pass by luck); sort
    ascending in the dashboard query; remove `{ context.csrfMetaTags }`
    from the layout; make `pagePath` return the path for POST.
12. **Record the evidence** in `nwwatson/cumulus`, after checking open
    issues for duplicates:
    - a comment on **#217** stating decision 1 (which two parts of its
      criteria move to #218 and why), decision 2 (the form) and decision 3
      (the query);
    - a comment on **#218**: add the "Content" heading, the "All Posts"
      `AdminNavLink` (with `AdminIcon.document`) and the dashboard's edit
      links in the PR that creates `Routes.adminPosts`, and update the
      whole-document pin; its routes must sit inside the
      `RequireAuthentication(), LoadAdminLayout()` group; check that
      Tailwind's scanner reads `.swift` before moving any class string into
      a Swift helper;
    - a comment on **#166** with the `RoutePath` evidence from the probe
      (the two compiler messages and the `.description` spelling);
    - one new `area:port` issue for the mobile admin sidebar
      (`admin_sidebar_controller.js`, the slide-over, the mobile header),
      saying it is not M2 work and what does not work without it. Do not
      add an M2 ledger box for it.
    - Put decisions 1–6 in the prose-swift PR body.
13. **cumulus commit:** this plan, the ledger change, and the agent-memory
    files by explicit path. In `docs/issues/m2/README.md`: tick `#217`, and
    under `#218` add
    `- [ ] From #217: sidebar "All Posts" link and the dashboard's edit links`.
    Message: "Plan #217 and tick it in the M2 ledger"; the body names M2.
14. **Merge order.** With no framework change: the prose-swift PR merges
    first, then the cumulus PR, which closes #217 — so the ledger tick
    lands in the PR that completes the issue. With a framework change
    (step 2's fallback): the cumulus PR first, restore the main checkout to
    `master` and pull, re-run prose-swift's `bin/check`, then merge the
    port.

## Test Strategy

All in prose-swift, Swift Testing. View tests render real compiled
templates with no database; request tests go through the real route table
and a real MongoDB. No mocked driver.

**`AdminScope`** (new support helper). `AdminScope.run(site:user:displayName:pagePath:) { … }`
wraps `RequestScope.run` and sets `Current.site`, `Current.user`,
`Current.displayName` and `Current.pagePath`, each with a default. Every
view test of an admin page uses it. A missing value is not a failed test:
it is a trap that ends the whole run (probed).

**Suite "Layouts.Admin"** (`AdminLayoutTests.swift`, no database):

| Criterion | Case |
|---|---|
| A whole-document render test pins the layout | "renders the Rails head and body structure": the complete document for the fixture site, a fixed user and name, `pagePath` `/admin`, a context with `csrfToken: "test"` and both flash messages, and a one-line body. Compared as a whole string, as `LayoutTests.rendersTheRailsHeadAndBodyStructure` does. Read line by line against `layouts/admin.html.erb` and `_admin_sidebar_content.html.erb` before pinning |
| Sidebar, user menu, Sign out | in the pin; plus "the sign-out form deletes the session" (moved from `AuthFormTests`): `RenderedForm(html, id: "sign_out_form")`, `_method == "delete"`, `authenticity_token == "test"`, and exactly one such form in the document |
| Flash in the admin variant | in the pin (both bars, notice first); "no flash renders no bar" (neither `bg-green-50` nor `bg-red-50` in the document); "the auth variant keeps its markup and order" (the `:auth` block's lines, alert first) |
| CSRF meta tags | in the pin; "no token, no meta tags" with the default context |
| Unported sections are absent | "the sidebar links only what is ported": the set of `href` values inside `<nav>` equals `["/admin"]`. #218 changes this expectation when it adds its link, which is the point of the test |
| Escaping | a display name and a site name containing `<` and `&` render escaped in the sidebar |

Also here: "the Home link is active only on its own page" (`pagePath`
`/admin` gives `bg-gray-100 text-gray-900` and the icon's `text-gray-500`;
any other value gives the hover classes), and
`LoadAdminLayout.pagePath(method:path:)` for GET, HEAD and POST.

**Suite "Admin dashboard"** (`AdminDashboardTests.swift`), `.serialized`,
gated with `.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }`, on `prose_swift_admin_test` through
`AdminTestDatabase.withApp` (`SiteTestDatabase.withApp(database:dropping:)`
with `User`, `App.Session`, `Identity`, `SiteSetting`, `Post`, then
`configureServices`). It is the only writer of that database. It signs in
with `AdminBrowser` and a `TestBrowser`, so form-token checks stay on.

| Criterion | Case |
|---|---|
| `GET /admin` signed in shows the stub | "the dashboard greets the user and lists recent posts": 200, `<h1 class="text-2xl font-bold text-gray-900">Dashboard</h1>`, "Welcome back, Grace Hopper.", the title is "Dashboard — " plus the stored site name |
| The five most recently updated posts | "lists the five most recently updated posts, newest first": seven posts with distinct `updatedAt` values and mixed statuses, inserted in an order that is not the answer; the five newest titles appear in order, the two oldest do not, and a draft is among them |
| Empty state | "says so when there are no posts" |
| The layout on a real request | "the page carries the layout": the `csrf-token` meta tag's value is what `TestBrowser` then sends; the sidebar shows the user's email; the body has no `Signed in as` |
| Flash through the layout | "the sign-in notice shows in the admin bar": after signing in, `/admin` contains the `.admin` notice block around "Signed in successfully." |
| Sign-out from the sidebar | "the sidebar's form signs out": read `sign_out_form` from the fetched page with `RenderedForm`, post its fields with cookies only (no `X-CSRF-Token` header), expect 303 to `/admin/session/new` and no session document |
| Identity missing | "a user without an identity is shown by email" (moved from `AuthTests`): the sidebar and the welcome line show the email, 200 |
| Signed out | already pinned by `AuthTests` "a protected route redirects…"; not repeated |

**Helper pins:** `Date.shortDate` (a single-digit day, `Jan 5, 2024`; a
December date; a time just before midnight UTC, to pin the zone) and
`Post.Status.label` for the three cases.

**Existing tests that change, and why that is not a regression:**

- `AuthTests` "the dashboard names the signed-in user from their identity":
  its two "Signed in as" strings name the page this issue replaces. It pins
  the welcome line instead; the orphan half moves to the dashboard suite.
- `SeedsTests.swift:391`: the same string; becomes "Welcome back, Ada
  Example."
- `AuthFormTests` "the sign-out form deletes the session": the form moved
  from the dashboard page to the sidebar; the test moves with it.
- `AuthTests`' private helpers move to `Support/AdminBrowser.swift` with no
  change in behaviour.

**Not golden-file work.** No template-compiler behaviour changes, and no
cumulus test changes. **The Tailwind criterion is proved by `bin/demo-m1`**
(step 9), not by a Swift test: no v4 binary is available to `swift test`.

## Non-Goals

- **No `Routes.adminPosts`, no placeholder routes or controllers, no file
  at any path `cumulus g scaffold Post --namespace admin` writes** (ADR 0033
  lists them). #218 generates them; a file already there would be skipped
  or refused.
- **No "Posts" link, no post-status sub-links, no dashboard edit links**
  (decision 1; #218).
- **No links to unported sections**: pages, subscribers, labels, segments,
  mailing lists, newsletters, growth, traffic, memberships, profile,
  settings, navigation, passkeys, API tokens, webhooks, exports. No
  `payments_configured?` or `current_user.admin?` checks, since everything
  they guard is absent.
- **No dashboard analytics**: stat cards, charts, traffic sources, top
  posts, newsletters, `render_trend` (M5). No author names or loves counts
  in the stub.
- **No mobile sidebar**: no `admin_sidebar_controller.js`, slide-over,
  backdrop, mobile header or menu button (decision 4).
- **No `admin_editor`, `admin_page_editor` or `newsletter_editor` layouts**
  (#218 and later), and no `lexxy` stylesheet or importmap pin.
- **No port of the unused `admin_helper.rb` helpers** (`admin_input_classes`,
  `admin_button_classes`, `admin_th_classes`, `status_badge`, the status
  colour helpers, `render_trend`), and no rewrite of the class strings #216
  wrote into the sign-in and setup pages. #218 ports what its forms use.
- **No `:public` or `:editor` flash variant**, and no flash on public pages.
- **No `Current.identity`**, and no change to `RequireAuthentication`,
  `LoadAdminSite`, `Session` or `User`.
- **No new CSS files.** The layout, the sidebar partial and the dashboard
  view use Tailwind utility classes only (read), so nothing under
  `app/assets/tailwind/components` needs porting for them. Do not
  add an `@source` line unless step 9 shows a class missing; if it does,
  that is a finding to report, not something to patch silently.
- **No index on `posts.updatedAt`.** Five-of-N without an index is fine at
  this size; #218 lists by the same field and #214 owns index changes.
- **No fix for the `tailwind.css` test or the intermittent taxonomy test**
  if step 1 shows them failing on `master`.
- **No change to cumulus `Sources/`, the generators or their templates.**
  #166 gets a comment, not a fix (ADR 0028 decision 5 keeps it out of M2).

## Risks

- **Two acceptance criteria are met only in part by design** (decision 1).
  If the reviewer does not accept that, the alternative is described there
  and adds one file and one test; nothing else moves.
- **An unset `Current` value is a process-wide trap.** Any route that
  renders `Layouts.Admin` outside the `RequireAuthentication(),
  LoadAdminLayout()` group crashes the request (and, in tests, the run).
  The filter's doc comment and the note to #218 say so; `AdminScope` covers
  view tests.
- **Tailwind is unproved until step 9.** If the scanner misses the new
  templates, the admin renders unstyled and no Swift test notices. #216's
  `admin_auth` utilities were never checked in a built stylesheet either
  (read: prose-swift PR #10 says only v3 is installed), so step 9 may turn
  up a fault that predates this issue. Report it; fix the source list only
  if the fix is one line in `application.css`, else stop and ask.
- **The whole-document pin is whitespace-sensitive.** Component calls add
  blank lines (seen in the probe output). Pin what the compiler renders
  after checking the tags and classes against the ERB, not the ERB's
  whitespace.
- **One more query per admin request** (the identity). Rails makes the same
  lookup lazily. Acceptable for one admin.
- **Below the `lg` breakpoint there is no sidebar and no sign-out**
  (decision 4). Acceptable for M2's desktop demo; filed in step 12.
- **The main cumulus checkout is shared.** Step 2 fast-forwards it; if the
  fallback detaches it, restore `master` promptly.
- **Swift 6.2 on Linux was not probed.** The new code has no route action
  over a file-private type (the 6.2 hang's shape), but the image build in
  step 9 is the only proof.
- **`Flash` is declared by a template and extended in a Swift file.** If the
  template is renamed or moved out of `components/`, the extension stops
  compiling with a "cannot find type" error at the Swift file — loud, but
  two places to edit.

## Complexity Assessment

**medium** — matching the label: about seven small new templates and
helpers, one filter and two test files on patterns #123 and #216 already
set, with a prototype that built and passed during planning and no
framework change; the cost is in the whole-document pin, the moved test
helpers and the two-repository close-out.

## Amendment (review of prose-swift #12, 2026-12-07)

- **Gap.** Nothing pins that `LoadAdminLayout` sets `Current.pagePath` from
  the request. The unit test covers the static `pagePath(method:path:)` and
  the layout tests set the value through `AdminScope`, so the wiring between
  them is untested: replacing `app/filters/LoadAdminLayout.swift:22` with
  `Current.pagePath.value = ""` leaves every test green.
- **Fix.** One assertion in `Tests/AppTests/AdminDashboardTests.swift`'s
  "the page carries the layout" test (around line 90): on `GET /admin` the
  Home nav link carries its active classes, spelled as `AdminLayoutTests`
  spells the active state (the full `<a class="… bg-gray-100 text-gray-900"
  href="/admin">` opening tag).
- **Mutant check.** With the mutant applied the new assertion fails; with
  the line restored it passes.
