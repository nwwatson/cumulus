# Issue #446: Port: navigation items — header, footer and social links, with their admin (move and reorder)

Planned 2026-12-16 against cumulus `47b4ea8` (master; framework sources
unchanged since `b3a0b40`, which has #439), prose-swift `f46546b`
(origin/master, includes #456; branch `issue-446-navigation`) and
prose-rails `c176ff7`. Everything below was read from those trees. One
thing was run: the template shapes in "Probed" were compiled with a
`cumulus-template-compiler` binary. Nothing else was built; claims that
need a build are marked **unprobed**.

## Understanding

Replace prose-swift's pre-September menu (a hard-coded "Home" plus every
live page with `showInNavigation`) with Prose's `navigation_items`: a
model with three locations (`header`, `footer`, `social`), the public
header and footer that render them, and the admin at `/admin/navigation`
that adds, edits, deletes, moves and drag-reorders them, for admins only.
The two page fields and `Page.navigation` go away.

**Where the code goes.** All Swift, templates, JavaScript and tests land
in **prose-swift**, worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-446` (branch
`issue-446-navigation`). It consumes Cumulus through `../cumulus`
(`/Users/nwwatson/Projects/full-stack-vapor/cumulus`, master), read-only
for this issue. The cumulus side of this issue is the ledger tick and this
file, from the cumulus worktree.

**The issue's closing section wins.** Reorder answers
`JSONResponse<Never>.noContent` (204), not a `json:` twin with 200 `{}`.
The acceptance line "answers 200" is read as "answers 204" (ADR 0070
decision 9, row 19).

### What was checked (the seven questions)

1. **`RequireAdmin` does not exist** in prose-swift at `f46546b`
   (`grep -rn RequireAdmin app Tests` is empty; #456 added none). This
   issue adds it as `app/filters/RequireAdmin.swift`. The parallel #444
   plan adds the same type at the same path, so its text is fixed below
   (step 2) for both sides to write identically; whichever PR merges
   second keeps the one file.
2. **All three route shapes fit the framework as it is.**
   - `Resources(in: admin, index:, create:, edit:, update:, destroy:)` on
     `Admin.NavigationController`: the segment is the controller's name
     minus `Controller`, snake-cased (`Resources.swift` `segment`), so the
     path is `/admin/navigation`. `P` is `ObjectID` (as
     `/admin/api_tokens/:id` already is).
   - `Member(of: adminNavigation, post: "move", …)`: `Member.init` takes a
     `Resources<Parent, P>` and an action
     `(Request, P) async throws -> any WriteResponse`. POST only, which
     is what the issue asks for.
   - `Resource("navigation_order", in: admin, update: …)`: with only
     `update`, `Resource.collect` registers `PATCH` and `PUT
     /admin/navigation_order` (listed) and an unlisted `_method` POST. The
     action returns `JSONResponse<Never>`, which is a `WriteResponse`
     (`JSON/JSONResponse.swift`), and `.noContent` is a 204 with no body
     and no `Content-Type`.
   - The body is `URLSearchParams` (`location=…&ids[]=…`) read with
     `req.form`; a `[String]` field decodes from `ids[]` and an absent one
     is `[]` (`Tests/CumulusCoreTests/FormDecodingTests.swift`, the `tags`
     field and its comment). The form token arrives in the `X-CSRF-Token`
     header that `app/javascript/lib/request.js` already sends.
3. **Page fields.** Every reference is listed under Files to Touch. **The
   importer is gone** from prose-swift origin/master (#476 landed;
   `grep -rIl -i "importer\|ProseImporter\|ImportDatabase"` is empty), so
   the acceptance line about the importer's page fields is already met and
   nothing is planned for it.
4. **Test helpers** are the post-#476 names: `SiteTestDatabase.contentModels`,
   `.counts(on:)`, `.drop(_:on:)`, `.NoDBCommand()`. `HTTP.base` is a
   `static let` computed once per process; this plan does not touch
   `Support/HTTP.swift`.
5. **Overlap with #444** is under Risks, with the shared files named.
6. **"Manage navigation" link.** The marker comment is in
   `app/views/components/admin/page_settings_fields.html` (the page
   editor's settings panel), not in the pages index, and that is where
   Prose has the link (`admin/pages/_settings_fields.html.erb:22-27`,
   admins only). The plan puts it there. The pages index gets no link:
   Prose's has none. **Flagged**: the carried-over comment says "pages
   admin index".
7. **Manual checks** are step 12.

### Prose behaviour planned against (read from the Rails files)

- `navigation_item.rb`: `label` and `url` stripped before validation;
  `label` present, at most 50; `url` present, at most 2048; the URL rule
  (skipped when the URL is blank, so a blank URL has one error):
  - header and footer: `INTERNAL_PATH` `\A/(?!/)\S*\z`, or
    `\A#{URI::DEFAULT_PARSER.make_regexp(%w[http https])}\z`, or `MAILTO`
    `\Amailto:[^\s@]+@[^\s@]+\z` (case-insensitive); else
    "must be a path starting with / (e.g. /about), an http(s) URL, or a mailto: link";
  - social: only the http(s) form; else
    "must be a full http(s) URL for social links".
  `\A…\z` are whole-string anchors: `"https://example.com\njavascript:alert(1)"`
  is refused (Prose tests it).
- `append_to_location` runs before save when the record is new **or its
  location changed**: `position = (max position in that location || -1) + 1`.
- `ordered` is `(position, id)`.
- `reposition!(location, ids)`: load the location's items; keep the given
  ids that belong to it, in the given order; append the location's other
  ids (in load order); write `position = index` where it differs.
- `move(direction)`: the location's ordered ids; `"up"` swaps with the
  previous one, **anything else** swaps with the next; out of range does
  nothing; then `reposition!`.
- `external?`: the URL starts with `http:`, `https:` or `mailto:`
  (case-insensitive).
- `social_platform`: host lower-cased, a leading `www.` dropped; the first
  platform one of whose hosts equals the host or is a suffix after a `.`;
  else `rss` when the path matches `/(feed|rss)(\.xml)?\z` (case-insensitive);
  else `mastodon` when the path matches `\A/@[\w.]+\z`; else `website`; a
  URL that does not parse is `website`. Hosts: x (`x.com`, `twitter.com`),
  github, linkedin, bluesky (`bsky.app`), youtube (`youtube.com`,
  `youtu.be`), instagram, facebook, threads (`threads.net`,
  `threads.com`), mastodon (`mastodon.social`, `mastodon.online`,
  `fosstodon.org`, `hachyderm.io`).
- `_header_nav.html.erb`: no `<nav>` when there are no header items;
  `<nav class="masthead__nav" aria-label="Primary">`; each link has
  `aria-current="page"` when `!item.external? && current_page?(item.url)`.
  There is no hard-coded "Home" any more.
- `current_page?` (Rails): false unless the request is GET or HEAD; both
  sides percent-decoded; the request side is the path, or path plus query
  **only when the item's URL contains `?`**; one trailing `/` removed from
  each side when it starts with `/` and is not `/`; then string equality.
  So `/#top` is never current (the fragment stays in the item's URL).
- `_footer.html.erb`: `<nav class="site-footer__nav" aria-label="Footer">`
  with `site-footer__link` links when there are footer items; `<ul
  class="site-footer__social" aria-label="Social links">` with one `<li>`
  per social item, the link carrying `title` = label, the icon
  (`<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"
  focusable="false" class="site-footer__social-icon">`) and
  `<span class="sr-only">label</span>`; then the copyright line.
- `navigation_link`: `target="_blank" rel="noopener noreferrer"` when
  `open_in_new_tab`.
- `Admin::NavigationItemsController`: `require_admin` (a non-admin is
  redirected to the admin root with the alert "You are not authorized to
  perform this action."); index; create (redirect to
  `/admin/navigation#<location>` with "Link added.", or index re-rendered
  422 with the failed record in its own section's add form); edit; update
  ("Link updated.", or edit 422); destroy ("Link removed."); move
  (redirect to `#<location>`, no notice); reorder (204; 422 with an empty
  body for an unknown location; 400 when `location` is missing).
- Views, classes and strings: `app/views/admin/navigation_items/*.erb` and
  `config/locales/en.yml` `admin.navigation_items` (line 621 on),
  `flash.admin.navigation_items` (line 1115 on), `layouts.admin.navigation`.
- Sidebar: "Navigation", icon `bars-3`, in System, admins only, after
  Settings and before Passkeys (`layouts/_admin_sidebar_content.html.erb:65`).
- `db/seeds.rb:121-130`: Home `/`, the About page and the Contact page in
  the header, "RSS" `/feed.xml` in the footer, "GitHub"
  `https://github.com/nwwatson/prose` in social, opening in a new tab.

### Deliberate differences from Prose

- **No cache** (ADR 0068): `LoadSiteContext` reads all items once per
  public request.
- **`move` is a POST member**, not PATCH; **reorder is `PATCH
  /admin/navigation_order`**, not `PATCH /admin/navigation/reorder` (the
  issue's shape; see Open questions).
- **The reorder body is URL-encoded**, not JSON (ADR 0070 decision 9: a
  flat body stays `req.form`).
- **`reposition` is not one transaction**: one `updateAll` per item whose
  position differs. A concurrent reorder can interleave; the next reorder
  repairs it (issue text).
- **An unknown `location` on create or update is a 400**, not Prose's
  validation error: the Draft's field is the `Location` enum, and a value
  that does not decode is `FormError.invalid` before the model exists.
  Prose's own answer for that case shows no error anywhere (it files the
  record under a `nil` section). Only a hand-made request can send it.
  "Rejects unknown locations" is therefore a type, with no validation rule
  and no message.
- **A reorder refused for an unknown location is a thrown
  `Abort(.unprocessableEntity)`**: status 422, with the app's `422.html`
  as the body where Prose sends none. `sortable_controller.js` reads only
  `response.ok`.
- **Ids are `ObjectID`s.** `(position, id)` ties break by `_id`, which
  orders by creation second as Prose's integer id orders by creation. Ids
  in a reorder that are not 24-character hex are ignored, as Prose's
  `to_i` leaves them matching nothing.

## Milestone

M5 (epic #22), track B, admin parity. The Prose need: Prose's layout
reads `NavigationItem.for_location` three times on every public page and
its admin has a Navigation screen; the port's header is still the model
Prose dropped in its 2026-09-18 migration, and its footer has no links.

## ADR Coverage

**No new app-developer-facing framework API.** Everything used is
accepted and built:

- ADR 0010 (routes DSL, `BeforeFilter`, `RequestLocal`), ADR 0027
  (`FormOutcome`, Drafts, `_method`), ADR 0057 (`Member`), ADR 0063
  (`RoutePath.anchor`), ADR 0070 decisions 1, 2 and 9 with ADR 0081
  (`JSONResponse.noContent`, `any WriteResponse`, URL-encoded browser
  bodies), ADR 0026/0030/0046 (hooks, validations, `updateAll`), ADR 0025
  (seeds), ADR 0068 (no cache store).

No `/design-api` stop is needed.

## Framework Gaps

**None.** No workaround is planned in prose-swift.

One documentation fault, not a blocker and not part of this issue: the
doc comment on `Request.form` (`Sources/CumulusCore/Forms/Request+Form.swift`)
still says "The Draft must be flat: … no arrays", while
`FormDecodingTests` pins `tags[]=a&tags[]=c` decoding into `[String]` and
ADR 0070 decision 9 relies on it. Worth a one-line cumulus chore issue;
the implementer files it and moves on.

## Files to Touch

All paths are in `prose-swift-446` unless they start with `cumulus:`.

**New: model and helpers**

- `app/models/NavigationItem.swift` — the `@Model("navigation_items")`
  struct, `Location`, the index, `ordered`, the validations and the
  `beforeValidation`/`beforeSave` hooks.
- `app/models/NavigationItem+Ordering.swift` — `reposition(_:ids:on:)` and
  `move(_:on:)`.
- `app/models/NavigationItem+SocialPlatform.swift` — `SocialPlatform` (11
  cases), `socialPlatform`, and each platform's icon as `SafeHTML` (the
  `<path>` literals of `navigation_helper.rb` `SOCIAL_ICONS`).
- `app/models/NavigationItem+Draft.swift` — `Draft` (`label`, `url`,
  `location`, `openInNewTab`) and `apply(_:)`.
- `app/models/NavigationItem+View.swift` — `isExternal`, and `Location`'s
  admin strings (`title`, `description`, `labelPlaceholder`,
  `urlPlaceholder`).
- `app/helpers/SiteNavigation.swift` — `struct SiteNavigation { header,
  footer, social: [NavigationItem] }`, `static let empty`,
  `static func load(on:)` (one `NavigationItem.ordered.all`, split by
  location with `filter`, which keeps the order).
- `app/helpers/RequestedPage.swift` — `struct RequestedPage` (the
  request's method-gated path and full path) with
  `isCurrent(_ item: NavigationItem) -> Bool`, Rails `current_page?`.
- `app/helpers/AdminNavigationSection.swift` — what one section of the
  admin index shows: `location`, `items`, the add form's `draft` values
  and `errors: [String]`.

**New: admin**

- `app/filters/RequireAdmin.swift` — the `RequireAdmin` filter (shared
  with #444, same path and type name; see Risks).
- `app/config/admin_navigation_routes.swift` — `adminNavigation`,
  `moveAdminNavigationItem`, `adminNavigationOrder` as `extension Routes`.
- `app/controllers/admin/NavigationController.swift` —
  `Admin.NavigationController`: `index`, `create`, `edit`, `update`,
  `destroy`, `move`.
- `app/controllers/admin/NavigationOrderController.swift` —
  `Admin.NavigationOrderController.update`, the reorder.
- `app/views/admin/navigation/index.html`, `edit.html` — the two pages.
- `app/views/components/admin/navigation_section.html` — one section: the
  heading, the sortable list or "No links yet.", the inline add form with
  its error block.
- `app/views/components/admin/navigation_item_row.html` — one `<li>`:
  drag handle, social icon, label, URL, the two move forms, Edit, Delete.
- `app/views/components/admin/navigation_item_fields.html` — the edit
  form's fields (label, URL with help, location select, checkbox, Cancel
  and Save).
- `app/javascript/controllers/sortable_controller.js` — Prose's file with
  the body changed to `URLSearchParams`.

**Changed: app**

- `app/config/routes.swift` — a `Group(before: RequireAdmin())` with the
  three routes, inside the signed-in admin group, after `adminApiTokens`.
- `app/config/configure.swift` — `NavigationItem.self` appended to
  `app.cumulus.models`.
- `app/models/Current.swift` — `navigation` becomes
  `RequestLocal<SiteNavigation>`; add `requested =
  RequestLocal<RequestedPage>()`; doc comments.
- `app/filters/LoadSiteContext.swift` — sets `Current.navigation` from
  `SiteNavigation.load` and `Current.requested`; doc comment.
- `app/filters/LoadAdminSite.swift` — doc comment only (it mentions what
  the public filter loads).
- `app/models/Page.swift` — remove `showInNavigation`, `position`,
  `navigation`; the doc comment's `navigable.rb` mention.
- `app/models/Page+Write.swift` — `init(authorID:)` drops the two
  arguments.
- `app/models/Page+Draft.swift` — two doc comments name the removed
  fields.
- `app/views/layouts/public.html` — pass the header items and
  `Current.requested` to `Masthead`, footer and social items to
  `SiteFooter`.
- `app/views/components/masthead.html` — props `(site:, navigation:
  [NavigationItem], page: RequestedPage)`; the `<nav>` as Prose's
  `_header_nav`.
- `app/views/components/site_footer.html` — props `(name:, year:, links:,
  social:)`; Prose's `_footer`.
- `app/assets/tailwind/components/_site-footer.css` — replace with
  Prose's file (five new classes, `space-y-4` on `__inner`).
- `app/assets/tailwind/components/_masthead.css` — `.masthead__nav`
  becomes `mt-3 flex flex-wrap justify-center gap-x-6 gap-y-2 text-sm`,
  add `.masthead__nav-link[aria-current="page"] { @apply text-charcoal; }`
  and the header comment's line. **Not** `.masthead__actions` or
  `.masthead__action-link` (reading list, #472).
- `app/helpers/AdminIcon.swift` — `case bars3` (Rails `ICONS["bars-3"]`:
  `<path stroke-linecap="round" stroke-linejoin="round" d="M3.75 6.75h16.5M3.75 12h16.5m-16.5 5.25h16.5" />`),
  placed before `case key`, not at the end (parallel sessions append).
- `app/views/components/admin_sidebar.html` — in System, before "API
  Tokens": `@if Current.user.value.role == .admin { <AdminNavLink
  label="Navigation" … icon={ .bars3 } /> }`.
- `app/views/components/admin/page_settings_fields.html` — replace the
  `TODO(cumulus#446)` comment with the admin-only "Manage navigation →"
  link inside the note's `<p>`.
- `app/seeds/DevData.swift` — `page(…)` loses `showInNavigation` and
  `position`; add the four navigation items (step 9).
- `README.md` — the Seeds paragraph and its `seeded:` line, the pages
  note "Whether a page is in the site menu is not set here yet", and a
  short "Navigation" entry in the admin section (who may use it, the
  differences listed above).
- `bin/demo-m1` — `EXPECTED` gains `, navigation_items 4`.

**Changed: tests**

- `Tests/AppTests/Support/SiteTestDatabase.swift` — `NavigationItem.self`
  appended to `contentModels` ("seven", doc comment). Every suite that
  drops `contentModels` then starts with an empty `navigation_items`, and
  the "a public read writes nothing" tests (`counts(on:)` before and
  after) cover the new collection too.
- `Tests/AppTests/Support/Fixtures.swift` — `page(…)` loses
  `showInNavigation` and `position`; add `navigationItem(label:url:
  location:position:openInNewTab:)`.
- `Tests/AppTests/Support/AdminNavigationTestDatabase.swift` — new,
  database `prose_swift_admin_nav_test`, the `AdminPagesTestDatabase`
  shape (drop, `configureServices`, in-process `App db prepare` with
  `SiteTestDatabase.NoDBCommand()`, insert the site).
- `Tests/AppTests/NavigationItemTests.swift`,
  `Tests/AppTests/SocialPlatformTests.swift`,
  `Tests/AppTests/RequestedPageTests.swift`,
  `Tests/AppTests/AdminNavigationTests.swift`,
  `Tests/AppTests/PublicNavigationTests.swift` — new (Test Strategy).
- `Tests/AppTests/LayoutTests.swift` — `render` takes a `SiteNavigation`
  and a `RequestedPage`; the whole-document pin's header and footer lines
  are regenerated.
- `Tests/AppTests/PostsViewTests.swift` — its scope sets
  `Current.navigation.value = .empty` and `Current.requested`; the
  whole-document pin loses the `<nav>` block (lines 320-321 today) and
  the footer lines are regenerated.
- `Tests/AppTests/FeedTests.swift` — two scopes (lines 101, 194) set
  `.empty` and `Current.requested`.
- `Tests/AppTests/ComponentTests.swift` — the `SiteFooter` and three
  `Masthead` tests take the new props; "lists Home then the navigation
  pages" becomes "lists the header items in array order".
- `Tests/AppTests/AppTests.swift` — `getRootRendersThePublicLayout`
  inserts a header `NavigationItem` with a unique URL instead of a
  navigation page and expects its link; the importmap key list gains
  `"controllers/sortable_controller"`.
- `Tests/AppTests/ModelDeclarationTests.swift` — delete
  `navigationSortsByPositionThenTitle`; add `ordered` sorts by
  `position` then `_id`.
- `Tests/AppTests/SeedsTests.swift` — both `seeded:` strings gain
  `, navigation_items 4`; line 262 (`showInNavigation == true`) goes; a
  new test for the seeded items; `NavigationItem.self` reaches the drop
  list through `contentModels`.
- `Tests/AppTests/AdminPagesTests.swift` — line 103
  (`stored.showInNavigation == false`) goes; `formSendsOnlyDraftFields`
  drops `showInNavigation`/`position` from the fixture, the name list and
  the two `stored.` checks (it keeps `publishedAt`); `navigationNote`
  expects the link for an admin and its absence for a writer.
- `Tests/AppTests/AdminLayoutTests.swift` — both whole-sidebar pins and
  `sidebarLinksOnlyWhatIsPorted`'s href list gain `/admin/navigation`
  before `/admin/api_tokens`; its doc comment; a new writer case.
- `Tests/AppTests/AdminPostsViewTests.swift` — its two whole-sidebar pins
  gain the same line.
- `Tests/AppTests/AdminPostsTests.swift` — `onlyThePostsRoutesWrite`
  gains, after the two `api_tokens` rows: `"POST /admin/navigation"`,
  `"PATCH /admin/navigation/:id"`, `"PUT /admin/navigation/:id"`,
  `"DELETE /admin/navigation/:id"`, `"POST /admin/navigation/:id/move"`,
  `"PATCH /admin/navigation_order"`, `"PUT /admin/navigation_order"`.
  Copy the exact rows from the failure output: the order is registration
  order.

**cumulus**

- `cumulus:docs/issues/m5/README.md` — tick `#446
  (19-port-navigation-items)` with the prose-swift PR number, in the
  cumulus PR that closes the issue.
- `cumulus:docs/plans/issue-446.md` — this file.

## Order of Operations

0. **Setup.** In `prose-swift-446`: confirm the branch, and that
   `git -C ../cumulus log --oneline -1` is `b3a0b40` or later (do not move
   the shared checkout). Start a private Mongo:
   `docker run -d --name mongo-446 -p 27046:27017 mongo:8 --wiredTigerCacheSizeGB 0.25`.
   A fresh worktree has no `app/assets/builds/tailwind.css` (git-ignored);
   `PagesControllerTests` and `AppTests` fail without it, so copy it from
   a sibling worktree that has built one, or build it, before judging a
   test run. Record the baseline: run the gate once before any edit.

1. **Model.** `NavigationItem.swift`:

   ```swift
   @Model("navigation_items")
   struct NavigationItem: Equatable {
       var id: ObjectID
       var label: String
       var url: String
       var location: Location
       var position: Int = 0
       var openInNewTab: Bool = false
       var createdAt: Date
       var updatedAt: Date

       enum Location: String, Codable, Sendable, CaseIterable { case header, footer, social }

       static var indexes: [Index<NavigationItem>] { [Index(\.location, \.position)] }
       static var ordered: Query<NavigationItem> { NavigationItem.where().sort(\.position).sort(\.id) }
   }
   ```

   plus `init(label:url:location:openInNewTab:)` for new items.
   - `beforeValidation`: trim `label` and `url`
     (`.whitespacesAndNewlines`).
   - `validations`, in Prose's order: `.presence(\.label)`,
     `.length(\.label, max: 50)`, `.presence(\.url)`,
     `.length(\.url, max: 2048)`, `.custom` for the URL rule (returns when
     the URL is blank). Messages are Prose's two strings verbatim, added
     with `errors.add(\.url, …)`; the full message starts "Url " as Rails'
     does (`ValidationErrors.humanized`).
   - The three patterns are computed statics (`Regex` is not `Sendable`)
     and are matched with `wholeMatch`, so a newline inside the value
     fails. `internalPath` is `/(?!/)\S*` after a leading `/`. For the
     http(s) form, port what `URI::DEFAULT_PARSER.make_regexp(%w[http
     https])` accepts as far as Prose's tests go: scheme `http` or `https`
     in any case, `://`, a non-empty host, no whitespace anywhere. State
     the exact rule in the doc comment and pin it with the table in Test
     Strategy; do not transliterate Ruby's 60-line RFC 2396 pattern.
   - `beforeSave(_ write:)`: when `write.operation == .create`, or the
     stored document's `location` differs from `self.location` (one read
     by id on `write.db`), set `position` to one more than the highest
     position in the location
     (`NavigationItem.where(\.location == location).sort(\.position, .descending).first`),
     or 0 when there is none.
   - `position` is **not** in `readonlyFields`: `save` must be able to
     write the appended position when the location changes (Risks).

   `NavigationItem+Ordering.swift`:

   ```swift
   /// Rails `NavigationItem.reposition!(location, ids)`.
   static func reposition(_ location: Location, ids: [ObjectID], on db: Database) async throws
   /// Rails `move(direction)`: `up` true swaps with the previous item.
   func move(up: Bool, on db: Database) async throws
   ```

   `reposition` loads `ordered.where(\.location == location)`, builds the
   id order as Prose does (given ids that belong, first occurrence only,
   then the rest in loaded order) and, for each item whose position
   differs from its index, runs
   `NavigationItem.where(\.id == id, \.location == location).updateAll(.set(\.position, to: index), .set(\.updatedAt, to: now), on: db)`.
   `move` computes the swapped id list and calls `reposition`.
   Never sort `ObjectID`s in Swift (its `<` is not the server's order):
   every order here comes from the query.

   Verify: `NavigationItemTests` (written in this step).

2. **`RequireAdmin`** in the new file `app/filters/RequireAdmin.swift`
   (the path and type name #444's plan uses), exactly:

   ```swift
   import CumulusCore
   import Vapor

   /// Lets a request through only when the signed-in user is an admin;
   /// anyone else is redirected to the admin root with an alert. It reads
   /// `Current.user`, so it runs after ``RequireAuthentication`` in the
   /// same or an outer `Group`. Rails analogue: `before_action
   /// :require_admin` (`concerns/authorization.rb`).
   struct RequireAdmin: BeforeFilter {
       func before(_ req: Request) async throws {
           guard Current.user.value.role == .admin else {
               req.flash.alert = "You are not authorized to perform this action."
               throw Abort.redirect(to: Routes.adminRoot.path())
           }
       }
   }
   ```

   (`RequireIdentity` in `app/filters/ResumeIdentity.swift` is the
   flash-then-redirect precedent.) If #444 has merged first, the file is
   already there: keep theirs, skip this step, and check only that a
   non-admin gets the redirect to the admin root with this alert
   (`writersAreRefusedEverywhere` pins it). If this PR merges first, #444
   drops its copy on rebase. Never two `RequireAdmin` types.

3. **Social platform.** `SocialPlatform: String, CaseIterable` with the
   eleven cases, `var icon: SafeHTML` (literals copied from
   `navigation_helper.rb`; trusted, compile-time, no request data, as
   `AdminIcon.path` is documented), and `NavigationItem.socialPlatform`
   parsed with `URLComponents(string:)` (`nil` is `website`; memory of
   #454: strict `URLComponents` refuses what Ruby's `URI.parse` refuses,
   such as a space in the host). Verify: `SocialPlatformTests`.

4. **`RequestedPage`, `SiteNavigation`, `Current`, `LoadSiteContext`.**
   `RequestedPage(method:path:query:)` stores `path` and `fullPath`
   (path, plus `?query` when the query is non-empty), both `""` unless the
   method is GET or HEAD; `isCurrent(_:)` implements the rule in
   Understanding. `LoadSiteContext` sets
   `Current.navigation.value = try await SiteNavigation.load(on: req.db)`
   and `Current.requested.value = RequestedPage(method: req.method, path:
   req.url.path, query: req.url.query)`. Verify: `RequestedPageTests`;
   the app does not build until step 5 and step 6 are done.

5. **Remove the page fields.** `Page.swift`, `Page+Write.swift`,
   `Page+Draft.swift` comments, `DevData.page`, `Fixtures.page`, and the
   test lines listed under Files to Touch. Then
   `grep -rn "showInNavigation\|Page\.navigation\|show_in_navigation" app Tests README.md`
   must print nothing (and `\.position` only for `Category`,
   `NavigationItem`, `Schema.ListItem` and CSS). Stored pages keep the two
   keys until their next `save`, which replaces the document without them;
   no backfill.

6. **Public templates and CSS.** `masthead.html`:

   ```html
   @if !navigation.isEmpty {
     <nav class="masthead__nav" aria-label="Primary">
       @for item in navigation {
         <a href={ item.url } class="masthead__nav-link" @if item.openInNewTab {target="_blank" rel="noopener noreferrer" }@if page.isCurrent(item) {aria-current="page" }>{ item.label }</a>
       }
     </nav>
   }
   ```

   `site_footer.html` as Prose's `_footer` (shape in Understanding), the
   icon written as
   `<svg class="site-footer__social-icon" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false">{ item.socialPlatform.icon }</svg>`.
   `public.html` passes `Current.navigation.value.header`,
   `Current.requested.value`, `.footer` and `.social`. Port the CSS.
   Update `LayoutTests`, `PostsViewTests`, `FeedTests`, `ComponentTests`
   and `AppTests`: regenerate the whole-document pins from rendered
   output (component calls and `@if` blocks add blank lines), then read
   the new lines against the two Rails partials before pinning.
   Verify: those suites plus `PublicNavigationTests`.

7. **Admin routes and controllers.**

   ```swift
   extension Routes {
       static let adminNavigation = Resources(
           in: admin,
           index: Admin.NavigationController.index,
           create: Admin.NavigationController.create,
           edit: Admin.NavigationController.edit,
           update: Admin.NavigationController.update,
           destroy: Admin.NavigationController.destroy)
       static let moveAdminNavigationItem = Member(
           of: adminNavigation, post: "move", Admin.NavigationController.move)
       static let adminNavigationOrder = Resource(
           "navigation_order", in: admin, update: Admin.NavigationOrderController.update)
   }
   ```

   In `Routes.body`, inside `Group(before: RequireAuthentication(),
   LoadAdminLayout())`, after `adminApiTokens`:

   ```swift
   // Rails `before_action :require_admin` (cumulus#446).
   Group(before: RequireAdmin()) {
       adminNavigation
       moveAdminNavigationItem
       adminNavigationOrder
   }
   ```

   Actions (member actions take `id: ObjectID`; a missing item is
   `NavigationItem.find(\.id, id, on:)`'s 404):
   - `index`: `render(AdminNavigationIndex(sections: …))`, one
     `AdminNavigationSection` per `Location.allCases`, blank drafts.
   - `create`: `var item = NavigationItem(…)` from `req.form(Draft.self)`;
     `create(on:)`; on `ValidationFailed<NavigationItem>` return
     `.invalid(render(AdminNavigationIndex(sections: …)))` with the typed
     values and `failed.errors.fullMessages` in the item's section only;
     else `.redirect(to: Routes.adminNavigation.path().anchor(item.location.rawValue), notice: "Link added.")`.
   - `edit`: `render(AdminNavigationEdit(item:, savedLocation:, errors: []))`.
   - `update`: load, remember the stored location, `apply`, `save`; on
     failure `.invalid(render(AdminNavigationEdit(… savedLocation: stored …)))`;
     else redirect to the item's (new) location's anchor, "Link updated.".
   - `destroy`: delete, redirect to the item's location's anchor,
     "Link removed.".
   - `move`: `struct Move: Decodable { var direction: String? }`;
     `try await item.move(up: move.direction == "up", on: req.db)`;
     redirect to the anchor with no notice.
   - `Admin.NavigationOrderController.update`:

     ```swift
     struct Order: Decodable, Sendable { var location: String; var ids: [String] }

     /// Rails `reorder`: `head :no_content`, or 422 for an unknown location.
     func update(_ req: Request) async throws -> JSONResponse<Never> {
         let order = try req.form(Order.self)          // no `location` is a 400, as `params.require`
         guard let location = NavigationItem.Location(rawValue: order.location) else {
             throw Abort(.unprocessableEntity)
         }
         try await NavigationItem.reposition(location, ids: order.ids.compactMap { ObjectID($0) }, on: req.db)
         return .noContent
     }
     ```

   **Unprobed** (needs the build): that `Resources`' `P` infers as
   `ObjectID` from these method references on both toolchains, and that
   `JSONResponse<Never>` satisfies `update:`'s `any WriteResponse`
   parameter without a cast. If the second fails to convert, declare the
   action `-> any WriteResponse` and `return JSONResponse<Never>.noContent`
   (the spelling ADR 0070's own sample uses for a mixed answer). Any other
   failure is a framework gap: stop and file it.

8. **Admin views and the Stimulus controller.** Port the five ERB files
   with their classes and strings. Field names are the Draft's (`label`,
   `url`, `location`, `openInNewTab`), not `navigation_item[label]`.
   - Section: `<section id={ location.rawValue } …>`; the list is
     `<ul class="divide-y divide-gray-200" data-controller="sortable" data-sortable-url-value={ Routes.adminNavigationOrder.path() } data-sortable-location-value={ location.rawValue } data-sortable-dragging-class="opacity-50 bg-gray-50" data-action="dragover->sortable#over drop->sortable#drop">`.
   - Row: `<li … id="navigation_item_{ item.id.hexString }" draggable="true" data-sortable-target="item" data-id={ item.id.hexString } data-action="dragstart->sortable#start dragend->sortable#end">`.
     Each move button is its own
     `<form class="button_to group-first/item:invisible" method="post" action={ Routes.moveAdminNavigationItem.path(item.id) }>`
     (`group-last/item:invisible` for down) with `{ context.csrfTokenField }`
     and `<input type="hidden" name="direction" value="up">`. Delete is a
     `_method=delete` form to `Routes.adminNavigation.path(item.id)` with
     `data-turbo-confirm="Remove “{ item.label }” from navigation?"`.
   - Inline add form: `action={ Routes.adminNavigation.path() }`, hidden
     `location`, ids `<location>_navigation_item_label`, `…_url`,
     `…_open_in_new_tab`; the checkbox is the hidden `0` then the
     checkbox `1` (the `mailing_list_fields.html` precedent). Its error
     block is written in the section template as
     `<div class="mb-3 rounded-md bg-red-50 p-4"><ul class="list-disc pl-5 text-sm text-red-700">…`:
     the shared `FormErrors` component has no `mb-3` variant and is not
     changed.
   - Edit page: `<FormErrors heading={ nil } messages={ errors } />`, the
     fields component, Cancel to
     `Routes.adminNavigation.path().anchor(savedLocation.rawValue)`.
   - Titles: `"Navigation — \(Current.site.value.name)"`, `"Edit Link — …"`.
   - `sortable_controller.js`: Prose's file; in `end()` the body becomes

     ```js
     const body = new URLSearchParams()
     body.append("location", this.locationValue)
     for (const id of ids) body.append("ids[]", id)
     ```

     passed as `body` to `request(this.urlValue, { method: "PATCH", body })`.
     `lib/request.js` already sets the content type for `URLSearchParams`
     and the token header; it is not changed. Add a comment naming cumulus
     ADR 0070 decision 9, as `autosave_controller.js` does for its body.
     The controller is picked up by `pinAll` and `eagerLoadControllersFrom`.

   **Probed** with the template compiler (2026-12-16, binary from
   `prose-swift-456`): two adjacent in-tag `@if` blocks after `class=`, a
   `SafeHTML` interpolated inside `<svg>`, `id="navigation_item_{ … }"`,
   a `RoutePath` in a `data-` attribute, and `“{ … }”` inside
   `data-turbo-confirm` all compile, and attribute values are escaped.

9. **Sidebar, the page editor's link, seeds.**
   - Sidebar and `AdminIcon.bars3` as listed; update the four sidebar pins
     and the href list.
   - `page_settings_fields.html`:

     ```html
     <p class="text-xs text-gray-500">
       Pages aren't added to the site menu automatically.
       @if Current.user.value.role == .admin {
         <a class="font-medium text-gray-900 underline hover:text-gray-600" href={ Routes.adminNavigation.path() }>Manage navigation →</a>
       }
     </p>
     ```

     No `data-turbo-frame`: the port's settings panel is not inside a
     `<turbo-frame>` (Prose's is).
   - Seeds, in `DevData.seed`, Prose's `db/seeds.rb` set minus the Contact
     page the port's seeds do not have: header "Home" `/` (position 0) and
     "About" `/about` (1); footer "RSS" `/feed.xml` (0); social "GitHub"
     `https://github.com/nwwatson/prose` (0, `openInNewTab: true`). Each
     through
     `NavigationItem.where(\.location == l, \.url == u).firstOrInsert(on: db) { … }`
     with fixed `day(0)` timestamps and an explicit position
     (`firstOrInsert` inserts: no hooks run). Update the two `seeded:`
     strings, `bin/demo-m1` `EXPECTED` and the README.

10. **`AdminNavigationTests` and the rest of the suites**; then the gate:

    ```
    /Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh issue-446 \
      env CUMULUS_TEST_MONGO_URL=mongodb://localhost:27046/prose_swift_test bin/check
    ```

11. **Linux.** The change adds files whose names differ only by suffix
    and a `URLComponents` parse; probe `swift build --build-tests` and
    `swift test --filter "NavigationItemTests|SocialPlatformTests|RequestedPageTests"`
    in a `swift:6.2-noble` container on its native filesystem (a
    `git archive` of both repos side by side, so `../cumulus` resolves).
    `URLComponents` strictness differs between Foundation builds: the
    "unparsable URL is website" row must pass on both.

12. **Manual check, recorded in the prose-swift PR body.** Run
    `cumulus dev` (see prose-swift `CLAUDE.md`), sign in as the seeded
    admin, open `/admin/navigation`:
    1. Add a third header link. Drag it to the top. The network panel
       shows `PATCH /admin/navigation_order` → 204. Reload: the order
       holds. Open `/`: the header shows the new order.
    2. Turn JavaScript off in the browser, reload `/admin/navigation`.
       Press "Move down" on the first header item: the page comes back at
       `#header` with the item second. "Move up" on the first item and
       "Move down" on the last are invisible. With JavaScript off, also
       add a link, edit one into another location (it lands last there)
       and delete one.
    3. Sign in as the seeded writer: no "Navigation" in the sidebar, and
       `/admin/navigation` redirects to `/admin` with the alert.
    Write what was seen, with the browser used.

13. **PRs.** prose-swift PR from `issue-446-navigation` (the `bin/check`
    result, the manual check, the differences from Prose). Cumulus PR:
    this plan and the ledger tick, `Closes #446`, linking the prose-swift
    PR. Rebase the prose-swift branch on origin/master last (Risks).

## Test Strategy

Swift Testing in prose-swift `AppTests`, real MongoDB, never a mocked
driver. Mongo suites carry
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }`
and are `.serialized`; each writing suite has a database name no other
suite uses (`SiteTestDatabase.url(named:)`).

**`NavigationItemTests`** (Mongo; database `prose_swift_navigation_test`
through `SiteTestDatabase.withApp(database:dropping: [NavigationItem.self])`):

- `urlRule`, a table of (url, location, valid, message). Valid: `/about`,
  `/`, `/posts?page=2`, `/#subscribe` in header; `https://github.com/prose`,
  `http://example.com/a`, `mailto:hello@example.com`, `HTTPS://Example.com`
  in footer; `https://x.com/me` in social. Refused with the link message
  in header **and** footer: `//evil.com`, `javascript:alert(1)`, `about`,
  `data:text/html,hi`, `/has space`, `"https://example.com\njavascript:alert(1)"`,
  `mailto:nobody`, `https://`. Refused with the social message in social:
  `/about`, `mailto:me@example.com`, `//evil.com`, `javascript:alert(1)`.
  Each row asserts `errors[\.url]` is exactly the one Prose message.
- `blankURLHasOnlyCantBeBlank`; `labelRules` (blank after trimming, 51
  characters refused, 50 accepted, 2049-character URL refused);
  `stripsLabelAndURL` (`"  Blog  "`, `" /posts "`).
- `newItemsGoLast` (third header item gets 2; first footer item gets 0
  when the footer is empty, 1 after one); `changingLocationAppends`;
  `savingWithoutChangingLocationKeepsPosition`.
- `orderedIsPositionThenID` (two items with equal positions come back in
  creation order).
- `repositionWritesTheGivenOrder`; `repositionIgnoresForeignIDsAndAppendsOmitted`
  (Prose's test: a footer id in a header reorder leaves the footer item's
  position alone, omitted header items follow in their old order);
  `repositionIgnoresARepeatedID`; `repositionTouchesOnlyChangedItems`
  (an item already in place keeps its `updatedAt`).
- `moveSwapsWithTheNeighbour` (up, then down restores);
  `moveDoesNothingAtTheEnds`.

**`SocialPlatformTests`** (no Mongo): one table test over Prose's rows —
`x.com`, `twitter.com` → x; `www.github.com` → github; `www.linkedin.com/in/…`
→ linkedin; `bsky.app/profile/…` → bluesky; `youtu.be/abc` and
`m.youtube.com/@prose` → youtube; instagram; facebook;
`www.threads.net/@prose` → threads; `mastodon.social/@prose` and
`social.example.org/@prose` → mastodon; `example.com/feed.xml` and
`example.com/rss` → rss; `notgithub.com/prose`, `example.com` and
`https://exa mple.com` → website. Plus `everyPlatformHasAnIcon`
(`allCases`, each `icon.value` starts with `<path`), and that all eleven
cases appear in the table.

**`RequestedPageTests`** (no Mongo), a table: `/about` on GET `/about`
true; with a trailing slash on either side true; on POST false; `/` on
`/` true and on `/about` false; `/posts?page=2` true only on
`/posts?page=2`; `/posts` on `/posts?page=2` true (the query is ignored
when the item has none); `/#top` on `/` false; `https://prose.test/about`
on `/about` false (external); a percent-encoded path equal after
decoding.

**`PublicNavigationTests`** (Mongo, `PostsTestDatabase.withApp(database:
"prose_swift_public_nav_test")`), Prose's `public_navigation_test.rb`:
header links in order with their hrefs; `aria-current="page"` on exactly
one link on `GET /about-us` (a live page fixture), where the "Home" link
has none; no `masthead__nav` at all with no header items; the footer's
`site-footer__link`, the social link with `target="_blank" rel="noopener
noreferrer"`, `title`, an `<svg class="site-footer__social-icon"` and
`<span class="sr-only">GitHub</span>`; a link without `openInNewTab` has
no `target`; the copyright line comes after the social list
(`HTTP.inOrder`); a label with `<` is escaped; the feed (`/feed.xml`)
still answers 200.

**`AdminNavigationTests`** (Mongo, `AdminNavigationTestDatabase`,
`AdminBrowser` + `TestBrowser`), Prose's controller test plus the issue's
criteria:

- `indexShowsThreeSections`: `<section id="header"`, `footer`, `social`,
  their item counts, three add forms posting to `/admin/navigation`, "No
  links yet." for an empty location.
- `createAppends` (303 to `/admin/navigation#header`, position, the
  checkbox, "Link added." on the next page).
- `failedCreateShowsItsErrorInItsSectionOnly`: 422, nothing stored, the
  slice from `<section id="footer"` to its `</section>` contains
  `bg-red-50`, the message and the typed values; the header and social
  slices contain no `bg-red-50`.
- `createWithAnUnknownLocationIsRefused` (400, nothing stored).
- `editShowsTheForm` (through `RenderedForm`); `updateChangesTheItem`
  ("Link updated.", anchor); `updateIntoAnotherLocationAppendsThere`
  (anchor is the new location); `failedUpdateShowsEdit` (422, Cancel
  points at the stored location); `destroyRemoves` ("Link removed.",
  anchor).
- `moveReorders` (POST `…/move` with `direction=up`, 303 to `#header`,
  no flash); `moveAtTheEndChangesNothing`; `moveWithNoDirectionMovesDown`.
- `reorderStoresTheOrder`: `AdminBrowser.send(app, .PATCH,
  "/admin/navigation_order", headers: browser.headers + content type,
  body: "location=header&ids%5B%5D=…&ids%5B%5D=…")` → 204, empty body,
  no `Content-Type`, order stored. A second case sends `Accept:
  application/json` and gets the same 204.
- `reorderWithAnUnknownLocationWritesNothing` (422, positions unchanged);
  `reorderWithNoLocationIsABadRequest` (400).
- `writersAreRefusedEverywhere`: signed in with `role: .writer`, each of
  index, create, edit, update, destroy, move and reorder answers 303 to
  `/admin`, the next page shows "You are not authorized to perform this
  action.", and the collection is unchanged.
- `signedOutGoesToSignIn` (each route → 303 `/admin/session/new`).
- `noFormTokenIsRefused`: create, update, destroy, move and reorder sent
  with `AdminBrowser.cookiesOnly(browser)` are 422 and write nothing.
- `unknownIDIs404` for edit, update, destroy and move.

**Changed suites, and why none is a regression**

- `LayoutTests`, `PostsViewTests`, `ComponentTests`, `AppTests`: the
  header no longer has a hard-coded "Home" and lists items, not pages;
  the footer gained two blocks. That is the feature.
- `ModelDeclarationTests`, `AdminPagesTests`, `SeedsTests` line 262:
  they pinned the removed fields.
- `SeedsTests` strings, `bin/demo-m1`: one more registered model in the
  `seeded:` line. New `seedsNavigation`: the four items, their locations,
  positions and the one `openInNewTab`, unchanged by a second seed.
- `AdminLayoutTests`, `AdminPostsViewTests`, `AdminPostsTests`: one more
  sidebar link and seven more write routes. New
  `writersDoNotSeeNavigation` in `AdminLayoutTests`
  (`AdminScope.run(user: User(… role: .writer))`).
- `AppTests` importmap list: one more controller.

No golden files change: no template-compiler behaviour is touched.

## Non-Goals

- **A navigation cache** or any cache store (ADR 0068).
- **A `RequireAdmin` for other controllers.** Pages, posts and the rest
  stay as they are; only the three navigation routes sit behind it.
- **Splitting `LoadSiteContext`** so the feed and sitemap skip the
  navigation read. They already paid one read for `Page.navigation`.
- **Changing the shared `FormErrors` component**, `lib/request.js`,
  `AdminBrowser` or `Support/HTTP.swift` (`HTTP.base` stays a
  `static let`).
- **`.masthead__actions`, the reading-list icon** (#472) and anything
  else in Prose's newer masthead.
- **The settings page's "Manage header, footer and social links →"
  link** (`admin/settings/edit.html.erb:11`): it belongs to the settings
  port.
- **A backfill or migration** from `showInNavigation` pages to header
  items. Prose never ran in production; the seeds carry the result.
- **Nested menus**, **email footer social links** (`email_social_*`
  settings), **a JSON reorder body**, **a PATCH member in Cumulus**.
- **Transactions** for `reposition`, or `readonlyFields` on `position`.
- **Editing ADR 0070** (its table names Prose's URL, not the port's).

## Risks

- **Parallel sessions.** #444 (categories admin and tag picker) has no
  commits yet; from its scope it will edit these same files:
  `app/views/components/admin_sidebar.html` (a "Categories" link),
  `app/helpers/AdminIcon.swift`, `Tests/AppTests/AdminLayoutTests.swift`
  (two pins, the href list and its comment),
  `Tests/AppTests/AdminPostsViewTests.swift` (two pins),
  `Tests/AppTests/AdminPostsTests.swift` (`onlyThePostsRoutesWrite`, the
  route-list test: both add write routes, and the expected order follows
  the merged `Routes.body`),
  `app/filters/RequireAdmin.swift` (both plans add this file with the
  same type name; an add/add conflict on rebase is resolved by keeping
  one copy),
  `app/config/routes.swift` (the signed-in admin group: both add a
  `Group(before: RequireAdmin())`; keep both groups' routes, in either
  one group or two),
  `Tests/AppTests/AppTests.swift` (importmap keys) and `README.md`.
  Other model-adding sessions also touch `app/config/configure.swift`
  (models list), `SeedsTests`' two strings, `bin/demo-m1` and
  `Support/SiteTestDatabase.swift`. Rebase late, keep both sides' lines,
  then regenerate the sidebar pins from rendered output and re-run the
  gate.
- **A trap ends the test process.** `Current.requested` is a new
  `RequestLocal`; any scope that renders `Layouts.Public` without setting
  it traps and kills the whole run, not one test. The four sites that set
  `Current.navigation` today (`LoadSiteContext`, `LayoutTests`,
  `PostsViewTests`, `FeedTests` twice) are the complete list at
  `f46546b`; grep again after rebasing.
- **`prose_swift_test` is shared and never dropped.** `AppTests` inserts
  one header item per run there, as it inserted one page per run before.
  No suite pins a whole public document from that database.
- **`position` and a stale `save`.** An edit that loads an item, then
  saves after a concurrent reorder, writes the old position back. The
  window is one request, the screen is admin-only, and the next reorder
  repairs it; the same holds for two interleaved reorders.
- **The http(s) pattern is narrower than a transliteration of Ruby's**
  but must not be looser on the rows that matter (`//host`,
  `javascript:`, whitespace, newline). The table pins those.
- **Whole-document pins** in `LayoutTests` and `PostsViewTests` are
  long; regenerate, then read the diff: only the header's `<nav>` block
  and the footer may change.
- **Tailwind.** `sr-only`, `group/item`, `group-first/item:invisible`
  and `sm:grid-cols-[1fr_2fr_auto]` are new to the port's templates; no
  Tailwind v4 binary runs locally (the `tailwindcss` on `PATH` is v3), so
  the manual check in step 12 is the proof that the classes are emitted.
- **Linux `URLComponents`** may accept or refuse differently from
  macOS's; step 11 probes it.

## Complexity Assessment

**medium** — the label fits. There is no framework work and no ADR; the
size comes from breadth (a model with ordering rules, six admin actions
plus reorder, two public components, a Stimulus controller, seeds) and
from the number of existing pins the header, sidebar and route table
move, not from any hard problem.

## Open questions for the owner

1. **Reorder URL.** Planned as the issue says, `PATCH
   /admin/navigation_order`. Prose's own URL, `PATCH
   /admin/navigation/reorder`, looks reachable with
   `Resource("navigation/reorder", in: admin, update: …)` (a literal
   beside `:id`; unprobed). Keep the issue's URL?
2. **Unknown location on create/update is a 400**, where Prose answers a
   422 that shows no error. Acceptable?
3. **Seeds** follow Prose's `db/seeds.rb` (Home, About, RSS, GitHub: four
   items) rather than the issue's "Home plus footer and social samples";
   the header keeps the About link it has today.
4. **"Manage navigation →"** goes in the page editor's settings panel
   (where the marker comment and Prose have it), not in the pages index
   as the carried-over comment says.
5. **`RequireAdmin`** is added here at `app/filters/RequireAdmin.swift`
   with the text in step 2, the path and name #444's plan uses; the
   second PR to merge keeps the first one's file.
