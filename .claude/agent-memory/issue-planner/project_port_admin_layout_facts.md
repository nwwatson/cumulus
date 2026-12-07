---
name: cumulus-port-admin-layout-facts
description: Facts probed or read while planning #217 (port admin layout, flash, dashboard stub) — a component prop cannot be a RoutePath (pass `.description`), an app enum nested in a generated component via a Swift extension works, an unset RequestLocal kills the whole test process, no Tailwind v4 on this machine and downloaded binaries cannot be run, scaffold `--skip` makes placeholder files at generator paths dangerous, Rails admin chrome facts issue bodies get wrong
metadata:
  type: project
---

Planned 2026-12-07 (cumulus 89987a4, prose-swift c94bdce). Re-check before citing.

**Probed (scratch copy of prose-swift, Swift 6.4 macOS; recipe in [[cumulus-port-auth-facts]]):**
- **`RoutePath` cannot cross a component boundary.** `@template(path: RoutePath)` →
  `cannot find type 'RoutePath' in scope` (#166: generated files import only CumulusView);
  `path={ Routes.x.path() }` into a `String` prop → `cannot convert value of type 'RoutePath' to
  expected argument type 'String'`. What compiles: `path: String` and
  `path={ Routes.x.path().description }`. `href={ Routes.x.path() }` on a plain tag is fine.
- **An app type nested in a generated component works:** `extension Flash { enum Variant }` in a
  Swift file, `@template(variant: Flash.Variant)` in `components/flash.html`, `@switch variant {
  @case .auth { … } @case .admin { … } }`, called as `<Flash variant={ .admin } />`. #166 only
  bites types from other modules. `@template()` with no props compiles. `Layouts.Admin` does not
  collide with a controllers `enum Admin`. A `SafeHTML` interpolated inside inline `<svg>` is raw.
- **Reading an unset `RequestLocal` in a view test ends the whole `swift test` process** (fatal
  error, not a recorded issue), so the output shows no failing test. Any layout that reads
  `Current.*` needs one shared test helper that sets every value; plan it with the layout.
- Component calls add blank lines to the output; moving inline markup into a component changes
  whitespace only. Whole-document pins are written from the rendered output, checked against ERB.
- A prototype of a port (templates + filter + controller) builds in ~2 min cold-ish and the
  whole prose-swift suite runs in ~4 s; prototyping the change is a cheap way to find which
  existing pins move (here: three "Signed in as" strings).

**Environment:**
- Only Tailwind **v3** is installed (rbenv shim); Prose's CSS is v4. Downloading the v4
  standalone binary worked but **executing it was refused by the session's permission
  classifier** — do not retry. The only Tailwind proof available is the Docker image build
  (`bin/demo-m1`, checksum-pinned v4.1.18). "Classes compile" criteria need a built-stylesheet
  grep in the demo script. Whether Tailwind v4's scanner reads `.swift` files is unprobed: keep
  class strings in `.html` until someone checks.
- prose-swift PR #10 never checked `admin_auth`'s utilities in a built stylesheet.
- The main cumulus checkout lagged `origin/master` again (26a9b11 vs 89987a4): "fast-forward it"
  stays a numbered step in every port plan.

**Sequencing between port issues:**
- `cumulus g scaffold … --skip` (ADR 0033 d2; how #218 runs over the existing `Post`) leaves any
  existing file with other bytes untouched. So an earlier issue must not create placeholder
  files at paths a later generator run writes (`app/controllers/admin/PostsController.swift`,
  `app/config/admin_posts_routes.swift`), and a placeholder elsewhere redeclares
  `Routes.adminPosts`. M1's "placeholder controller that 404s" precedent (#123) does not carry
  over to generator-started issues. #217's plan moved the links to the issue that owns the
  routes and said so as a flagged interpretation.
- `AuthTests`' request helpers are private to that file; generated scaffold tests bring their
  own. A second hand-written admin suite means moving them to `Tests/AppTests/Support/`.

**Rails admin chrome (read, not run):**
- `layouts/admin.html.erb` renders the sidebar partial twice (desktop `hidden lg:block`, and a
  mobile slide-over driven by `admin_sidebar_controller.js`); without the controller there is
  no navigation or sign-out below `lg`. Two copies would also duplicate any form id.
- Flash order differs by variant: `:auth` is alert then notice, `:admin` (and `:public`,
  default) notice then alert.
- Sidebar label is "All Posts" under a "Content" heading, with Published/Scheduled/Drafts
  sub-links (`small: true`) that are `?status=` filters.
- `admin_nav_link` uses `current_page?(path)`, which is false for non-GET/HEAD requests.
- `Admin::DashboardController#show`'s `@recent_posts` is `Post.published.by_publication_date
  .limit(5)`; issue #217 says "most recently updated". `current_user.display_name` is
  `identity&.name`.
- The three admin chrome files use Tailwind utilities only; `admin.html.erb` also links a
  `lexxy` stylesheet (editor).

**Why:** #217's issue body sketched `<AdminSidebar />`, `<Flash variant={ .admin } />` and
links to routes a later issue creates; only building the prototype showed the `RoutePath`
limit and the test-process trap, and only reading ADR 0033 showed why placeholders were unsafe.

**How to apply:** cite for #218 (it adds the Posts link, edit links, more nav icons, and must
sit inside the group whose filter sets the layout's `Current` values), #219, and any later
admin page or component that takes a path. Related: [[cumulus-port-auth-facts]],
[[cumulus-port-view-facts]], [[cumulus-scaffold-generator-facts]],
[[cumulus-csrf-and-turbo-facts]].
