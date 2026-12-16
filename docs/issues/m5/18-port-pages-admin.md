---
title: "Port: pages admin — list, write, autosave, publish and delete static pages"
labels: [complexity:medium, area:port, kind:feature]
depends_on: []
---
## Milestone & why now
M5, track B (admin parity). prose-swift serves pages publicly
(`PagesController.swift:10-12`, the `/:slug` catch-all) but every page came
from the importer; there is no way to write, edit or delete one. Rails
can't be switched off while "About" can only change in Rails.

Prose's behaviour (`admin/pages_controller.rb`, `page.rb`):
- **Routes:** `resources :pages` under `/admin` (`routes.rb:132`), found by
  slug (`pages_controller.rb:45`). There is no `show` action.
- **index:** every page by title, with a status badge and `/slug`
  (`pages/index.html.erb:9,35-47`); an empty state otherwise.
- **new / create / edit / update:** `title`, `slug`, `status` (draft or
  published), `content`, `meta_description` (`pages_controller.rb:49`).
  Through `Admin::EditorResource` (`concerns/admin/editor_resource.rb:22-34`):
  a browser gets a redirect to edit with a notice, or the 422 page; the
  autosave's JSON request gets `{slug, url, edit_url}` or 422 `{errors}`
  (`pages_controller.rb:52-58`), as for posts.
- **destroy:** confirmed `button_to` in the settings panel
  (`pages/_settings_fields.html.erb:39-44`), redirect to the index.
- **Validations** (`page.rb:11-22`): title present; meta description at
  most 160; slug from `title.parameterize` with `-1`, `-2` suffixes
  (`slugged_from :title`, uniquify defaults true), URL-safe format, unique,
  and not one of 17 `RESERVED_SLUGS` (`admin posts authors … email-preferences`).
- **The form:** a title textarea and the body (Lexxy) in the writing area;
  status, slug, a "manage navigation" note (link only for admins) and meta
  description in the drawer (`pages/_settings_fields.html.erb`).
- **Prose defect:** `published_at` is permitted but no field sends it, and
  only `publish!` sets it (`concerns/publishable.rb:18-20`), so a page set
  to "Published" in the admin has `published_at` nil and `Page.live`
  (`publishable.rb:11`) never shows it. The port fixed the same defect for
  posts in `Post+Write.swift` `beforeSave` (cumulus#218 decision 2); this
  draft does the same for pages.

What prose-swift has: `Page` with `showInNavigation` and `position`
(`app/models/Page.swift:14-15`), which Prose removed in
`20260918120000_create_navigation_items.rb:17-18`. Draft 19 owns that
change; this draft does not edit those fields or show them in the form.

## App-developer API
App code (prose-swift):
```swift
static let adminPages = Resources(in: admin, param: "slug",
    index: Admin.PagesController.index, new: Admin.PagesController.new,
    create: Admin.PagesController.create, edit: Admin.PagesController.edit,
    update: Admin.PagesController.update, destroy: Admin.PagesController.destroy)

extension Page {
    struct Draft: Decodable, Sendable {
        var title: String; var slug: String?; var status: Status
        var bodyHTML: String; var metaDescription: String?
    }
    static let reservedSlugs: Set<String> = ["admin", "posts", /* … page.rb:16-20 */]
}

func update(_ req: Request, slug: String) async throws -> FormOutcome   // json: SavedPage(page)
```
The body is a sanitized HTML `<textarea>`, as the post form is today, run
through `HTMLSanitizer.post`; Lexxy is #255.

## Rails analogue / deliberate divergence
A straight port of `Admin::PagesController` and its `EditorResource`
answers, mirroring `Admin.PostsController`. Divergences:
- publishing with no date publishes now (the #218 decision 2 fix);
- `bodyPlain` is derived on save (the port stores it for `seoDescription`,
  `Page.swift:18-19`) instead of `content.to_plain_text` at read time.

## Acceptance Criteria
- [ ] `/admin/pages` lists every page by title with its status and
      `/slug`, and shows the empty state when there are none. Test.
- [ ] Create from the form: the author is the signed-in user's identity,
      the slug comes from the title when blank (`about`, then `about-1`),
      the body is cleaned by `HTMLSanitizer.post`, and the browser lands on
      edit with "Page created." (Prose's notice). Test.
- [ ] Validation: a blank title, a 161-character meta description, a slug
      with a capital or a space, a duplicate slug and each reserved slug
      answer 422 with the form and the error. Test covering every reserved
      slug, so the list cannot drift from `page.rb:16-20`.
- [ ] A page saved as published with no date gets the save's instant (whole
      seconds) and is served at `/:slug` right away. Test. This fixes a
      Prose defect; owner decision 2 leans to "fix" since Prose never ran
      in production.
- [ ] Saving it back to draft takes it off `/:slug` (404). Test.
- [ ] The JSON twin: an `Accept: application/json` create answers
      `{slug, url, edit_url}`; an invalid one answers 422 `{errors}`. The
      port's `autosave_controller.js` works on the page form unchanged.
      Tests.
- [ ] Renaming the slug moves the public URL; the old one is a 404. Test.
- [ ] Destroy asks to confirm and redirects to the index. An unknown slug
      is a 404 on edit, update and destroy. Tests.
- [ ] Every write checks the form token, and a signed-out request
      redirects to sign-in. Tests.
- [ ] The sidebar gains "Pages" under Content, as Prose has it
      (`_admin_sidebar_content.html.erb:31`).
- [ ] The settings fields show Prose's navigation note; its "Manage
      navigation" link appears only for an admin, and only once draft 19's
      route exists.
- [ ] Seeds include a draft page.

## Tests
prose-swift `AppTests` against a real Mongo through `AdminBrowser`, beside
`PagesControllerTests.swift`.

## Out of scope
- The full-screen `admin_page_editor` layout and its drawer: draft 24
  (whichever of 18 and 24 lands second wires the page form into it).
- Lexxy and attachments in page bodies (#255, 10).
- Navigation fields and the header menu (19).
- Page versions or previews: Prose has neither.
