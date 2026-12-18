# Issue #472: Port: reading list — bookmarks in localStorage or the account, JSON endpoints and the import on sign-in

## Amendment 2026-12-17: review fixes

The owner asked for three "should fix" items from the review (prose-swift#69, comment 7826835295) to be
fixed before the PR is marked ready. The rest of the plan is unchanged. Do these in the prose-swift
worktree, on branch `issue-472-reading-list`, as one new commit:

1. **The import's millisecond stamps** (`app/models/Identity+ReadingList.swift`, `importReadingList`).
   - **Problem:** `Double(nowMillis - position) / 1000` is not exact in binary. BSON stores a `Date` as
     whole milliseconds by truncating, so from 2038-01-19 neighbouring stamps can land on the same
     millisecond and lose the list order.
   - **Fix:** build each stamp from the middle of its millisecond, `(Double(ms) + 0.5) / 1000`, so the
     truncation always gives `ms`. Keep the 1 ms spacing.
   - **Test:** first find the exact conversion the BSON encoder uses for `Date` in `../cumulus`'s
     checkouts. Add a pure test that, for a run of millisecond values in 2026 and in mid-2038, the
     stamp goes through that same conversion back to the same millisecond. If the stamp is built in a
     small static helper, the test can call it.
2. **Bound the import** (`importReadingList`, or the imports controller before it).
   - After removing repeated ids, keep only the first `ReadingListItem.maxItems` (500), newest first
     as the browser sends them, before any query. The browser's own list never needs more.
   - Say so in the doc comment and in the README's reading-list paragraph.
   - **Test:** an import of 600 distinct ids (500 unknown first, then real live ones) stores nothing,
     and is answered normally, not as an error.
3. **Test the three untested card sites.** Add a markup test that `GET /authors/<handle>`,
   `/tags/<slug>` and `/categories/<slug>` each render a `BookmarkButton` for a listed post: the
   bookmark controller, `hidden`, `aria-pressed="false"` and that post's hex id. Follow the existing
   reading-list view or request tests and the seed fixtures they use.

Then run `swift format`, build, and run the touched suites only (`ReadingListItemTests`,
`ReadingListTests`, `ReadingListViewTests` and the suite the new test lands in). The full gate is run
separately.

## Where the work happens

- **Code:** the prose-swift worktree
  `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-472` (branch
  `issue-472-reading-list`, at prose-swift `origin/master` `ace1337`, no
  commits of its own). Every path below that starts with `app/`, `Tests/`,
  `bin/` or `README.md` is in that worktree.
- **#471 (reader handles) is merged** (prose-swift#65, in `ace1337`).
  #472 does not depend on it and uses none of its code. The shared lines
  below are written against the files as they stand with #471 in them.
- **Framework:** prose-swift builds against the shared checkout
  `/Users/nwwatson/Projects/full-stack-vapor/cumulus` (`../cumulus`, at
  `f6b6dba` when this was written). Read it; never modify, move, pull or
  rebuild it. It already holds everything this plan uses (#439's
  `JSONResponse`, `Group(errors: .json)`, `TestBrowser.jsonHeaders`).
- **Cumulus worktree**
  (`/Users/nwwatson/Projects/full-stack-vapor/cumulus/.claude/worktrees/issue-471-reader-handles-6f6d55`,
  branch `issue-472-reading-list`, at cumulus `1e478ea`): this plan and
  the ledger edit in `docs/issues/m5/README.md`. No framework source
  changes.
- **Rails source:** `/Users/nwwatson/Projects/full-stack-vapor/prose-rails`
  (at `c176ff7`), read-only.
- **Mongo:** `mongodb://localhost:27047` (container `mongo-471`, shared by
  this session). Export
  `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27047/prose_swift_test` for
  every test and gate run.
- **Gate:**
  `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 472 bin/check`
  from the prose-swift worktree. Use the same wrapper for any `swift test`
  run.
- **Linux (Swift 6.2 noble) rules for new code:** no `async let` (6.2
  crashes with "freed pointer was not the last allocation" when an early
  return precedes several of them): write sequential `await`s. No long
  chained expressions; type them in steps. No `private` or `fileprivate`
  type as an action's return or body type (6.2.4 does not finish compiling
  a `some`-over-file-private-type action passed to a route parameter).

## Understanding

Prose lets a reader bookmark posts. An anonymous reader's list lives in
the browser's localStorage; a signed-in reader's list lives in
`reading_list_items`. The first page a reader loads signed in imports the
browser's list into the account. This issue ports all of it:

1. **Model** `ReadingListItem` (identity, post, unique per pair, at most
   500 per identity) and the `Identity` methods of
   `identity/reading_listable.rb`.
2. **Five routes** (`routes.rb:54-58`): the page, the card frame for an
   anonymous list, and three writes that answer JSON `{post_ids}`.
3. **Layout:** the `<meta name="reading-list">` tag on every public page,
   and the masthead link to the page.
4. **Bookmark buttons** on the post page and on every post card.
5. **Three JavaScript files**, changed only where they assume integer ids
   and JSON request bodies.

Read against the Rails source, not the issue's summary. What the summary
leaves out, and this plan includes:

- `ReadingListItemsController#create` looks the post up as `Post.live`
  **before** `bookmark!`, so a saved post that is no longer live answers
  404 on a second save, and a missing `post_id` is also 404.
- `bookmark!` is find-or-create, so saving a post already saved answers
  201 even when the list holds 500.
- `unbookmark!` deletes by post id with no lookup of the post: an id that
  is not saved answers 200 with the list.
- `import_reading_list!` computes room from the count of **all** items
  (live or not), and takes no cap on how many ids are sent.
- The page is `noindex` and, for an anonymous reader, carries a subscribe
  prompt (`reading_list/show.html.erb:21-27`).
- `posts/_post.html.erb` is the card everywhere, so the button is on the
  featured card and on the author, tag and category listings too. The
  port has that card's markup in five places (listed in Files to Touch).
