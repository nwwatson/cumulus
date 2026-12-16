---
name: cumulus-port-navigation-facts
description: Facts read or probed while planning #446 (navigation items port) that later port plans reuse - Request.form doc says "no arrays" but arrays decode, a Resources/Member/Resource trio covers a reorder endpoint with no gap, public-layout RequestLocal sites, issue-comment locations to verify, importer gone, RequireAdmin absent at f46546b (#444 then added it), template shapes probed
metadata:
  type: project
---

Planned 2026-12-16 (cumulus 47b4ea8, prose-swift f46546b, prose-rails c176ff7). Re-check before citing.

- **`Request.form`'s doc comment says "no arrays"; that is stale.** `FormDecodingTests` pins
  `tags[]=a&tags[]=c` into `[String]`, an absent `[String]` is `[]`, and ADR 0070 decision 9
  relies on it. Trust the test, not the comment.
- **A drag-reorder endpoint needs no framework work:** `Resource("x_order", in: admin, update:)`
  registers PATCH + PUT (listed) and an unlisted `_method` POST; the action returns
  `JSONResponse<Never>` / `.noContent`; an empty 422 is `throw Abort(.unprocessableEntity)`
  (answers the app's `422.html`). A no-JS fallback is a `Member(post:)` with a hidden field.
- **Public layout request locals:** only `LoadSiteContext`, `LayoutTests`, `PostsViewTests` and
  `FeedTests` (two scopes) set the values `Layouts.Public` reads. A new `RequestLocal` read by
  the public layout must be set in all of them or the test process traps.
- **Carried-over issue comments misplace things:** the "#446 marker in the pages admin index"
  was in `components/admin/page_settings_fields.html`. Grep for the `TODO(cumulus#N)` marker.
- As of f46546b: the importer is gone (#476), no `RequireAdmin` filter exists; #444 and #446 both plan it at `app/filters/RequireAdmin.swift` (first of
  #444/#446/#447-449 to land adds it; a plan should fix its exact text so parallel sessions
  write the same struct), `AdminBrowser.makeUser`/`signIn` take `role:`, the sidebar has a
  System section, `SiteTestDatabase.contentModels` is the drop/count list for public suites.
- **Rails `current_page?`** (needed for `aria-current`): GET/HEAD only, both sides unescaped,
  query compared only when the link has `?`, one trailing `/` stripped, fragments not stripped.
- **Template shapes probed** with a sibling worktree's compiler binary: two adjacent in-tag
  `@if` blocks, `SafeHTML` inside `<svg>`, `id="x_{ expr }"`, `RoutePath` in a `data-`
  attribute, curly quotes around an interpolation in an attribute.
- Prose's CSS for masthead/footer is ahead of the port's; diff
  `app/assets/tailwind/components/_*.css` between the repos and port only the classes the
  issue's markup uses (the reading-list ones belong to #472).

**Why:** the issue proposed route shapes and a comment location that each needed checking
against the code; all three shapes fit, the comment location did not.

**How to apply:** any port with a fetch-driven endpoint, an admin-only screen, or a change to
the public layout. Related: [[cumulus-port-admin-twin-facts]], [[cumulus-response-header-gap]],
[[cumulus-port-editor-layout-facts]].
