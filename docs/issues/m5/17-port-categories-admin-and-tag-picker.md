---
title: "Port: categories admin and the post form's tag picker"
labels: [complexity:medium, area:port, kind:feature]
depends_on: []
---
## Milestone & why now
M5, track B (admin parity). "Rails Prose can be turned off" needs every
content screen in the Swift admin. Today prose-swift has no way to make or
rename a category, and no way to tag a post: `Post.Draft` has no `tagIDs`
(`app/models/Post+Draft.swift:15-29`) and `components/admin/post_fields.html`
has no tag field, so every tag a post has came from the importer or seeds.

Prose's behaviour:
- **Routes:** `resources :categories` and `resources :tags, only: [:create]`
  under `/admin` (`config/routes.rb:108-109`). Neither is in Prose's
  sidebar (`layouts/_admin_sidebar_content.html.erb:23-33`); the categories
  admin is reached by URL only.
- **Categories controller** (`admin/categories_controller.rb`):
  - index: `Category.ordered` with `Category.post_counts`, which counts
    posts of every status by `category_id` (`category.rb:12-14`);
  - new, create, edit, update: `name`, `slug`, `description`, `position`;
    success redirects to the index with a notice, failure renders 422;
  - destroy: `button_to … turbo_confirm` on the edit page
    (`categories/edit.html.erb:6`); `has_many :posts, dependent: :nullify`
    (`category.rb:4`);
  - found by slug (`categories_controller.rb:43`).
- **Category model:** `validates :name, presence, uniqueness`;
  `slugged_from :name, uniquify: false` (`category.rb:6-8`), so the slug
  is `name.parameterize` when blank, must match `Sluggable::SLUG_FORMAT`
  and be unique (`concerns/sluggable.rb:4,14,19`).
- **Tag create** (`admin/tags_controller.rb:3-11`):
  `Tag.find_or_initialize_by(name: name.strip)`, saved, answered as JSON
  `{id, name, slug}`, or 422 `{errors}`. Tag names are unique, slug as
  for categories (`tag.rb:6-9`).
- **Tag picker** (`shared/_tag_select.html.erb`, 276-line
  `tag_select_controller.js`): pills plus a filter box over every tag by
  name; Enter or "Create “…”" POSTs `{tag: {name}}` as JSON
  (`tag_select_controller.js:149-156`) and selects the result; one hidden
  `post[tag_ids][]` per selected tag plus an empty sentinel so clearing
  every tag still submits (`_tag_select.html.erb:12-13`). The post form
  permits `tag_ids: []` (`admin/posts_controller.rb:72`).
- **Who:** any signed-in user, writers included (`base_controller.rb:5`).
  The ledger lists writers reaching categories as a Prose defect (owner
  decision 2). Prose never ran in production and has no users, so the
  decision leans firmly to "fix": the categories admin is admin-only
  here, through a `RequireAdmin` filter (whichever of 17 and 19 lands
  first adds it; Prose has `require_admin` in `authorization.rb:6`). Tag create stays
  open to writers, who tag their own posts.

## App-developer API
App code (prose-swift), no framework change:
```swift
static let adminCategories = Resources(in: admin, param: "slug",
    index: Admin.CategoriesController.index, new: Admin.CategoriesController.new,
    create: Admin.CategoriesController.create, edit: Admin.CategoriesController.edit,
    update: Admin.CategoriesController.update, destroy: Admin.CategoriesController.destroy)
static let adminTags = Resources(in: admin, create: Admin.TagsController.create)

// Category.destroy(on:) — dependent: :nullify
try await Post.where(\.categoryID == category.id).updateAll(.set(\.categoryID, to: nil), on: db)

// TagsController.create — the picker's JSON answer (FormOutcome's json: twin, ADR 0063 decision 6)
return .redirect(to: Routes.adminPosts.path(), json: CreatedTag(tag))
```
The picker sends `URLSearchParams` (`tag[name]=…` becomes `name=…`), as
the port's `autosave_controller.js:77-84` already does, because `req.form`
reads only URL-encoded bodies. The form token travels in `X-CSRF-Token`
(`FormToken.swift:24`), which `lib/request.js` sets.

## Rails analogue / deliberate divergence
A straight port of the controllers. Divergences:
- `post_tags` is `Post.tagIDs`; the post count per category is
  `count(groupedBy: \.categoryID)` (ADR 0013 §9).
- The picker drops the empty sentinel: an absent `tagIDs[]` decodes as
  none and saves none (ADR 0027 decision 3), as `mailingListIDs` does
  (cumulus#312).
- The picker's request body is URL-encoded, not JSON.

## Acceptance Criteria
- [ ] `Category` validates name presence and uniqueness, slug presence,
      format (`^[a-z0-9]+(?:-[a-z0-9]+)*$`) and uniqueness. A blank slug is
      filled from `name.parameterize`, with no `-1` suffixing. Tests.
- [ ] `/admin/categories` lists categories by position with each one's post
      count (all statuses; a category with no posts shows 0). One grouped
      count, not one query per row. Test.
- [ ] Create and update redirect to the index with Prose's notices.
      A blank name or a duplicate name or slug answers 422 with the form
      and the errors. Tests.
- [ ] Destroy asks to confirm, deletes the category and sets `categoryID`
      to nil on every post that had it, published or draft. Test.
- [ ] An unknown slug is a 404 on edit, update and destroy. Test.
- [ ] A writer (`role: .writer`) is redirected from every categories
      action with Prose's "not authorized" alert
      (`concerns/authorization.rb:6-9`); an admin is let through. Tests.
      This fixes a Prose defect (owner decision 2, leaning "fix").
- [ ] `POST /admin/tags` with `name=" Swift "` creates "Swift" and answers
      `{id, name, slug}` (200, JSON). Posting the same name again answers
      the existing tag; no duplicate. A blank name answers 422 `{errors}`.
      Tests.
- [ ] `POST /admin/tags` without a form token is refused, and signed out is
      redirected to sign-in. Tests.
- [ ] The post form has the tag picker, ported from Prose's partial and
      controller (`tag_select_controller.js` adapted only for the URL-encoded
      body). Saving with tags stores `tagIDs` in the order chosen; saving
      with every pill removed stores `[]`; an id of no tag is never stored
      (Rails raises `RecordNotFound`; dropping it, as
      `keepKnownMailingLists` does, is acceptable). Tests for each.
- [ ] Autosave carries the tags: a JSON save of the form keeps them. Test.
- [ ] Every page uses `Layouts.Admin`. No sidebar link is added (Prose has
      none).
- [ ] Manual check, recorded in the PR: create a tag from the picker,
      select, remove and save in a browser.

## Tests
prose-swift `AppTests` against a real Mongo through `AdminBrowser`, beside
`AdminPostsFormTests.swift`.

## Out of scope
- A tags admin (index, rename, delete): Prose has none.
- Reordering categories by drag: Prose edits `position` as a number.
- The `custom_select` restyle of the category select (24 owns the drawer).
- The REST API's `tags#create` (36).