- `post.rb:19`: `has_many :reading_list_items, dependent: :destroy`.

### Framework check: no gap blocks this port

Checked against the shared checkout at `f6b6dba`:

| Need | Framework | Verdict |
|---|---|---|
| JSON answers 200/201 | `JSONResponse.ok`/`.created` (ADR 0070 decision 1) | there |
| 401/404/422 as `{"error": …}` | `Group(errors: .json)`: `Abort` → its reason, `ModelNotFound<Post>` → 404 "Post not found", `ValidationFailed` → 422 with the full messages as a sentence (`Sources/CumulusCore/JSON/JSONErrors.swift`) | there |
| Form token from `X-CSRF-Token` | `FormToken.isValid` reads the header (`Sources/CumulusCore/Security/FormToken.swift`); `TestBrowser.headers`/`jsonHeaders` send it | there |
| `DELETE /reading-list/items/:post_id` with a typed id | `Resources<C, ObjectID>`; a value that does not parse is a 404 before any filter | there |
| Request bodies | `req.form` reads `post_id=…` and `post_ids[]=…` (ADR 0070 decision 9 names #472) | there |
| Compound unique index | `Index<M>(\.a, \.b, unique: true)`, as `Love.pairIndex` | there |
| Meta tag in the layout | a `RequestLocal` set by a filter, as `Current.site` is | there |
| Routes under `/reading-list` | see interpretation 1 | there, by `Namespace` |
| Ids of live saved posts without loading whole posts | no field projection: open gap **#515**, filed as "not blocking" | known, see interpretation 7 |

### Interpretations this plan is written against

**Interpretation 1 needs the owner's decision before any code is
written.** The rest are flagged for review.

1. **Routing: `Namespace("reading-list")`, and no gap is filed.** The
   issue says: check whether ADR 0057/0064's nesting can hang `Resources`
   under a `Resource`; "if not, that is a routing gap filed before the
   port". The check: it cannot. `NestedResources` and `NestedResource`
   take `under: Resources<Parent, Q>` only, and ADR 0064 decision 8 says
   a singular parent does "not exist" and that Prose's `reading_list`
   block "will be designed then".

   This plan's reading is that nothing is missing. Nesting under a
   singular resource adds one thing to a URL: a literal prefix. There is
   no parent value to thread, which is the only reason the `Nested…`
   types exist. A literal prefix is what `Namespace` is (Rails
   `namespace`/`scope path:`), and the admin already has this exact
   shape: a route at the prefix (`Root(in: admin, …)`) and resources
   under it. With it every URL, method, filter and path helper of
   `routes.rb:54-58` is declared with shipped API:

   ```swift
   static let readingList = Resource("reading-list", show: ReadingListController.show)
   static let readingListScope = Namespace("reading-list")
   static let readingListPosts = Resources(in: readingListScope, index: ReadingList.PostsController.index)
   static let readingListItems = Resources(
       in: readingListScope, param: "post_id",
       create: ReadingList.ItemsController.create, destroy: ReadingList.ItemsController.destroy)
   static let readingListImport = Resource(
       "import", in: readingListScope, create: ReadingList.ImportsController.create)
   ```

   The one cost: `Resources` takes its segment from the controller's name,
   so the controllers are `ReadingList.ItemsController` and
   `ReadingList.PostsController` (in an `enum ReadingList`, as
   `Admin.TagsController` is), not Rails' `ReadingListItemsController`.
   A `Resources(under: someResource)` overload would register the same
   five routes; adding it would be API with no need behind it.

   This declaration was not compiled or booted while planning (the
   worktree has no build). It rests on the admin's use of the same
   pieces. Step 4 proves it with the routes-table test before anything
   else is built on it.

   **If the owner reads the issue's sentence literally, stop here:** file
   the routing gap in cumulus (`needs-adr`, extending ADR 0064), fix it
   there, then re-plan the route declarations. Nothing else in this plan
   changes. If the owner accepts `Namespace`, ADR 0064 decision 8's
   "will be designed then" is answered by this paragraph; whether that
   also deserves a short `extends` ADR is the owner's call, and it does
   not block the port.
2. **Request bodies are URL-encoded forms, not JSON.** The issue says
   "JSON answers and JSON bodies are draft 12's". ADR 0070 decision 9's
   table fixes #472's bodies as `URLSearchParams` (`post_id=…`,
   `post_ids[]=…`) read by `req.form`, and says the JavaScript "changes
   only the body line". The ADR is the settled record; the answers are
   JSON, the bodies are forms.
3. **A failed form-token check answers the framework's fixed 422 HTML
   page, not JSON, and runs before the identity filter.** That is ADR
   0032 decision 2 and `JSONErrors`' own doc ("the form-token check's 422
   page, which is returned rather than thrown, keep[s its] HTML answer").
   So "every write without an identity answers 401 JSON" holds for a
   request that carries a valid token; an anonymous write with no token
   is 422. Rails checks the token first too.
4. **A third index, on `postID`.** The criteria name two indexes. Rails'
   migration also indexes `post_id` (`t.references :post`), and
   `Post.destroy`'s sweep queries by `postID` alone, which neither of the
   two can serve. Three indexes: the two in the criteria and `postID`.
   Drop the third if the owner wants exactly two.
5. **A duplicate from two concurrent saves answers 201.** In Rails the
   loser of that race gets a 422 ("Post has already been taken") or a
   500. Here the unique index refuses the second insert, the refusal is
   recognised as "already saved" (the idiom of `Love.isAlreadyLoved`),
   and both requests answer 201 with one row stored. No `.unique` rule is
   declared; the index is the rule.
6. **The import is one batch `insert` with explicit timestamps.**
   Rails creates the items oldest first inside a transaction and relies
   on `created_at` (microseconds) and `id` for the order. Here BSON dates
   are whole milliseconds and the driver's `ObjectId` tail is random, so
   neither orders two items written in the same millisecond. The import
   therefore stamps the items itself: the newest in the browser's order
   gets "now", each older one a whole millisecond earlier, and they go in
   with `ReadingListItem.insert(_:on:)` (one command, no hooks, stamps as
   given). It is not transactional: if a document is refused (a
   concurrent import of the same id from a second tab), the ones before
   it stay and the request answers 500; the script keeps the local ids
   and the next page retries, which skips what is already saved. Rails
   also answers 500 there, with nothing written.
