---
name: cumulus-port-admin-twin-facts
description: Facts for planning any M5 "second admin resource" port in prose-swift (read while planning #445 pages admin) — which shared test pins every new admin write route or sidebar link moves, where prose-swift keeps per-resource routes, that the autosave script defaults to the post form's selectors, that seeds already hold a draft page, Prose locale and sidebar paths issue bodies get wrong
metadata:
  type: project
---

Read 2026-12-16 (cumulus e898a5e, prose-swift deb6eb8, prose-rails c176ff7). Nothing was built; re-check before citing.

**Pins every new admin route or sidebar link moves (prose-swift):**
- `AdminPostsTests.onlyThePostsRoutesWrite` lists every non-GET route in registration order: a new
  write route means editing that list, in a file the posts owner also edits.
- The admin sidebar is pinned as whole-document lines in `AdminLayoutTests` (once, plus
  `sidebarLinksOnlyWhatIsPorted`) and three times in `AdminPostsViewTests`. One new `AdminNavLink`
  moves all four. Regenerate from rendered output (component calls add blank lines).
- `AdminIcon` is an enum: a new sidebar icon is an edit to that shared file (place the case mid-enum
  when sibling branches are open, not at the end).
- With parallel M5 sessions, these pins plus `routes.swift` and `admin_sidebar.html` are the
  conflict points; plan "rebase late, keep both sides' lines".

**Layout:** per-resource routes live in `app/config/admin_<resource>_routes.swift` as
`extension Routes`, and are listed again in `Routes.body` inside the
`RequireAuthentication(), LoadAdminLayout()` group. Controllers are `extension Admin` in
`app/controllers/admin/Admin<Resource>Controller.swift`. Model behaviour is split into
`Model+Write.swift` / `+Draft.swift` / `+View.swift`. The autosave test helpers
(`sendJSON`, `submitted`) are private to the posts suites: a second editor suite copies them.

**Autosave script:** `autosave_controller.js` defaults `formSelector` to `#post_form` and
`titleSelector` to `#post_title`; the port's post pages set only the title selector. A second
editor must set `data-autosave-form-selector-value`. Prose's own `admin_page_editor.html.erb`
sets neither, so its page autosave looks broken (`new FormData(null)`); read, not run.

**Already there:** `DevData` seeds a live "About" and a draft "Colophon" page, pinned by
`SeedsTests`; "seeds include a draft page" criteria are pre-satisfied. `Page.authorID` is an
Identity id. `FormOutcome.redirect(to:notice:json:)`/`.invalid(_:json:)` cover the JSON twin;
there is no `.exclusion` validation rule (use `.custom`).

**Prose facts issue bodies misstate:** the sidebar partial is
`app/views/layouts/_admin_sidebar_content.html.erb` (not `shared/`); admin strings are in
`config/locales/en.yml` under `admin.<resource>` and `flash.admin.<resource>`; a literal
`{slug}` in a locale string needs `\{slug\}` in a Cumulus template; `Admin::BaseController`
only requires authentication, so a controller without `require_admin` is open to writers;
Prose is SQLite (binary collation, same as Mongo's default sort); `RESERVED_SLUGS` has two
words with `_` that also fail the slug format.

**How to apply:** cite for #444 (categories admin), #446 (navigation), #451 (editor layout),
#447-#449 (settings/profile) and any other admin port; start the Files to Touch list from the
pins above. Related: [[cumulus-port-admin-posts-facts]], [[cumulus-port-admin-layout-facts]],
[[cumulus-port-repo-facts]], [[re-probe-issue-claims]].
