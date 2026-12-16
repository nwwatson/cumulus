# Issue #444: Port: categories admin and the post form's tag picker

Planned 2026-12-16 against cumulus master `47b4ea8` (the shared checkout
`/Users/nwwatson/Projects/full-stack-vapor/cumulus`, which prose-swift
builds against; #439 is in it), prose-swift `f46546b` (worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-444`, branch
`issue-444-categories-tags`, level with `origin/master`, #451, #453 and
#456 merged) and the Rails source in
`/Users/nwwatson/Projects/full-stack-vapor/prose-rails`. One claim is marked
**probed**: the tag picker component was run through a
`cumulus-template-compiler` binary built after the last `CumulusTemplates`
change. Nothing was built with `swift build`; step 0 proves the base is
green first.

## Understanding

Three pieces of Prose's admin are ported into prose-swift.

1. **Categories admin.** `/admin/categories`: index (by `position`, with
   each category's post count), new, create, edit, update, destroy. Keyed
   by slug. Admin-only, which Prose is not (owner decision 2, 2026-12-15).
2. **Tag create.** `POST /admin/tags` finds or creates a tag by its
   trimmed name and answers JSON. Open to writers.
3. **The tag picker** in the post form's settings drawer, with
   `Post.Draft.tagIDs`, so a post's tags can be set from the admin.

**Where the code goes.** This is a port issue. All Swift, HTML and
JavaScript land in the prose-swift worktree named above. Nothing changes
under cumulus `Sources/`. The cumulus side is this plan and the ledger
tick. Do not touch `/Users/nwwatson/Projects/full-stack-vapor/prose-swift`
(an old branch).

**The issue's API sketch is out of date in one place; plan with what
shipped.** The issue's "App-developer API" section has
`TagsController.create` return `.redirect(to:json:)` (the `FormOutcome`
JSON twin, ADR 0063 decision 6). Its last section ("Changes from the
accepted M5 ADRs") overrides that, and ADR 0070 decision 9 says why: the
twin's `.invalid` needs a rendered page and tag create has none. #439
shipped `JSONResponse` and `any WriteResponse`
(`Sources/CumulusCore/JSON/JSONResponse.swift`), and `Resources(create:)`
takes `-> any WriteResponse` (`Routing/Resources.swift:72,272`). So the
action is the one ADR 0070 prints under "Browser JSON":

```swift
func create(_ req: Request) async throws -> any WriteResponse {
    …
    return JSONResponse.ok(TagChoice(tag))                                    // 200 {id, name, slug}
    return JSONResponse.status(.unprocessableEntity, TagErrors(errors: …))   // 422 {errors: […]}
}
```

The request body stays URL-encoded (`name=…`, read by `req.form`), as the
issue and ADR 0070 decision 9 both say.

**What was checked against the code.**

| Claim | What the code says |
|---|---|
| `Post.Draft` has no `tagIDs` | True (`app/models/Post+Draft.swift:20-35`). It now has `visibility` (required, #453) and `mailingListIDs`. |
| The post form's settings are in `components/admin/post_fields.html` | **Moved.** #451 put them in `components/admin/post_settings_fields.html`, rendered in the drawer outside `<form id="post_form">`; every control carries `form="post_form"`. The picker goes there. |
| `RequireAdmin` exists | **No.** Nothing in prose-swift `app/` or `Tests/` names it, and the #446 worktree has not added it yet. This issue adds it. |
| `Category` and `Tag` validate | **No.** Both have only the unique `slug` index, no `validations`, no `beforeValidation` (`Category.swift`, `Tag.swift`). `Category.swift`'s doc comment says name uniqueness "arrives with M2". The tag picker needs `Tag`'s rules as much as the categories admin needs `Category`'s. |
| `count(groupedBy: \.categoryID)` works on an optional field | True: `[ObjectID?: Int]`, with a `nil` key for posts without one (`Query+Terminals.swift:66-80`). |
| `.set(\.categoryID, to: nil)` clears the field | True: it `$unset`s, which is how `@Model` stores a `nil` optional (`FieldUpdate.swift:59`). `Post+Destroy.swift:51` does the same for `sourcePostID`. |
| `lib/request.js` sends the form token | True; the port's file is byte-identical to Prose's. It sets `X-CSRF-Token` and the URL-encoded `Content-Type` for a `URLSearchParams` body. |
| `tag_select_controller.js` needs only `lib/request` | **No.** It also imports `lib/click_outside` and `lib/listbox`, which the port does not have. Both are ported unchanged (29 and 170 lines, no further imports). |
| `AdminBrowser.signIn` is fixed to one admin | No longer: `makeUser` and `signIn` take `role:`. |
| An existing test pins "a form save leaves tags alone" | True: `AdminPostsTests.saveLeavesTagsAlone`. It passes today because no form field exists. See Test Strategy for what happens to it. |
| Rails line references in the issue | All true. `admin/tags_controller.rb:4` is `Tag.find_or_initialize_by(name: tag_params[:name].strip)`. |

**Rails behaviour the plan is written against** (read from the source, not
the issue's summary).

- `Category`: `validates :name, presence: true, uniqueness: true`
  (case-sensitive; the database is SQLite, binary collation), then
  `slugged_from :name, uniquify: false`, which adds `validates :slug,
  presence: true, uniqueness: true, format: { with: SLUG_FORMAT }` with the
  default message "is invalid" and a `before_validation` that sets `slug =
  name.parameterize` when the slug is blank and the name is present, with
  no `-1` suffix. The format rule has no `allow_blank`, so a blank slug
  gets "can't be blank" and "is invalid". The database has a unique index
  on `slug` only, none on `name`. `Tag` has the same rules.
- `Category.post_counts`: `Post.where.not(category_id: nil).group(:category_id).count`,
  every status.
- `has_many :posts, dependent: :nullify`: an `UPDATE` that sets
  `category_id` to NULL and does not touch `updated_at`.
- Notices (`config/locales/en.yml`, `flash.admin.categories`): "Category
  created.", "Category updated.", "Category deleted.". Page strings
  (`admin.categories`): "Categories", "New Category", "Name", "Slug",
  "Posts", "No categories", "Get started by creating a new category.",
  "Edit Category", placeholder "auto-generated-from-name", help "Leave
  blank to auto-generate from name.". The delete button says "Delete" and
  confirms with "Are you sure?". The picker's placeholder is "Search or
  create tags...".
- `require_admin` (`concerns/authorization.rb:6-9`): `redirect_to
  admin_root_path, alert: "You are not authorized to perform this
  action."`.
- The picker (`shared/_tag_select.html.erb`, called from
  `admin/posts/_settings_fields.html.erb:41-50` between Category and
  Featured, label "Tags", `tags: Tag.all.order(:name)`, `form_attr:
  "post_form"`, `create_url: admin_tags_path`).

**Decisions this plan makes where Prose and the port differ.** Each is
small; the PR body lists them. Items 1 and 2 are the ones an owner might
want to overrule.

1. *Selected tags render in stored order, not name order.* Prose prints
   the selected hidden inputs and pills in name order, which is harmless
   there (a join table has no order). Here `Post.tagIDs` is an ordered
   array and the public page prints tags in that order. If the form
   printed them by name, the first save of any post would reorder its
   tags, and "stores `tagIDs` in the order chosen" would not survive a
   second save. So the hidden inputs and pills follow `post.tagIDs`; the
   dropdown options stay in name order, as in Prose.
2. *A category is deleted first, then its posts are cleared*, as
   `MailingList.destroy(now:on:)` does. MongoDB has no transaction here.
   Every reader already tolerates a `categoryID` that names no category
   (`post.category.first`, `categories[$0]` lookups, the form's select
   falling back to "No category"). `updatedAt` is not moved, as Rails'
   nullify does not move it.
3. *No empty sentinel.* A form with no pills sends no `tagIDs[]`, which
   decodes as `nil` and saves `[]` (ADR 0027 decision 3; `mailingListIDs`
   does the same).
4. *Unknown tag ids are dropped*, order kept (`keepKnownMailingLists`
   precedent; the issue allows it). A value that is not an ObjectID at all
   is a `FormError`, 400, as for `mailingListIDs`.
5. *A refused category update keeps posting to the stored slug.* Rails
   builds the form action from the changed, unsaved slug. The port passes
   `savedSlug`, as the post pages do.
6. *A blank `position` is 0.* Rails writes NULL into a NOT NULL column
   (a 500). A non-number is a `FormError`, 400.
7. *Tag create with no `name` field at all answers the blank-name 422.*
   Rails raises (400 or 500). The picker never sends that.
8. *A tag name that differs only by case from an existing one answers
   422* ("Slug has already been taken"), exactly as Prose does: the lookup
   is by exact name, and the slug collides. The picker hides "Create" when
   a tag matches case-insensitively, so a user rarely reaches it.
9. *`strip` is `trimmingCharacters(in: .whitespacesAndNewlines)`.* ADR
   0070's sample writes `.whitespaces`; Ruby's `strip` also removes
   newlines. The sample is a sketch, not the rule.

## Milestone

M5, track B (admin parity). The Prose need: "Rails Prose can be turned
off" requires every content screen in the Swift admin, and today
prose-swift cannot create or rename a category or tag a post; every tag a
post has came from the importer or the seeds. Ledger line: `#444
(17-port-categories-admin-and-tag-picker)` in
`docs/issues/m5/README.md`. Blocker #439 is merged.

## ADR Coverage

No new API surface. Everything is app code in prose-swift built from
shipped, ADR-covered cumulus API:

- `JSONResponse`, `any WriteResponse`, `TestBrowser.jsonHeaders`: ADR 0070
  decisions 1, 2, 8 and 9 (decision 9's table names this endpoint), with
  ADR 0081 for spellings.
- `Resources(in:param:…)`, `Group(before:)`, `BeforeFilter`,
  `Abort.redirect`: ADR 0010.
- `req.form`, optional fields reset when absent, `FormOutcome`: ADR 0027
  (decision 3 for `tagIDs`).
- `count(groupedBy:)`: ADR 0013 §9. `updateAll(.set(…, to: nil))`: ADR
  0046.
- Validation rules: ADR 0030. The unique index's refusal reported as
  the rule's error: ADR 0026 §6.
- Form tokens and `X-CSRF-Token`: ADR 0032. `RenderedForm`: ADR 0028.

ADR 0063 decision 6 (the `json:` twin) is **not** used for tag create; it
stays in use for autosave, which this issue does not change.

**Framework gaps: none found.** If the implementer meets one, the rule in
prose-swift `CLAUDE.md` applies: stop, file it in `nwwatson/cumulus`
(`kind:gap`, `area:…`, `needs-adr` if it is new app-developer API), and
do not work around it in prose-swift.

## Files to Touch

All paths but the last two are in
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-444`.

Models:

- `app/models/Category.swift` — add `validations` in Rails' order:
  `.presence(\.name)`, `.unique(\.name)`, `.presence(\.slug)`,
  `.unique(\.slug)`, `.format(\.slug, Slug.format)` (default message "is
  invalid"), and a `.custom` rule adding "is invalid" to `\.slug` when the
  slug is blank (Cumulus's `.format` passes a blank value; `Post+Write.swift:39-41`
  is the precedent). Add `beforeValidation`: when `slug.isBlank` and
  `!name.isBlank`, `slug = name.parameterized`, **no** suffix loop. Fix the
  doc comment ("arrives with M2"). `indexes` does not change
  (`ModelDeclarationTests` pins it; Rails has no name index).
- `app/models/Category+Write.swift` — **new.** `init(name:)` for a blank
  new category (position 0); `struct Draft: Decodable, Sendable { name:
  String?; slug: String?; description: String?; position: Int? }`;
  `apply(_:)` (missing name is `""`, blank description is `nil`, blank
  position is 0); `static func postCounts(on:) -> [ObjectID?: Int]` as
  `Post.where().count(groupedBy: \.categoryID, on: db)` (one aggregation,
  every status; the `nil` key is simply never looked up);
  `func destroy(on:)`: `delete`, then `Post.where(\.categoryID ==
  id).updateAll(.set(\.categoryID, to: nil), on: db)`.
- `app/models/Tag.swift` — the same five rules and custom rule as
  `Category`, the same `beforeValidation`, and `init(name:)`.
- `app/models/Post+Draft.swift` — `var tagIDs: [ObjectID]?` on `Draft`
  with a doc comment (no pills sends none, which saves none); `apply`
  copies it de-duplicated in order, as it does `mailingListIDs`. Update
  the type's doc comment (`tag_ids: []` is now ported).
- `app/models/Post+Tags.swift` — **new.** `mutating func
  keepKnownTags(on:)` (drops ids that name no tag, keeps order; one
  `Tag.where(.in(\.id, tagIDs))` read, skipped when empty) and `func
  chosenTags(among tags: [Tag]) -> [Tag]` (the post's tags in `tagIDs`
  order, for the picker).

Filter and routes:

- `app/filters/RequireAdmin.swift` — **new.** `struct RequireAdmin:
  BeforeFilter`: unless `Current.user.value.role == .admin`, set
  `req.flash.alert = "You are not authorized to perform this action."` and
  `throw Abort.redirect(to: Routes.adminRoot.path())`. Doc comment: Rails
  `require_admin`; it reads `Current.user`, so it must sit inside the
  `RequireAuthentication` group (an unset `RequestLocal` read traps).
- `app/config/admin_categories_routes.swift` — **new**, `extension
  Routes`: `adminCategories = Resources(in: admin, param: "slug", index:,
  new:, create:, edit:, update:, destroy:)` on
  `Admin.CategoriesController`, and `adminTags = Resources(in: admin,
  create: Admin.TagsController.create)`.
- `app/config/routes.swift` — in the `RequireAuthentication(),
  LoadAdminLayout()` group, after `adminPages`: `Group(before:
  RequireAdmin()) { adminCategories }` then `adminTags`. Extend the
  comment above the group to say which routes are admin-only.

Controllers:

- `app/controllers/admin/AdminCategoriesController.swift` — **new**
  (`Admin` prefix on the file because `app/controllers/CategoriesController.swift`
  exists; SwiftPM needs unique basenames). `extension Admin { struct
  CategoriesController: Controller }` shaped like
  `MailingListsController`: `index` (one `postCounts` call, then
  `Category.ordered.all`, mapped to rows), `new`, `create`, `edit`,
  `update`, `destroy`, looked up with `Category.find(\.slug, slug, on:)`
  (a miss is the 404). `create`/`update` catch
  `ValidationFailed<Category>` and return `.invalid(render(…))`; success
  redirects to `Routes.adminCategories.path()` with Prose's notice. Also
  `struct AdminCategoryRow: Sendable { category; count }` (a row, not a
  dictionary template parameter, cumulus#362).
- `app/controllers/admin/AdminTagsController.swift` — **new.**
  `Admin.TagsController.create` as in Understanding, declared `-> any
  WriteResponse`; private `TagName: Decodable { name: String? }`,
  `TagChoice: Encodable, Sendable { id: String (hexString); name; slug }`,
  `TagErrors: Encodable, Sendable { errors: [String] }`. Doc comment says
  why it is open to writers.
- `app/controllers/admin/AdminPostsController.swift` — `create` and
  `update` call `post.keepKnownTags(on:)` beside `keepKnownMailingLists`;
  `renderNew`/`renderEdit` pass `tags: try await
  Tag.where().sort(\.name).all(on: req.db)`. Update the type's doc
  comment.

Views:

- `app/views/admin/categories/index.html` — **new.** `@template(rows:
  [AdminCategoryRow])`, `Layouts.Admin(title: "Categories — …")`. Ported
  from `admin/categories/index.html.erb`: header with "New Category",
  mobile cards (name, "`n` posts", slug), desktop table (Name, Slug,
  Posts, Edit) with `data-testid="desktop-category-table"` and
  `data-testid={ "category-count-\(row.category.id)" }` on the count cell
  (the mailing-lists index does the same), and the empty state.
- `app/views/admin/categories/new.html`, `edit.html` — **new.**
  `Layouts.Admin`. `edit` takes `savedSlug` for both form actions and
  holds the delete form (`_method=delete`, token, `data-turbo-confirm="Are
  you sure?"`, button "Delete"), as `mailing_lists/edit.html` does.
- `app/views/components/admin/category_fields.html` — **new.**
  `FormErrors`, then `name`, `slug` (placeholder and help text),
  `description` (textarea, rows 3), `position` (`type="number"`), Cancel
  and the submit button ("Create Category" / "Update Category", Rails'
  default `f.submit` texts, passed in as a prop).
- `app/views/components/admin/tag_select.html` — **new.** `@template(tags:
  [Tag], selected: [Tag], createPath: String)`. Ported line for line from
  `_tag_select.html.erb` with: field name `tagIDs[]`; values
  `tag.id.hexString`; the empty sentinel input removed; `selected` loops
  for hidden inputs and pills (stored order); `tags` loop for options with
  `data-tag-name={ tag.name.lowercased() }`; the three `<template>`
  elements kept as they are. **Probed:** this file compiles (an HTML
  `<template>` element, `class={ a ? "…" : "…" }`, `min-h-[38px]` and
  `Create "<span …></span>"` all pass through). `createPath` is a
  `String` because a `RoutePath` cannot be a component prop.
- `app/views/components/admin/post_settings_fields.html` — add `tags:
  [Tag]` to the header and, between the Category block and the Featured
  checkbox, a "Tags" label and `<AdminTagSelect tags={ tags } selected={
  post.chosenTags(among: tags) } createPath={
  Routes.adminTags.path().description } />`.
- `app/views/admin/posts/new.html`, `edit.html` — add `tags: [Tag]` to
  the header and pass it to `AdminPostSettingsFields`.

JavaScript (`app/javascript`, picked up by the importmap's two `pinAll`s;
no `importmap.swift` entry needed, only its comment at lines 14-15):

- `controllers/tag_select_controller.js` — **new**, copied from Prose.
  One change: in `createTag`, `body: { tag: { name } }` becomes `body: new
  URLSearchParams({ name })`, with a comment naming cumulus ADR 0070
  decision 9. Nothing else changes (the unused `emptyInput` target name
  stays in `static targets`; Stimulus does not require a target to exist).
- `lib/click_outside.js`, `lib/listbox.js` — **new**, copied unchanged.

Docs:

- `README.md` — the Admin section: add categories (admin-only, URL only,
  no sidebar link) and the tag picker; remove "tags" from the "Not here
  yet" sentence near line 227.

Tests (see Test Strategy):

- `Tests/AppTests/Support/AdminCategoriesTestDatabase.swift` — **new.**
- `Tests/AppTests/AdminCategoriesTests.swift`, `AdminTagsTests.swift`,
  `AdminPostsTagsTests.swift` — **new.**
- `Tests/AppTests/AdminPostsTests.swift`, `AdminPostsFormTests.swift`,
  `AdminPostsViewTests.swift`, `AdminPostsAutosaveTests.swift` — edited.

Cumulus (the follow-up PR, after the prose-swift PR merges):

- `docs/plans/issue-444.md` — this plan.
- `docs/issues/m5/README.md` — tick `#444` (line 436).

No sidebar file is touched (`admin_sidebar.html`, `AdminIcon.swift`,
`AdminLayoutTests`): Prose has no link, and #446 is editing that area.

## Order of Operations

0. In the worktree: `git fetch origin && git rebase origin/master`.
   Confirm `../cumulus` is on master at or after `b3a0b40` (`grep -n
   "struct JSONResponse" ../cumulus/Sources/CumulusCore/JSON/JSONResponse.swift`).
   Start the private Mongo and export the URL (Test Strategy). Run `swift
   build --build-tests` once to prove the base is green. If
   `PagesControllerTests` fails only for a missing
   `app/assets/builds/tailwind.css`, that is the fresh-worktree fact, not
   this change.
1. `Category` and `Tag` validations, hooks and inits; `Category+Write.swift`.
   Write the model tests in `AdminCategoriesTests` and `AdminTagsTests`
   (with the new test-database support file). Verify: `swift test --filter
   AdminCategoriesTests`, `--filter AdminTagsTests`, and `--filter
   SeedsTests` (seeds write with `firstOrInsert`, which runs no
   validations; this proves it).
2. `RequireAdmin`, the routes file, `routes.swift`, the categories
   controller and its four templates. Update the route list in
   `AdminPostsTests.onlyThePostsRoutesWrite` (five new lines, in
   registration order; take them from the failure output). Write the
   categories request tests. Verify: `--filter AdminCategoriesTests`,
   `--filter AdminPostsTests`.
3. `Admin.TagsController` and its tests. Verify: `--filter AdminTagsTests`.
4. `Draft.tagIDs`, `apply`, `Post+Tags.swift`, the two `keepKnownTags`
   calls, the picker component, the settings component, the two post
   pages and the controller's `tags:`. In the same step, the test fallout:
   the helper arguments and the round-trip fixtures in
   `AdminPostsFormTests`, the two whole-document pins in
   `AdminPostsViewTests` (regenerate from rendered output, then read the
   new block against `_tag_select.html.erb` line by line), and
   `AdminPostsTests.submitted`. Then the new tests. Verify: `--filter
   AdminPostsFormTests`, `--filter AdminPostsViewTests`, `--filter
   AdminPostsTests` (this runs the ownership, autosave and tags
   extensions too), `--filter PostVersionsTests`, `--filter
   PostNotificationsTests`.
5. The three JavaScript files. Verify: `--filter AppTests` (its "every
   local pin is served" test fetches each new file) and the new importmap
   assertion.
6. Mutant check, by hand, one at a time, restoring each: (a)
   `RequireAdmin` lets everyone through; (b) `adminCategories` moved out
   of the `RequireAdmin` group; (c) `Category.destroy` without the
   `updateAll`; (d) `postCounts` filtered to published posts; (e) the
   suffix loop added to `Category.beforeValidation`; (f) tag create
   without the trim; (g) tag create always inserting (no lookup); (h)
   `apply` not copying `tagIDs`; (i) `keepKnownTags` removed; (j) the
   picker printing `selected` in name order; (k) `adminTags` moved into
   the `RequireAdmin` group. Each must fail at least one new test. One
   that survives means a test is missing.
7. `README.md` and doc comments.
8. The manual check (acceptance criterion): build Tailwind and run the
   app (`cumulus dev`, see prose-swift `CLAUDE.md`), sign in as the seeded
   admin, open a post, open the drawer, type a new tag name and press
   Enter, select an existing tag, remove one with its ×, remove one with
   Backspace, wait for "Saved", reload and confirm the pills and their
   order; then Save with every pill removed and confirm none remain.
   Confirm the pills and the dropdown are styled (the picker's classes
   are new to the built CSS). Record what was done and seen in the PR
   body. If no browser is available to the implementer, say so in the PR
   body and leave the box for the owner; do not tick it unrun.
9. `bin/check` through the gate wrapper with Mongo up (Test Strategy).
   Open the prose-swift PR. Its body states the `bin/check` result, the
   nine decisions from Understanding, the manual check, and that the
   categories admin has no sidebar link.
10. After it merges: a small cumulus PR that adds this plan and ticks
    #444 in `docs/issues/m5/README.md`, after cumulus `bin/check`, with
    `Closes #444` in the body. The commit message says it serves M5.
    Remove the Mongo container (`docker rm -f mongo-444`).

## Test Strategy

Swift Testing only. Request tests run against a real MongoDB through
`AdminBrowser` and a `TestBrowser`, with form-token checks on; each suite
is `.serialized` and gated with `.enabled("MongoDB unreachable
(CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }`, so it
skips cleanly without Mongo. No mocked driver.

**The gate.** A private Mongo for this session:

```
docker run -d --name mongo-444 -p 27034:27017 mongo:8 --wiredTigerCacheSizeGB 0.25
export CUMULUS_TEST_MONGO_URL=mongodb://localhost:27034/prose_swift_test
/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 444-check bin/check
```

`bin/check` is `swift format lint --strict`, `swift build --build-tests`,
`swift test --skip-build`. The URL reaches the tests through the
environment: `SiteTestDatabase.url(named:)` and `TestDatabase.isReachable()`
both read `CUMULUS_TEST_MONGO_URL`, and each suite replaces the database
name with its own. Use the wrapper for every heavy run (at most two at a
time across the parallel sessions). Cumulus's targets build with warnings
as errors; the app's own targets do not, but leave no new warnings.

**Support.** `AdminCategoriesTestDatabase` has two database names,
`prose_swift_admin_categories_test` and `prose_swift_admin_tags_test`
(one per suite: suites run in parallel and each test drops its
collections), and a `withApp(database:)` built like
`AdminPostsTestDatabase.withApp`: `SiteTestDatabase.withApp(database:
dropping: [User, Session, Identity, SiteSetting, Post, Category, Tag])`,
`configureServices`, the in-process `App db prepare` (the unique slug
indexes; throw `SiteTestDatabase.NoDBCommand()` if the command is
missing), and a stored `Fixtures.siteSetting()`. It also holds
`TagPicker.chosen(in html:) -> [String]`: the values of the hidden
`name="tagIDs[]"` inputs, in document order (the shape of
`MailingListFixtures.boxes`). Use `SiteTestDatabase` helpers, not
`ProseImporter.*`. `HTTP.base` stays the `static let` it is.

### `AdminCategoriesTests` (new suite, `prose_swift_admin_categories_test`)

Model, through `create`/`save` on the database:

- a blank name: "Name can't be blank", "Slug can't be blank", "Slug is
  invalid", in that order;
- a duplicate name is "Name has already been taken"; a name differing
  only by case is accepted when its slug differs;
- a blank slug is filled from the name (`"Swift & Vapor"` gives
  `swift-vapor`); when that slug is taken the answer is "Slug has already
  been taken" and no `swift-vapor-1` is made;
- slugs `Bad Slug`, `-a`, `a--b`, `UPPER` are "Slug is invalid"; `a-1` is
  accepted;
- on update, a cleared slug is refilled from the (possibly new) name.

Requests, signed in as an admin:

- **index**: three categories with positions 2, 0, 1 list in position
  order; one has a published and a draft post (count 2), one has a
  scheduled post (1), one has none (0), read from the `category-count-…`
  cells; a post with no category changes nothing. The empty state shows
  "No categories". The page has the admin sidebar (`<aside`), which is
  the `Layouts.Admin` check. The single aggregation is by construction
  (`Category.postCounts` is one `count(groupedBy:)`); the test pins the
  numbers, as `AdminMailingListsTests.index` does, and the doc comment
  says one query.
- **create**: the new page's form (read back with `RenderedForm`, decoded
  as `Category.Draft`, `unsetFields` empty on a filled fixture) posts and
  answers 303 to `/admin/categories`; following it shows "Category
  created."; the stored category has the name, description, position and
  generated slug.
- **create refused**: blank name is 422 with `<li>Name can't be
  blank</li>`, the typed values still in the form, nothing stored; a
  duplicate name and a duplicate slug are 422 with their messages.
- **update**: 303 and "Category updated."; a slug change moves the edit
  page (old slug 404, new slug 200). A refused update is 422 and its form
  and delete form still post to the stored slug.
- **destroy**: the edit page has the delete form with
  `data-turbo-confirm="Are you sure?"`; posting it answers 303 and
  "Category deleted."; the category is gone; a published post and a draft
  that had it now have `categoryID == nil`, a post in another category
  keeps its own, and the cleared posts' `updatedAt` did not move.
- **unknown slug**: `GET /admin/categories/nope/edit`, the PATCH and the
  DELETE are each 404 (`HTTP.notFoundPage`), with a valid token so the
  404 is not the token's 422.
- **writer**: signed in with `role: .writer`, each of the six actions
  (index, new, edit, create, update, destroy; a token from `/admin`
  first) answers 303 to `/admin`; following one shows "You are not
  authorized to perform this action."; the category is unchanged and
  none was created. Paired with the admin doing the same six and being
  let through.
- **signed out**: index and create answer 303 to `/admin/session/new`
  (a user exists, and the token comes from the sign-in page, as
  `AdminPostsTests.signedOutIsRedirected` does it).
- **no token**: create, update and destroy with `AdminBrowser.cookiesOnly`
  headers are 422 and change nothing.

### `AdminTagsTests` (new suite, `prose_swift_admin_tags_test`)

Requests are sent as the script sends them: `POST /admin/tags`,
URL-encoded `name=…`, `browser.jsonHeaders` (cookies, `X-CSRF-Token`,
`Accept: application/json`). Bodies are decoded as JSON, never compared
as bytes (`JSONEncoder` key order is not fixed).

- `name=" Swift "` answers 200, `Content-Type` JSON, and exactly the keys
  `id`, `name`, `slug` with `name == "Swift"`, `slug == "swift"` and `id`
  the stored tag's `hexString`; one tag stored.
- The same name again answers 200 with the same `id`; still one tag.
- A blank name (and a name of spaces) answers 422 JSON whose `errors`
  array starts with "Name can't be blank"; no tag stored.
- `name="swift"` when "Swift" exists answers 422 with `errors ==
  ["Slug has already been taken"]`; still one tag (decision 8).
- Without `X-CSRF-Token` (`cookiesOnly`, a valid name) the answer is 422
  and **no tag is stored**: that, not the status, tells it from the
  blank-name 422.
- Signed out (token from the sign-in page, a user exists) answers 303 to
  `/admin/session/new`; no tag stored.
- A writer's request answers 200 and stores the tag (tag create is not
  behind `RequireAdmin`).
- Model: `Tag`'s rules, the same cases as `Category`'s first four.

### `AdminPostsTagsTests.swift` (new file, `extension AdminPostsTests`)

It shares `AdminPostsTestDatabase` and the serialized suite, as
`AdminPostsOwnershipTests` does. Hand-built field lists include
`visibility` (required since #453).

- Saving with `tagIDs[]` b, a, c (three real tags) stores `[b, a, c]`,
  on create and on update.
- The edit page of a post with `tagIDs == [zeta, alpha]` prints the
  hidden inputs and the pills in that order (`TagPicker.chosen`), and
  the dropdown options in name order; submitting the page unchanged
  stores `[zeta, alpha]` again (decision 1).
- Saving with no `tagIDs[]` on a post that had tags stores `[]`.
- An ObjectID that names no tag is dropped and the real ones kept in
  order; a repeated id is stored once; `tagIDs[]=nonsense` is 400 and
  the post is unchanged.
- A writer saves tags on their own post (`Post.editable(by:)` still
  decides which posts they reach).
- The new page pins the three importmap entries:
  `"controllers/tag_select_controller":`, `"lib/click_outside":`,
  `"lib/listbox":`, and carries `data-tag-select-create-url-value="/admin/tags"`.

### Edits to existing tests, and why none is a regression

- `AdminPostsAutosaveTests.swift` — one new test with the file's own
  `sendJSON`: a JSON `PATCH` of the edit page's fields plus two
  `tagIDs[]` answers 200 and stores them in order; a second JSON `PATCH`
  without `tagIDs[]` stores `[]` (the script sends the form as it is).
- `AdminPostsTests.submitted` — for `form: "post_form"` it now also
  appends one `("tagIDs[]", id)` per hidden input on the page
  (`TagPicker.chosen`), which is what a browser submits. Its
  `[String: String]` cannot hold a repeated name, so the pairs are
  appended after the single-valued fields. The doc comment says so.
- `AdminPostsTests.saveLeavesTagsAlone` — the assertion stays and the
  title becomes "a save from the form keeps the post's tags". It passed
  before because the form had no tag field; it passes now because the
  page prints the post's tags and the helper submits them. That is a
  stronger claim, not a weaker one. Without the helper change it would
  fail, correctly: a form with no pills now clears the tags.
- `AdminPostsTests.onlyThePostsRoutesWrite` — five new lines: `POST
  /admin/categories`, `PATCH`, `PUT` and `DELETE
  /admin/categories/:slug`, `POST /admin/tags`. The list is an exact pin
  of every write route; new routes belong in it.
- `AdminPostsFormTests` — `newPage`/`editPage` take `tags:`; the two
  round-trip tests give the fixture one tag and pass it, so `tagIDs` is
  on the form and `unsetFields` stays empty (the comment there already
  explains this for the mailing list); `everySettingsControlNamesThePostForm`
  gains `"tagIDs[]"`. New: the search input has no `name` and no `form`
  attribute (it is never submitted, and Enter in it cannot submit the
  form); a page with no tags chosen has no `tagIDs[]` input at all (no
  sentinel); a tag named `<b>&"` is escaped in the pill, the option and
  `data-tag-name`.
- `AdminPostsViewTests` — `newPage()` and `editPage()` pass `tags: []`;
  the "new page" and "edit page" whole-document pins gain the picker
  block (empty hidden-input and pill containers, the search input, the
  dropdown with only the create option, the three templates).
  Regenerated from rendered output and read against the ERB before
  pinning, as the suite's header requires. The index and empty-state
  pins do not move.
- `ModelDeclarationTests`, `SeedsTests`, `AdminLayoutTests`: unchanged.
  If one fails, something outside the plan moved.

No golden files change: no template-compiler behaviour changes. No
generator changes.

## Non-Goals

- **No sidebar link**, no `AdminIcon` case, no edit to
  `admin_sidebar.html` or `AdminLayoutTests`. Prose has none, and #446 is
  working there.
- **No tags admin** (index, rename, delete) and no tag `destroy` that
  pulls ids from posts. Prose has none.
- **No drag reordering** of categories; `position` is a number field.
- **No `custom_select` restyle** of the category or visibility selects,
  and no port of `custom_select_controller.js`, even though `lib/listbox`
  arrives here and that controller would use it.
- **No REST API `tags#create`** (#463) and no JSON body on this endpoint;
  the body is URL-encoded.
- **No unique index on `name`** for `Category` or `Tag`, and no
  case-insensitive name rule. Prose has neither; adding one changes what
  `db prepare` does to real data.
- **No transliteration fix** for `parameterized` (cumulus #254 owns
  `Café` → `caf`).
- **No `RequireAdmin` on any other route.** Settings, navigation and the
  rest get it in their own issues (#446, #447, …).
- **No change to `autosave_controller.js`**, `lib/request.js`, the
  editor layout or the drawer.
- **No new cumulus API.** In particular no `RenderedForm` accessor for
  repeated names; the test helper reads the inputs itself, as
  `MailingListFixtures` does. If that helper feels wrong, file a cumulus
  issue; do not add framework code from this branch.
- **No shared `Sluggable` protocol** across `Post`, `Page`,
  `MailingList`, `Category` and `Tag`. Five copies of a six-line hook is
  a refactor for its own issue.
- **No featured image field** (#450) and no AI tab (#466).

## Risks

- **Parallel sessions.** #446 will also add `RequireAdmin` and lines in
  `routes.swift` and `onlyThePostsRoutesWrite`. Whoever merges second
  rebases: keep one `app/filters/RequireAdmin.swift` (the two should be
  the same eight lines; this plan's text and redirect are Prose's), keep
  both sides' route lines, and put both resources in one
  `Group(before: RequireAdmin())`. Fetch `origin/master` again before
  opening the PR; the base moved twice while this was planned.
- **The whole-document pins** are about 100 new lines across two tests.
  A pin regenerated without being read proves nothing; step 4 says to
  read it.
- **`saveLeavesTagsAlone` and every other test that updates a post
  through `submitted`** now depend on the helper carrying the tags. A
  test elsewhere that builds post fields by hand (`PostNotificationsTests.fields`,
  the ownership suite's `patchFields`) sends no tags and so clears them;
  none of those posts has tags today, so nothing fails, but a future
  test might be surprised.
- **Swift 6.2 on Linux** has hung compiling a `some`-returning action of
  a file-private type passed to an `any` route parameter. The new
  controllers follow the existing shape (internal types, `some
  AsyncResponseEncodable` for pages, `FormOutcome` or `any WriteResponse`
  for writes), which builds today. Keep the JSON body types internal or
  private-nested exactly as `PostsController.SavedPost` is; if a
  container build is run and stalls, that is the cause.
- **Case-sensitive file names on Linux**: the JavaScript imports are
  `lib/click_outside` and `lib/listbox`; name the files exactly so.
- **Tailwind.** The picker's classes are new to the app. Tailwind v4
  scans the templates and the JavaScript, so the next CSS build has
  them, but `app/assets/builds/tailwind.css` is git-ignored and no test
  sees styling. Only the manual check does.
- **No browser test exists** for the picker's JavaScript. The request
  tests send what the script sends; the script itself is covered by
  being a one-line change from Prose's and by the manual check.
- **Two concurrent creates of one new tag name** race past the lookup;
  the unique slug index refuses the second, which Cumulus reports as
  `ValidationFailed` (ADR 0026 §6), so it answers 422 and the picker fails
  silently, as Prose's does. Not worth a test.
- **Existing data.** Imported or seeded categories and tags were
  inserted without validations. One with a slug the format refuses could
  not be saved from the new edit form until its slug is fixed there;
  the form shows the message. Seeds are clean (`SeedsTests` in step 1).

## Complexity Assessment

medium — the label is right. It is about 20 new files and 10 edited ones,
but every part has a precedent in the repo to copy (`MailingListsController`
and its views for the CRUD, `keepKnownMailingLists` for the ids,
`AdminPostsOwnershipTests` for writer tests, ADR 0070's printed action for
the JSON), no framework change, no new API and no data migration. The
size is in the tests and the two whole-document pins.

It **is** auth- and security-adjacent, and should be built and reviewed
as such: it adds the app's first role filter (`RequireAdmin`, which later
issues reuse for settings and navigation, so a mistake here spreads), its
placement in the route tree decides who reaches six actions, and it adds
a state-changing JSON endpoint whose protection is the form token in a
header plus the session. The picker also prints user-entered tag names
into HTML and attributes. The mutants in step 6 (a), (b) and (k), the
no-token and signed-out tests, and the escaping test are the parts a
reviewer should read first.