7. **Whole posts are loaded to learn which saved posts are live.**
   Rails plucks ids through a join. The ODM has no join and no field
   projection (#515, open, "not blocking"), so every public page for a
   signed-in reader reads the reader's items and then the live posts
   among them, bodies included. The number of queries is fixed (two); the
   bytes grow with the list. This port becomes a caller of #515; mark the
   read `TODO(cumulus#515)` and add a comment on #515 naming it.
8. **An import with no body answers 400 or 415, not 200.** Rails treats
   a missing `post_ids` as nothing to import. `req.form` refuses a
   request that has no readable form body (`FormError`). A form body
   without `post_ids[]` is an empty list and answers 200. The script
   never sends an import without ids.
9. **Same-millisecond saves have no defined order.** Two `POST`s by one
   reader that land in the same millisecond sort by `_id`, which is
   arbitrary but stable. A person cannot click that fast; tests must not
   rely on it (see Test Strategy).
10. **The masthead link and its CSS are ported.** The criteria do not
    list the link, but the issue's first paragraph names its absence, and
    without it nothing links to the page.
11. **Ids are lowercase 24-character hex strings everywhere** (meta tag,
    localStorage, JSON, the `ids=` query). The script's `parseIds`
    accepts only `/^[0-9a-f]{24}$/`. The server accepts whatever
    `ObjectID(_:)` parses.

## Milestone

M5 (the full Prose port), track E, kept by owner decision 1
(2026-12-15). The Prose need: `ReadingListItem`,
`Identity::ReadingListable`, the four reading-list controllers,
`ReadingListHelper` and the three scripts have no counterpart in
prose-swift; the masthead has no reading-list link.

## ADR Coverage

No new framework API. Everything used is covered by an accepted ADR:

- JSON answers, the `errors: .json` group, the identity filter's 401 and
  the form bodies: **ADR 0070** decisions 1, 2, 4, 8 and 9 (its "reading
  list's create" sample is this issue's `create`), spellings in ADR 0081;
  `TestBrowser.jsonHeaders`: ADR 0070 decision 12.
- The form-token check and its header: ADR 0029 decision 7, ADR 0032
  decision 2.
- `Resource`, `Resources`, `Namespace`, filters from the listing group:
  ADR 0010, ADR 0027. Nesting: ADR 0057, ADR 0064 (decision 8 is the
  subject of interpretation 1).
- Model, indexes, `create`/`insert`, `.custom` validation with a base
  error: ADR 0013, ADR 0026, ADR 0030.
- `RequestLocal` and before filters: ADR 0010 §4.
- No fragment cache for cards: ADR 0068 (and out of scope in the issue).

If the owner decides interpretation 1 the other way, the answer here
becomes "needs /design-api" for the routing gap, and the pipeline stops
until that ADR lands.

## Files to Touch

prose-swift worktree (`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-472`).

Model and data:

- `app/models/ReadingListItem.swift` — new. `@Model("reading_list_items")`
  with `id`, `identityID`, `postID`, `createdAt`, `updatedAt`; `maxItems =
  500`; `pairIndex` (unique on `identityID`, `postID`), an index on
  `identityID`, `createdAt`, an index on `postID`; the cap as a `.custom`
  rule that runs on create only; `isAlreadySaved(_:)` for the pair
  index's duplicate refusal.
- `app/models/Identity+ReadingList.swift` — new. `readingListItems`
  (newest first), `readingListPosts(on:)`, `readingListPostIDs(on:)`,
  `bookmark(_:on:)`, `unbookmark(_:on:)`, `importReadingList(_:on:)`. A
  file of its own, as `Identity+Handle.swift` is.
- `app/models/Post+Destroy.swift` — delete the post's reading-list items
  in the sweep; update the doc comment that says they are not ported.
- `app/config/configure.swift` — add `ReadingListItem.self` at the end of
  `app.cumulus.models`.

Request path:

- `app/models/Current+ReadingList.swift` — new. `Current.readingList`, a
  `RequestLocal<ReadingListMeta>`.
- `app/helpers/ReadingListMeta.swift` — new. What the meta tag prints:
  local, or the account's key (`identity-<hex>`) and the ids as a JSON
  array string. Strings only, because a template cannot name `ObjectID`
  (cumulus#166).
- `app/filters/LoadReadingList.swift` — new. Sets `Current.readingList`
  from `Current.identity`. Rails: what `reading_list_meta_tag` reads.
- `app/filters/RequireIdentityJSON.swift` — new. ADR 0070's filter, word
  for word: `Abort(.unauthorized, reason: "Please sign in to continue.")`.
- `app/controllers/ReadingListController.swift` — new. `show`.
- `app/controllers/reading_list/ReadingList.swift` — new. `enum
  ReadingList {}`, the controllers' namespace, and `ReadingListIDs`, the
  `Encodable & Sendable` body with one `post_ids` key (internal, not
  private).
- `app/controllers/reading_list/ReadingListItemsController.swift` — new.
  `ReadingList.ItemsController`: `create`, `destroy`.
- `app/controllers/reading_list/ReadingListPostsController.swift` — new.
  `ReadingList.PostsController`: `index`.
- `app/controllers/reading_list/ReadingListImportsController.swift` —
  new. `ReadingList.ImportsController`: `create`. (File names carry the
  prefix because SwiftPM needs unique basenames; `PostsController.swift`
  exists.)
- `app/config/reading_list_routes.swift` — new. `extension Routes` with
  the five `static let`s of interpretation 1, as
  `activitypub_routes.swift` does.
- `app/config/routes.swift` — add `LoadReadingList()` to the outer public
  group's filters; list `readingList`, `readingListPosts` and the JSON
  group after `commentNotification`.
- `app/helpers/PostPageCard.swift` — add `cards(for:on:)`, which loads
  the authors and categories of `posts` and returns the cards in the
  given order (the page and the frame both use it).
- `app/helpers/RequestedPage.swift` — add `isCurrent(path:)`, the
  comparison `isCurrent(_ item:)` makes, for a route's path. Rails
  `current_page?(reading_list_path)`.

Views:

- `app/views/reading_list/show.html` — new. Port of
  `reading_list/show.html.erb`.
- `app/views/components/reading_list_posts.html` — new (type
  `ReadingListPosts`). Port of `reading_list/_posts.html.erb`.
- `app/views/components/bookmark_button.html` — new (type
  `BookmarkButton`). Port of `ReadingListHelper#bookmark_button`.
- `app/views/components/reading_list_meta_tag.html` — new (type
  `ReadingListMetaTag`). Port of `ReadingListHelper#reading_list_meta_tag`.
- `app/views/layouts/public.html` — print the meta tag after
  `{ context.csrfMetaTags }`, where Rails has it.
- `app/views/components/masthead.html` — wrap the theme toggle in
  `masthead__actions` and put the reading-list link before it
  (`layouts/application.html.erb:50-55`).
- `app/views/posts/show.html`, `app/views/components/post_card.html`,
  `app/views/components/featured_post.html`, `app/views/authors/show.html`,
  `app/views/tags/show.html`, `app/views/categories/show.html` — the
  button as the last child of each `post-meta` row.

Assets:

- `app/javascript/lib/reading_list.js`,
  `app/javascript/controllers/bookmark_controller.js`,
  `app/javascript/controllers/reading_list_controller.js` — new, copied
  from prose-rails with the changes listed in step 9.
- `app/config/importmap.swift` — comment only. The comment listing the
  `lib/` importers now ends "`handle_check_controller.js lib/timers.`";
  make that a semicolon and add "`bookmark_controller.js` and
  `reading_list_controller.js` `lib/reading_list`, which imports
  `lib/storage` and `lib/request`." (`pinAll` picks the files up.)
- `app/assets/tailwind/components/_bookmark-btn.css`,
  `app/assets/tailwind/components/_reading-list.css` — new, copied from
  prose-rails unchanged.
- `app/assets/tailwind/components/_index.css` — the two `@import`s, at
  Rails' positions.
- `app/assets/tailwind/components/_masthead.css` — replace with Rails'
  file (`.masthead__actions`, `.masthead__action-link`; the
  `.masthead__theme-toggle` rule changes).

Docs and pins:

- `app/models/Page+Write.swift` — comment only. It now reads "(`mcp`,
  `webhooks`, `reading-list`)"; make it "(`mcp`, `webhooks`)". The set
  itself does not change.
- `README.md` — three edits:
  1. the quoted `seeded:` line (about line 601);
  2. a "reading list" paragraph in `## Pages` (the section that describes
     the public pages in prose; the README has per-feature notes there
     and as `###` sections under `## Admin`): the page, the bookmark
     buttons, where the list lives, the import on sign-in, the 500 cap,
     and this port's differences from Prose (interpretations 2, 3, 5, 6,
     7, 8 and 11, one clause each);
  3. beside it in `## Pages`, a "reader handles" paragraph for #471
     (`PATCH /handle`, `GET /handle_availability?handle=`), listing its
     deliberate differences from Prose:
     - a blank handle is stored as nil;
     - clearing the handle answers the form;
     - the form shows the error in its status span;
     - the availability check answers JSON only and refuses malformed
       values;
     - the redirect back is a path with status 303.
