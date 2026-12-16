---
title: "Port: the full-screen editor layout — top bar, settings drawer (pin, tabs), post preview — and the mobile admin sidebar (#251)"
labels: [complexity:medium, area:port, kind:feature]
depends_on: []
---
## Milestone & why now
M5, track B. The port's post and newsletter editors sit inside the normal
admin layout with the settings stacked under the body, and the edit page
says so: "the full-screen layout itself is M5"
(`app/views/admin/posts/edit.html:3-4`, `new.html:4`). The version history
is a section under the form, not a drawer tab (`edit.html:24-35`). Below
the `lg` breakpoint the admin has no navigation and no "Sign out" at all
(#251). An admin writing on a laptop or phone in the Swift admin today gets
a worse editor than Prose's; that blocks the switch-off.

Prose's behaviour:
- **Layout choice:** `Admin::EditorResource` picks the editor layout for
  `new edit create update` and `admin` otherwise
  (`concerns/admin/editor_resource.rb:18-20`); posts use `admin_editor`,
  pages `admin_page_editor`, newsletters `newsletter_editor`
  (`uses_editor_layout`, the three controllers' line 4).
- **The layout** (`layouts/admin_editor.html.erb`): no sidebar; one wrapper
  with `autosave editor-drawer post-preview` (`:9-21`); a sticky top bar
  with "← Posts" (autosave's discard-aware back), the save status, the
  page's `top_bar_actions` and the drawer toggle (`editor/_top_bar.html.erb`);
  flash; a centred `max-w-3xl` writing area (`:27-31`); the overlay and the
  discard modal; the drawer (`:39-43`). The head is `editor/_head.html.erb`
  (fonts and typography style for the writing area).
- **The drawer** (`admin/posts/_editor_panel.html.erb`): fixed right,
  `sm:w-[28rem]`, slides in; header with a pin button (sm and up); tabs
  AI (only when AI is configured), Settings, Versions (persisted only); the
  Settings tab holds `_settings_fields` (status, publish at, slug,
  category, tags, featured, visibility, lists, TOC, featured image, meta
  description, delete); Versions is the lazy `version-detail` frame.
  `editor_drawer_controller.js` (198 lines): toggle, tabs, overlay on
  mobile, pin (stored as `prose:editor-drawer-pinned` in localStorage,
  pinned pushes the writing area 28rem, unpinned below 640px).
- **The form** (`admin/posts/_form.html.erb`): title and subtitle
  autogrow, the body; the settings fields join it by `form="post_form"`.
- **Preview:** `GET /admin/posts/:id/preview` (`routes.rb:89-91`) renders
  `_preview` with no layout (`posts_controller.rb:52-54`): title,
  subtitle, author, date or "Draft", reading time, category, featured
  image, body, tags. `post_preview_controller.js` (106 lines) saves first
  if dirty, fetches it, swaps editor and preview; Cmd/Ctrl+Shift+P toggles;
  the top bar's Preview/Edit button (`posts/edit.html.erb:3-16`) shows on
  persisted posts only.
- **Mobile sidebar** (#251): `admin_sidebar_controller.js`, the backdrop,
  the slide-over copy of the sidebar and the `lg:hidden` header in
  `layouts/admin.html.erb`; the `show_close` button in the sidebar partial.

## App-developer API
App code (prose-swift):
```swift
// app/views/layouts/admin_editor.html — a layout with a named slot (ADR 0009)
@template(title: String, backLabel: String, backPath: String, autosave: AutosaveTarget,
          drawer: Slot, topBarActions: Slot?, children: Slot)

// app/views/admin/posts/edit.html
@layout(Layouts.AdminEditor(title: …, backLabel: "Posts", backPath: Routes.adminPosts.path().description,
                            autosave: .update(Routes.adminPosts.path(post.slug))))

static let adminPostPreview = Get("admin/posts/:slug/preview", Admin.PostsController.preview)  // ADR 0057 d5
func preview(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable  // no layout
```
The three JS controllers port verbatim except where they call `request()`,
which already exists in `lib/request.js`; `lib/storage.js` is added.

## Rails analogue / deliberate divergence
`layout :choose_layout` becomes each template naming its layout (ADR 0006:
a template states its layout at compile time; there is no runtime layout
switch). The AI tab is not rendered (39 adds it). Otherwise a straight port.

## Acceptance Criteria
- [ ] `Layouts.AdminEditor` exists; posts new and edit, and newsletters new
      and edit, render in it with no sidebar. Pages (draft 18) use it too
      if 18 has landed; otherwise 18 wires it. The 422 re-render of new and
      edit uses it as well. Tests on rendered HTML.
- [ ] The top bar has the back link (autosave's `handleBack`, so the
      discard modal still guards an untitled new post), the save status,
      the page's actions and the drawer toggle. Test.
- [ ] The post drawer has Settings and, on a saved post, Versions; every
      settings field submits with `post_form` (`form=` attribute), so
      autosave and the Save path store them all. Test per field group that
      the form still round-trips (status, slug, category, tags, featured,
      lists, TOC, meta description).
- [ ] The Versions tab lazy-loads the existing `version-detail` frame, and
      "Restore" still works from inside it. Test.
- [ ] `GET /admin/posts/:slug/preview` answers the preview fragment with no
      layout: title, subtitle, author, date or "Draft", reading time,
      category, body, tags. Unknown slug 404; signed out redirects. Tests.
- [ ] The Preview button shows on persisted posts only; the preview
      reflects unsaved edits because the controller saves first. Manual
      check, recorded in the PR (with the Cmd/Ctrl+Shift+P shortcut).
- [ ] Pinning survives a reload (localStorage) on a wide window and is
      ignored below 640px. Manual check, recorded in the PR.
- [ ] #251: below `lg`, the admin layout has the mobile header with a menu
      button that opens the slide-over sidebar with a close button and a
      backdrop; the two sidebar copies have distinct form ids
      (`sign_out_form` stays unique). #251's notes are followed and it is
      closed by the same PR. Tests updating the whole-document pins in
      `AdminLayoutTests.swift` and `AdminPostsViewTests.swift`.
- [ ] Manual check on a phone-sized window: navigate, sign out, open and
      close the drawer.

## Tests
prose-swift `AppTests` (rendered HTML through `AdminBrowser`); the JS is
checked by hand as recorded above.

## Out of scope
- The AI tab and chat (39), the AI image modal (40).
- Lexxy in the writing area (#255): the body stays a sanitized textarea.
- The page editor's drawer content beyond what 18 ports.
- The `custom_select` restyle of selects: plain selects work in the drawer.