- `app/seeds/DevData.swift` — the doc comment quoting the `seeded:` line.
- `bin/demo-m1` — `EXPECTED` (line 206).

Tests, new:

- `Tests/AppTests/Support/ReadingListTestDatabase.swift`
- `Tests/AppTests/ReadingListItemTests.swift`
- `Tests/AppTests/ReadingListTests.swift`
- `Tests/AppTests/ReadingListViewTests.swift`

Tests, existing, edited (each named in Test Strategy):
`AdminPostsTests.swift`, `AppTests.swift`, `SeedsTests.swift`,
`ModelDeclarationTests.swift`, `LayoutTests.swift`, `PostsViewTests.swift`,
`ComponentTests.swift`.

Cumulus worktree:

- `docs/plans/issue-472.md` — this plan.
- `docs/issues/m5/README.md` — tick `#472 (45-port-reading-list)` (line
  499) with the prose-swift PR number, in the form line 498 uses for
  #471.

Not touched: anything under `../cumulus/Sources`; `Identity.swift`;
`app/config/seeds.swift` (Prose's seeds store no reading-list items);
`AdminPagesTests.swift` and `README.md:300` (the reserved-slug set itself
does not change); the admin layouts (Rails prints the meta tag only in
`layouts/application.html.erb`); #471's code.

## Order of Operations

0. **Prerequisites. Stop and tell the coordinator if one fails.**
   - The owner has decided interpretation 1. If the decision is "file
     the gap", do not start; the plan is re-cut after the framework fix.
   - The shared checkout has what is needed:
     `grep -q "case json" /Users/nwwatson/Projects/full-stack-vapor/cumulus/Sources/CumulusCore/JSON/JSONErrors.swift`.
     Never pull, switch or rebuild that checkout.
   - `git -C /Users/nwwatson/Projects/full-stack-vapor/prose-swift-472 fetch origin`,
     then `merge --ff-only origin/master`. The worktree should contain
     `ace1337` (`grep -q '"PATCH /handle", "PUT /handle",' Tests/AppTests/AdminPostsTests.swift`).
   - A fresh prose-swift worktree has no `app/assets/builds/tailwind.css`
     (git-ignored), and `PagesControllerTests` fails for that alone. That
     is not this port's failure; ask the coordinator how the other
     sessions supply it rather than committing a build.
1. **Model.** `ReadingListItem.swift`, registered in `configure.swift`.
   - Indexes, in this order: `pairIndex = Index(\.identityID, \.postID,
     unique: true)`, `Index(\.identityID, \.createdAt)`, `Index(\.postID)`.
   - The cap: `.custom { item, errors, write in … }` returning at once
     unless `write.operation == .create`; it counts
     `ReadingListItem.where(\.identityID == item.identityID)` and, at
     `maxItems` or more, calls `errors.add(base: "Your reading list is
     full (up to 500 posts)")` (Prose's `reading_list_full`, with the
     number from `maxItems`).
   - `isAlreadySaved(_ failed: InsertFailed<ReadingListItem>) -> Bool`,
     written as `Love.isAlreadyLoved` is: code 11000 and the pair index's
     name in the message. It fails closed.
   Update the pins a new model moves (`SeedsTests` two strings,
   `README.md`, `DevData.swift`, `bin/demo-m1`: each gains
   `, reading_list_items 0` at the end) and add the index pin to
   `ModelDeclarationTests`.
2. **`Identity+ReadingList.swift`.** Sequential awaits throughout.
   - `readingListItems`: `ReadingListItem.where(\.identityID == id)
     .sort(\.createdAt, .descending).sort(\.id, .descending)` (Rails
     `newest_first`).
   - `readingListPosts(on:)`: the items' post ids in order; the live
     posts among them (`Post.live.where(.in(\.id, ids))`, marked
     `TODO(cumulus#515)`); returned in the items' order.
     `readingListPostIDs(on:)` is that list's ids.
   - `bookmark(_ post: Post, on:)`: return if an item for the pair
     exists; otherwise `create` a new one (the cap rule runs and throws
     `ValidationFailed<ReadingListItem>`), catching `InsertFailed` where
     `isAlreadySaved`.
   - `unbookmark(_ postID: ObjectID, on:)`: find the pair's item and
     delete it; nothing found is not an error.
   - `importReadingList(_ ids: [ObjectID], on:)`: drop repeats keeping
     the first; return if empty; `room = maxItems - count of all items`;
     `candidates` = the ids that are live posts and not already saved, in
     the given order; keep `candidates.prefix(max(room, 0))`; build one
     item per kept id with `createdAt = updatedAt = now - i ms` for
     position `i` (0 is the newest), computed from whole milliseconds;
     `ReadingListItem.insert(items, on:)`.
   Add the reading-list sweep to `Post.destroy`. Verify with
   `ReadingListItemTests`.
3. **Meta tag.** `ReadingListMeta`, `Current.readingList`,
   `LoadReadingList` (local when `Current.identity.value` is nil, else
   the account with `readingListPostIDs`), the `ReadingListMetaTag`
   component and the layout line. The tag, exactly:
   - signed in: `<meta name="reading-list" content="account"
     data-key="identity-<hex>" data-post-ids={ json } data-items-url={
     Routes.readingListItems.path() } data-import-url={
     Routes.readingListImport.path() }>`, where `json` is
     `["<hex>","<hex>"]` with no spaces (Ruby's `to_json`);
   - otherwise: `<meta name="reading-list" content="local"
     data-key="local">`.
   Set `Current.readingList.value` in `LayoutTests.render` and
   `PostsViewTests.render` in the same step: an unset `RequestLocal` read
   by the layout traps and kills the test process.
4. **Routes and the JSON filter.** `reading_list_routes.swift` and
   `RequireIdentityJSON`. In `routes.swift` (as it stands at `ace1337`):
   - the outer public group becomes `Group(before: LoadSiteContext(),
     ResumeSubscriberSession(), ResumeIdentity(), LoadReadingList())`;
   - after `commentNotification`, inside `Group(before:
     StartFormToken())`:

     ```swift
     // The reading list (cumulus#472): the page, the card frame for a
     // list kept in the browser, and the writes the bookmark buttons
     // send for a signed-in reader, which answer JSON (cumulus ADR 0070).
     readingList
     readingListPosts
     Group(before: RequireIdentityJSON(), errors: .json) {
         readingListItems
         readingListImport
     }
     ```
   - #471's `handleAvailability` group (`ResumeSubscriberSession`,
     `ResumeIdentity`) is left as it is: it renders no layout, so it
     needs no `LoadReadingList`.
   Add lines only; do not reflow the file. The form-token check stays on
   (no `formToken: .skip`).
   **Prove the declaration now**, with stub actions if need be: the app
   boots and the routes-table test (Test Strategy) lists the five routes.
   If `Namespace` plus `Resources` cannot give those five rows, stop:
   that is the routing gap of interpretation 1, to be filed in cumulus,
   not worked around.
5. **Write controllers.** Each reads the reader with a private helper
   that throws `Abort(.unauthorized)` when `Current.identity.value` is
   nil (the filter has already refused), and each returns
   `JSONResponse<ReadingListIDs>`.
   - `ItemsController.create`: decode `post_id` as `String?` through
     `req.form` (an `ObjectID` field would make a malformed id a 400);
     no value or no parse throws `Abort(.notFound, reason: "Post not
     found")`; then `Post.live.find(\.id, postID, on:)` (its
     `ModelNotFound<Post>` is the same 404 and text); `bookmark`;
     `.created` with the ids. The cap's `ValidationFailed` is left to
     the group: 422 `{"error":"Your reading list is full (up to 500
     posts)"}`.
   - `ItemsController.destroy(_:postID: ObjectID)`: `unbookmark`; `.ok`
     with the ids.
   - `ImportsController.create`: decode `post_ids` as `[String]` (form
     key `post_ids[]`; absent is empty); keep the ones `ObjectID(_:)`
     parses; `importReadingList`; `.ok` with the ids.
   Doc comments name the Rails controller, the 401 filter and
   interpretations 3, 5 and 8.
6. **Read controllers and views.**
   - `PostPageCard.cards(for:on:)`.
   - `ReadingList.PostsController.index`: split `ids` on `,`, keep what
     `ObjectID(_:)` parses, drop repeats, take the first 500, load
     `Post.live.where(.in(\.id, ids))`, order by the ids, render
     `ReadingListPosts(cards:, framed: true)` with no layout.
   - `ReadingListController.show`: `cards` is nil for an anonymous
     reader, else the cards of `readingListPosts`.
   - `reading_list_posts.html`: `@template(cards: [PostPageCard], framed:
     Bool)`; the `post-listing` of `<PostCard … snippet={ nil } />`s, or
     the `empty-state` with "Nothing saved yet. Use the bookmark icon on
     any post to save it for later."; wrapped in `<turbo-frame
     id="reading_list_posts" target="_top">` when framed.
   - `reading_list/show.html`: `@layout(Layouts.Public(title: "Reading
     list"))`, `@fill(head)` with `<meta name="robots"
     content="noindex">`; the header ("Reading list", "Posts you saved to
     read later."); signed in, the unframed list; otherwise the
     `data-controller="reading-list"` wrapper with
     `data-reading-list-url-value={ Routes.readingListPosts.path() }`,
     the frame (`data-reading-list-target="frame"`) holding
     `<p class="reading-list__loading">Loading...</p>`, and the
     `subscribe-cta` block (`<h2>` "Keep your reading list everywhere",
     "Your list is saved on this device only. Subscribe to <site name> to
     sync it across all your devices.", `<SubscribeForm sourcePostID={
     nil } error={ nil } />`).
7. **Bookmark button and masthead.**
   - `bookmark_button.html`: `@template(post: Post)`, one `<button
     type="button" hidden class="bookmark-btn" aria-pressed="false"
     aria-label="Save to reading list" title="Save to reading list"
     data-controller="bookmark" data-action="bookmark#toggle
     reading-list:changed@window->bookmark#refresh
     storage@window->bookmark#refresh" data-bookmark-post-id-value={
     post.id.hexString } data-bookmark-save-label-value="Save to reading
     list" data-bookmark-remove-label-value="Remove from reading list">`
     holding the helper's `<svg class="bookmark-btn__icon" …>` (copy the
     attributes and path from `reading_list_helper.rb:38-41`). The
     template compiler accepts the bare `hidden`, the `@window` inside an
     attribute and the interpolated value (run through
     `../cumulus/.build/debug/cumulus-template-compiler` while planning;
     the generated Swift was not type-checked). The button depends on
     nothing about the reader.
   - `<BookmarkButton post={ … } />` as the last child of the `post-meta`
     row in the six places listed in Files to Touch.
   - `masthead.html`: `<div class="masthead__actions">` after the title,
     holding `<a href={ Routes.readingList.path() }
     class="masthead__action-link" title="Reading list"
     aria-label="Reading list"` plus ` aria-current="page"` when
     `page.isCurrent(path:)`, with Rails' bookmark `<svg>`, then the
     existing `@if site.themeMode == .visitorChoice` block unchanged.
8. **CSS.** Copy the two component files, add the two imports, replace
   `_masthead.css`. Verify with `diff` against prose-rails; the CSS
   cannot be built locally (no Tailwind v4 binary; it is built in the
   image).
9. **Scripts.** Copy the three files from prose-rails, then change only:
   - `lib/reading_list.js` `parseIds`: keep strings matching
     `/^[0-9a-f]{24}$/` (was `map(Number)` and a positive-integer test);
   - `lib/reading_list.js` import: `body: new URLSearchParams(local.map((id)
     => ["post_ids[]", id]))`;
   - `lib/reading_list.js` save: `body: new URLSearchParams({ post_id:
     postId })`;
   - `bookmark_controller.js`: `postId: String` (was `Number`);
   - comments that name `ReadingListHelper` point at the port's
     components instead.
   `reading_list_controller.js` is unchanged. `lib/storage.js` and
   `lib/request.js` are already here and identical to Prose's; `request`
   sets the form content type for a `URLSearchParams` body and sends
   `X-CSRF-Token` from the layout's `csrf-token` meta. Update the
   `importmap.swift` comment and the `Page+Write.swift` comment.
10. **Request and view tests**, then update the exact-list and
    whole-document pins (Test Strategy), then
    `swift format --in-place --recursive app Tests`.
11. **README**: the three edits in Files to Touch. For the handles
    paragraph, read `HandlesController`, `HandleAvailabilitiesController`
    and `Identity+Handle.swift` as merged and describe what they do; the
    five differences listed are the coordinator's, so check each against
    the code and say in the PR if one does not match.
12. **Gate:** `run-gated.sh 472 bin/check` with `CUMULUS_TEST_MONGO_URL`
    set; every suite must run, not skip. State the result in the PR body.
13. **Manual check, recorded in the PR.** Run the app against a seeded
    development database, signed out: save two posts (the buttons appear
    and show `aria-pressed="true"`; `localStorage.reading_list` holds two
    hex ids, newest first); open `/reading-list` (two cards, the
    subscribe prompt); sign in as a subscriber through the mailed link;
    on the next page `localStorage.reading_list` is gone and
    `/reading-list` shows both posts from the account, in the same order;
    toggle one off and reload. If the implementer cannot drive a browser,
    say so in the PR and leave this criterion's box unticked for the
    owner; do not report it as done.
14. **Ledger** in the cumulus worktree: tick #472 (line 499) with the
    prose-swift PR number, and comment on cumulus #515 that #472 is a
    third caller (interpretation 7). Commit messages say the work serves
    M5.

## Test Strategy

Swift Testing against a real MongoDB; no mocked driver. The Mongo suites
are `.serialized` and `.enabled` on `TestDatabase.isReachable()`, as
`LovesTests` is, and each has its own database.

**`ReadingListTestDatabase`** (support): `withApp(database:)` set up as
`LovesTestDatabase.withApp` is (the real `configureServices`, the real
`db prepare` so the indexes exist, the fixture site, a recording outbox),
dropping `ReadingListItem` too; `withConnections(_:database:_:)` as
`LovesTestDatabase.withConnections`; helpers that store an item with a
given `createdAt` through `insert`, and a batch of live posts through
`Post.insert(_:on:)`. Databases: `prose_swift_reading_list_item_test` and
`prose_swift_reading_list_test`.

Order in tests is made deterministic by storing fixture items with
explicit `createdAt` values minutes apart, never by two writes in a row
(interpretation 9).

**`ReadingListItemTests`** ("Reading list item"), the model:

- The stored indexes after `db prepare`: the pair index is unique; the
  other two exist.
- `bookmark` twice keeps one row; two identities can save one post.
- Concurrent `bookmark` of one post by one identity over 8 connections
  (a task group, as `LovesTests.concurrentLovesByOneReader`) stores one
  row and throws nothing.
- With 500 items stored (one batch insert, post ids need not exist),
  `bookmark` of a new post throws `ValidationFailed` whose full messages
  are `["Your reading list is full (up to 500 posts)"]`; `bookmark` of a
  post already among the 500 returns without error.
- `readingListPostIDs` and `readingListPosts`: newest saved first; a
  draft, a scheduled post not yet due and a deleted post's item are left
  out; a scheduled post that is due is in.
- `unbookmark` removes an item whose post is now a draft, leaves another
  identity's item for the same post, and does nothing for an id not
  saved.
- `importReadingList`: unknown, draft, not-yet-due, already-saved and
  repeated ids are skipped; the list then reads the imported ids in the
  given order, ahead of what was saved before; an empty list writes
  nothing.
- **3 saved and 499 imported** (criterion 4): 3 items stored with old
  dates, 499 live posts stored in one batch, their ids imported in a
  known order. Then 500 items are stored; the list is the first 497
  imported ids in the given order followed by the 3; the last 2 imported
  ids are not stored.
- With the list full, an import stores nothing and does not throw.
- `Post.destroy` deletes the post's reading-list items and no others.

**`ReadingListTests`** ("Reading list"), requests through `TestBrowser`,
subscribers signed in with `SubscriberBrowser`, an admin with
`AdminBrowser`. Writes are sent with `browser.jsonHeaders` and a
URL-encoded body; JSON bodies are compared as exact strings
(`{"post_ids":["…","…"]}`) with a JSON content type.

- `POST /reading-list/items`, live post: 201, the ids with the new one
  first; again: 201, one row. Works for an admin's identity.
- A draft, a post not yet due, an unknown id, `post_id=abc`, an empty
  `post_id` and no `post_id`: each 404 `{"error":"Post not found"}`,
  nothing stored.
- The 501st save: 422 `{"error":"Your reading list is full (up to 500
  posts)"}`.
- `DELETE /reading-list/items/<hex>`: 200 and the remaining ids; the
  item of a post since unpublished is removed; another reader's item
  stays; an id not saved is 200. `DELETE /reading-list/items/abc` is 404,
  not 500.
- `POST /reading-list/import` with `post_ids[]` repeated: 200, the merged
  ids in order; junk values ignored; a form body with no `post_ids[]` is
  200 and stores nothing; a request with no body is a 4xx JSON error and
  stores nothing (interpretation 8).
- Without an identity, with a valid token (a browser that loaded a page
  first): each of the three writes is 401
  `{"error":"Please sign in to continue."}` and stores nothing.
- Without a token (`AdminBrowser.cookiesOnly`), signed in: each of the
  three writes is 422 and stores nothing. With the token in
  `X-CSRF-Token` and none in the body, the same requests succeed (that is
  every success case above; say so in a comment).
- `GET /reading-list` signed in: 200, the live saved posts' cards in
  newest-saved order, no `turbo-frame`, no subscribe prompt; with nothing
  saved, the empty state. Anonymous: 200, the `reading-list` controller
  wrapper with `data-reading-list-url-value="/reading-list/posts"`, the
  frame with "Loading...", the subscribe prompt. Both carry
  `<meta name="robots" content="noindex">`.
- `GET /reading-list/posts?ids=`: the cards in the order given inside
  `<turbo-frame id="reading_list_posts" target="_top">`, with no
  `<html>`; drafts, unknown ids, junk and repeats dropped; no `ids` and
  an empty `ids` give the empty state; with 501 valid live ids the first
  500 are rendered (count `class="post-card"`).
- The meta tag: anonymous `GET /` has exactly `<meta name="reading-list"
  content="local" data-key="local">`. A signed-in subscriber with two
  saved posts, one since unpublished, has `content="account"`,
  `data-key="identity-<their identity's hex>"`, `data-post-ids` holding
  only the live id, `data-items-url="/reading-list/items"` and
  `data-import-url="/reading-list/import"`, pinned as the whole tag with
  the escaping the compiler emits. The same on a post page and on
  `/reading-list`. The admin pages have no such tag.
- Routes table (the idiom of `CommentNotificationsTests.routes`): `GET
  /reading-list`, `GET /reading-list/posts`, `POST /reading-list/items`,
  `DELETE /reading-list/items/:post_id`, `POST /reading-list/import`; the
  three writes have `checksFormToken` true and `errorFormat == .json`,
  and list `RequireIdentityJSON` among their filters.
- Scripts: the rendered importmap holds
  `"controllers/bookmark_controller":`,
  `"controllers/reading_list_controller":` and `"lib/reading_list":`;
  `lib/reading_list.js` contains `[0-9a-f]{24}`, `post_ids[]` and no
  `map(Number)`; `bookmark_controller.js` contains `postId: String`. The
  `diff` of each script against prose-rails goes in the PR body.

**`ReadingListViewTests`** ("Reading list views"), no database:

- `BookmarkButton` pinned as a whole string: `hidden`,
  `aria-pressed="false"`, `aria-label`, `title`, the three `data-…-value`
  attributes with the post's hex id, the `data-action` string, the icon
  (criterion 8).
- `ReadingListMetaTag` for local and for an account with zero, one and
  two ids.
- `ReadingListPosts` framed and unframed, with cards and empty.
- The masthead: the link is present for every theme mode, has
  `aria-current="page"` only when the requested page is `/reading-list`
  (also `/reading-list/`), and the theme toggle sits inside
  `masthead__actions` only for `visitorChoice`.

**Existing tests that change, and why none is a regression** (line
numbers at `ace1337`):

- `AdminPostsTests` "only the posts routes write a post". The list has
  the line `"DELETE /comment_notification", "POST /unsubscribe", "POST
  /admin/setup",`. Insert `"POST /reading-list/items", "DELETE
  /reading-list/items/:post_id", "POST /reading-list/import",` between
  `"DELETE /comment_notification"` and `"POST /unsubscribe"`. The
  `"PATCH /handle", "PUT /handle",` line above it stays. Three new write
  routes exist.
- `AppTests` importmap keys (the set that holds
  `"controllers/handle_check_controller"` at line 125): add
  `"controllers/bookmark_controller"`,
  `"controllers/reading_list_controller"` and `"lib/reading_list"`.
- `SeedsTests` (two strings): `, reading_list_items 0` at the end. A
  model was registered.
- `ModelDeclarationTests`: a new expectation for `ReadingListItem`'s
  three indexes.
- `LayoutTests` whole-document pin: the meta tag line after the
  `csrfMetaTags` line, and the masthead's new wrapper and link.
  `LayoutTests.render` sets `Current.readingList`.
- `PostsViewTests`: `render` sets `Current.readingList`; the whole-page
  pin gains the meta tag, the masthead lines and the button in the
  `post-detail__meta` row; the `FeaturedPost` pins gain the button.
- `ComponentTests`: the `PostCard` whole-card pin gains the button.
- Any page test that pins a whole card on the author, tag or category
  pages gains the button the same way.
  In every case the only difference is the added tag, link or button;
  check each diff says exactly that before accepting it.

No golden files (no template-compiler behaviour changes) and no generator
change. The JavaScript has no automated tests, as in Prose; step 13 is
its check. The README paragraphs have no test.

## Non-Goals

- **Any change under `../cumulus/Sources`**, pulling the shared checkout,
  or a `Resources(under: Resource)` API (interpretation 1).
- A projection or id-only query, reaching for `db.mongo`, or caching the
  ids in a cookie or on the identity to avoid the read (interpretation
  7). #515 owns that.
- Fragment caching of cards (ADR 0068; out of scope in the issue).
- Sharing lists, notes on items, a cap other than 500, a cap on how many
  ids an anonymous browser stores or an import sends.
- Pagination of `/reading-list`.
- Closing the cap race (two saves at 499 can reach 501); the issue
  accepts it.
- A monotonic timestamp for single saves, or any ordering field beyond
  `createdAt` and `_id` (interpretation 9).
- JSON request bodies or `req.json` (interpretation 2), and a JSON answer
  for the form-token failure (interpretation 3).
- `formToken: .skip` on any reading-list route.
- Refactoring `PostsController`, `TagsController`, `CategoriesController`
  or `AuthorsController` onto `PostPageCard.cards(for:on:)`, or folding
  the five card markups into one component. Follow-up issue if wanted.
- Deleting an identity's items when the identity is deleted: nothing
  deletes an identity yet (the same note `Love` carries).
- Seeding reading-list items.
- Changing any of #471's code or tests. The README paragraph about
  handles describes it; it does not alter it.
- Rewriting the scripts beyond the lines in step 9, including the
  `GET /reading-list/posts?ids=` URL (see Risks).
- Linux build or container work.

## Risks

- **Interpretation 1 is the owner's to decide** and decides whether this
  plan starts at all. Its declaration is also unbuilt; step 4 tests it
  first.
- **Other parallel ports** edit `routes.swift`, the write-route list in
  `AdminPostsTests`, the importmap key set in `AppTests`, and, when they
  add a model, the `app.cumulus.models` literal and the `seeded:` line
  (`SeedsTests`, `README.md`, `DevData.swift`, `bin/demo-m1`; the order
  of the model list is the order of the line). Add lines; whoever merges
  second concatenates.
- **An unset `Current.readingList` traps.** Every route that renders
  `Layouts.Public` is in the outer public group today, and the two test
  render scopes are named in step 3. A page added later outside that
  group must run `LoadReadingList` too.
- **`LoadReadingList` runs on every route of the public group**,
  including the three writes (which then read the list twice) and the
  post page's ActivityPub answer. It costs nothing for an anonymous
  reader and two queries for a signed-in one. Regrouping the routes to
  avoid it would re-indent the block every parallel session edits.
- **Bytes per page for a signed-in reader with a long list**
  (interpretation 7): up to 500 whole posts read on every public page
  until #515 lands.
- **The `ids=` URL is longer with hex ids.** 500 ids are about 12.5 KB
  of query string (Rails' integers: about 3 KB). The in-memory tester
  takes it; a real server and any reverse proxy in front were not
  tried, and a proxy with an 8 KB request-line limit would refuse lists
  past roughly 320 posts. Not fixed here (Non-Goals); file a follow-up
  if the deployment has such a proxy.
- **Whole-document pins move in several suites** (`LayoutTests`,
  `PostsViewTests`, `ComponentTests`). Easy to over-accept: read each
  diff.
- **The CSS cannot be checked locally**, and the manual check may run
  unstyled outside the image. The classes are Prose's, unchanged.
- **The manual check needs a browser.** See step 13.
- **The 500-row tests** insert in one batch each; do not write them as
  500 requests.
- **The shared cumulus checkout moves under you.** If another session
  pulls it mid-build, rerun the gate rather than debugging a cumulus
  compile error.

## Complexity Assessment

medium, at the upper end — no new framework API and each piece is small,
which matches the `complexity:medium` label, but there are many pieces (a
model, four controllers, two filters, a layout value, six card sites,
three scripts, CSS) and a wide test surface (500-row cases, a concurrency
test, two sign-in kinds, and whole-document pins in three existing
suites). It becomes high only if interpretation 1 is decided as a
framework gap.
