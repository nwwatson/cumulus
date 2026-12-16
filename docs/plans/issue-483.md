# Issue #483: Port: writers edit only their own posts — one post rule for the admin, the REST API and MCP

## Understanding

Prose has two roles, `admin` and `writer`
(`prose-rails/app/models/user.rb:9`), but its admin finds a post by slug
alone (`prose-rails/app/controllers/admin/posts_controller.rb:63-65`,
`set_post`; the same in `app/controllers/concerns/admin/post_scoped.rb`,
which the versions controller includes). So any writer can edit, publish or
delete any post. prose-swift ported that faithfully. The owner decided on
2026-12-15 that this is a defect: **writers change only their own posts;
admins change every post.**

The issue asks for that rule to be written once, as a named query scope on
`Post`, and used by every admin action that looks a post up to change it or
to show a page nested under it. A post that is not the writer's answers 404,
the same answer as a slug that does not exist.

**Where the code goes.** This is a port issue. All Swift lands in the
prose-swift app, in the worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-483` (branch
`issue-483-own-posts`). Nothing changes under cumulus `Sources/`. The only
cumulus changes are this plan and the ledger tick.

**What was checked against the code (prose-swift `origin/master` at
`deb6eb8`, cumulus master at `e898a5e`).**

| Claim in the issue | What the code says |
|---|---|
| `User.Role` is `admin` or `writer` | True. `app/models/User.swift:40-42`. |
| `Post.authorID` is the author's identity, indexed | True. `app/models/Post.swift:39`, `Index(\.authorID)` at :73. It holds an `Identity` id, and `User.identityID` is the matching value. |
| `Admin.PostsController` finds by slug alone in `edit`, `update`, `destroy` | True. `app/controllers/admin/AdminPostsController.swift:83,93,116`. |
| `index` lists every post | True. `Post.where()` at :41. |
| Versions use the same unscoped lookup | True. Four lookups in `app/controllers/admin/AdminPostVersionsController.swift:17,29,40,48` (index, show, create, restore). |
| Autosave (#403) uses the same lookup | True, and it is **not a separate route**. Autosave is `create` and `update` answering `Accept: application/json` (`FormOutcome`'s `json:` arm). Scoping `update` covers it. It still gets its own request test. |
| The sketch `Post.editable(by:)` compiles against Cumulus as it is | True, no gap. `Post.where()` with no conditions is `Model.where(_:)` (`cumulus/Sources/CumulusData/Model+Query.swift:7`, variadic) and is already used at `AdminPostsController.swift:41`. `Query.find(_:_:on:)` exists (`cumulus/Sources/CumulusData/Query+Terminals.swift:26`) and is already used as `Post.live.find(\.slug, slug, on:)` in `LovesController.swift:17`. `Post.where(\.authorID == identity.id)` is already written in `AuthorsController.swift:40`. `Query.find` throws `ModelNotFound`, which the app already answers as 404 (`PostVersionsTests.showFragment` pins that for a scoped query). |
| `authorID` is not in `Post.Draft` | True today. `app/models/Post+Draft.swift:15-29` has no `authorID`, and `apply(_:)` never writes it. `create` sets it from `Current.user.value.identityID` (`AdminPostsController.swift:65`). Nothing tests this. This plan adds the tests. |

**One criterion has nothing to act on, and is flagged.** The issue says "a
writer's list shows only their own posts, and the tab counts count only
those." The admin posts index has no tab counts. The tabs (All, Published,
Scheduled, Drafts) are plain links in `app/views/admin/posts/index.html`
lines 19-41, and Prose's own `admin/posts/index.html.erb` has no counts
either. The plan covers the list, under every tab and under search. It adds
no counts. If a later issue adds counts, they must be counted through
`Post.editable(by:)`.

**Parts of the issue that are for other issues.** The post dashboard (29),
AI chat and images (39, 40), the featured image (23), the REST API (36) and
MCP (37) do not exist in prose-swift yet. Each of those issues carries its
own criterion citing this one. This plan gives them the scope to call and
builds none of them.

## Milestone

M5, track B. The Prose need is owner decision 2 of 2026-12-15 ("fix the
defects") with the owner's answer the same day: writers only edit their own
posts. It is in wave 1 of `docs/issues/m5/README.md` and must land before
#463 (REST API) and #464 (MCP), which depend on it.

## ADR Coverage

No new API surface. `Post.editable(by:)` is app code in prose-swift. It is
built from Cumulus API that accepted ADRs already cover and that master
already ships: `Model.where`, `Query.where` and `Query.find` (ADR 0013, the
query API). No `/design-api` run is needed and no framework gap was found.

## Files to Touch

All paths but the last two are in the prose-swift worktree,
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-483`.

- `app/models/Post+Editable.swift` — **new.** `extension Post` with
  `static func editable(by user: User) -> Query<Post>`: `Post.where()` for
  an admin, `Post.where(\.authorID == user.identityID)` for a writer. Doc
  comment with the Rails analogue
  (`Current.user.admin? ? Post.all : Current.user.posts`) and a note that
  the API and MCP (#463, #464) call the same scope with the token's user.
- `app/controllers/admin/AdminPostsController.swift` — `index` starts from
  `Post.editable(by: Current.user.value)` instead of `Post.where()` (line
  41). `edit`, `update` and `destroy` (lines 83, 93, 116) look up with
  `Post.editable(by: Current.user.value).find(\.slug, slug, on: req.db)`.
  Update the type's and `index`'s doc comments to say whose posts are
  listed and that another writer's post is a 404. `new` and `create` do not
  change.
- `app/controllers/admin/AdminPostVersionsController.swift` — the four
  lookups (lines 17, 29, 40, 48) go through the same scope. Update the doc
  comment: this is where the port now differs from `Admin::PostScoped`.
- `Tests/AppTests/Support/AdminBrowser.swift` — two additive default
  parameters, so a test can sign in as a writer: `makeUser(… role:
  User.Role = .admin)` and `signIn(… email: String = "ada@example.com",
  role: User.Role = .admin)`. `signIn` passes both to `makeUser` and posts
  `email` to `/admin/session` instead of the literal. Every existing call
  keeps its behaviour.
- `Tests/AppTests/AdminPostsOwnershipTests.swift` — **new.** An `extension
  AdminPostsTests`, as `AdminPostsAutosaveTests.swift` is, so it shares the
  serialized suite and `AdminPostsTestDatabase`. Holds the scope test, the
  posts request tests, the index test, the autosave test, the `authorID`
  tests and the "reading stays open" test.
- `Tests/AppTests/PostVersionsOwnershipTests.swift` — **new.** An
  `extension PostVersionsTests`, sharing its serialized suite and
  `PostVersionsTestDatabase`. Holds the four versions request tests.
- `app/config/admin_posts_routes.swift` — **no change.** No route is added,
  removed or re-ordered: the rule is in the lookup, not in a filter. The
  write-route pin `AdminPostsTests.onlyThePostsRoutesWrite` therefore stays
  as it is. Listed here so the implementer does not go looking.
- cumulus `docs/issues/m5/README.md` — tick `- [ ] #483
  (57-port-writers-edit-only-their-own-posts) (before 36, 37)` (line 443).
  In the cumulus PR, not the prose-swift one.
- cumulus `docs/plans/issue-483.md` — this file, committed in the same
  cumulus PR.

## Order of Operations

0. In the prose-swift worktree, `git fetch origin && git rebase
   origin/master`. Other sessions are landing M5 work in sibling worktrees.
   If a sibling PR has already added a `role:` parameter to
   `AdminBrowser.makeUser` or `signIn`, use theirs and skip that part of
   step 4. Check that `../cumulus` (the main cumulus checkout, the path
   dependency) is on current master.
1. Add `app/models/Post+Editable.swift`. Verify: `swift build`.
2. Scope `Admin.PostsController`: `index`, `edit`, `update`, `destroy`.
   Verify: `swift build`, then `swift test --filter AdminPostsTests`. Every
   existing test must still pass unchanged, because every existing test
   signs in as an admin (`AdminBrowser.makeUser` makes `.admin`), and an
   admin's scope is every post.
3. Scope the four lookups in `Admin.PostVersionsController`. Verify:
   `swift test --filter PostVersionsTests`, unchanged and passing for the
   same reason.
4. Add the `role:` and `email:` parameters to `AdminBrowser`. Verify: the
   whole test target still builds (`swift build --build-tests`).
5. Write `AdminPostsOwnershipTests.swift` (see Test Strategy). Verify:
   `swift test --filter AdminPostsTests`.
6. Write `PostVersionsOwnershipTests.swift`. Verify: `swift test --filter
   PostVersionsTests`.
7. Mutant check, by hand, one site at a time: put one lookup back to
   `Post.find(\.slug, slug, on: req.db)` (and `index` back to
   `Post.where()`), run the two suites, confirm at least one new test
   fails, and restore it. There are eight sites: posts `index`, `edit`,
   `update`, `destroy`; versions `index`, `show`, `create`, `restore`. A
   site no test kills means a test is missing.
8. Run `bin/check` in prose-swift with MongoDB up, so the integration
   suites run rather than skip. Open the prose-swift PR, stating the
   `bin/check` result in the body.
9. After the prose-swift PR merges: a small cumulus PR that ticks #483 in
   `docs/issues/m5/README.md` and commits this plan. Run cumulus
   `bin/check` first and state the result in the PR body. The commit
   message says it serves M5.

## Test Strategy

Swift Testing, in prose-swift's `AppTests`, through the app's real routes
and a real MongoDB. Both suites are already gated with
`.enabled("MongoDB unreachable …") { await TestDatabase.isReachable() }`,
so the new tests skip cleanly when Mongo is absent. No driver is mocked.
The gate is prose-swift's `bin/check`.

**No existing test or golden changes.** Existing tests sign in as an admin
and insert posts with a random `authorID` (`Fixtures.post`,
`PostVersionsTests.post(on:)`). An admin's scope is every post, so they
pass as they are. If one fails after step 2 or 3, the scope is wrong; do
not edit the test.

**Shared setup for the new tests.** One signed-in user per test, made with
`AdminBrowser.signIn(app, db, &browser, name:, email:, role:)`, then read
back from the database to get `identityID`. "Another writer's post" is a
post whose `authorID` is a different identity's id. Create that identity
and user in the database too, so the fixture is a real second writer and
not just a random id.

Three rules apply to every "answers 404 and changes nothing" test:

- **Send a valid form token.** The signed-in `TestBrowser` sends the token
  of the last page it loaded by header. Load a page the writer may see
  (`/admin/posts`) before the write. Without it the answer would be the
  form-token 422 and the test would pass for the wrong reason.
- **Build the write's fields by hand**, as
  `AdminPostsTests.signedOutIsRedirected` does (`_method`, `title`,
  `bodyHTML`, `status`). The edit page of another writer's post is a 404,
  so its form cannot be loaded.
- **"Changes nothing" compares stored with stored.** Read the post back
  from the database before the request and again after, and compare the
  two (`Post` is `Equatable`). Do not compare against the in-memory value
  that was inserted: dates lose precision on the way through Mongo.

Each refusal test also carries a positive control in the same test or its
neighbour: the same request on the writer's own post succeeds. That proves
the 404 came from the rule.

### `AdminPostsOwnershipTests.swift` (`extension AdminPostsTests`)

- `editableScopeByRole` — "editable(by:) is every post for an admin and a
  writer's own posts for a writer". Two writers and an admin, one or two
  posts each. `Post.editable(by: admin)` returns all of them;
  `Post.editable(by: writerA)` returns exactly A's; `Post.editable(by:
  writerB)` exactly B's. Also: `Post.editable(by:
  writerA).find(\.slug, <B's slug>, on: db)` throws `ModelNotFound`, and
  the same call with A's own slug returns the post. Compare slugs sorted,
  not in database order.
- `writerCannotEditAnothersPost` — GET `/admin/posts/<other>/edit` is 404;
  the writer's own edit page is 200.
- `writerCannotUpdateAnothersPost` — the PATCH (a POST with
  `_method=patch`) is 404, the stored post is unchanged, and no
  `PostVersion` was made for it. The writer's own update is 303.
- `writerCannotDestroyAnothersPost` — the DELETE is 404 and `Post.count`
  is unchanged. The writer's own delete is 303 and removes the post.
- `adminEditsAnyPost` — signed in as an admin, on a writer's post: edit is
  200, update is 303 and the stored title changed, destroy is 303. After
  the update, the post's `authorID` is still the writer's. This matches
  Rails, where `update` never reassigns `user_id`.
- `writerIndexListsOnlyTheirOwn` — a writer with posts in each status, and
  another writer's posts in each status. `/admin/posts` shows the writer's
  titles and none of the other's. The same under `?status=published`,
  `?status=draft` and `?search=<a word both writers' posts contain>`. The
  search case matters: it proves the author filter survives `.text(_:)`.
  Then, signed in as an admin on the same data, the list shows both
  writers' posts.
- `writerAutosaveOfAnothersPostIs404` — the autosave request as the script
  sends it: a real `PATCH` to `/admin/posts/<other>` with `Accept:
  application/json` and URL-encoded fields, sent through
  `AdminBrowser.send` (the suite's `sendJSON` helper is `private` to
  `AdminPostsAutosaveTests.swift`; do not widen it). The answer is 404 and
  the post is unchanged. The same request on the writer's own post is 200
  with the saved JSON.
- `authorCannotBeSetThroughTheForm` — a writer loads the new page and
  submits its form with an extra field `authorID=<another identity's hex
  id>`. The created post's `authorID` is the writer's `identityID`. Then
  the writer updates their own post with the same extra field, and
  `authorID` is unchanged. Also assert that `Post.Draft` has no `authorID`
  property, by `Mirror(reflecting:)` over a `Draft` value's child labels,
  so adding the field later fails a test by name.
- `readingStaysOpen` — with another writer's published post in the
  database, a signed-in writer gets 200 from `/posts/<slug>` and sees its
  title on `/`, and gets 200 from `/admin/comments`. This pins that the
  rule is about changing posts, not reading them.

### `PostVersionsOwnershipTests.swift` (`extension PostVersionsTests`)

`PostVersionsTests.withSignedIn` is `private` and signs in an admin; this
file has its own small helper that signs in a writer. `Self.post(on:)`
makes a post with a random author, which serves as "another writer's
post"; the writer's own post needs `authorID` set to the writer's
`identityID` (build it as that helper does, with the author passed in).

- `writerCannotListAnothersVersions` — GET
  `/admin/posts/<other>/post_versions` is 404; the writer's own is 200.
- `writerCannotShowAnothersVersion` — GET
  `/admin/posts/<other>/post_versions/<id>` is 404 for a version that does
  exist on that post; the writer's own is 200.
- `writerCannotSaveAVersionOfAnothersPost` — POST
  `/admin/posts/<other>/post_versions` is 404 and the post has no
  versions afterwards; on the writer's own post it is 303 and makes one.
- `writerCannotRestoreAnothersVersion` — POST `…/<id>/restore` is 404, the
  stored post is unchanged and no snapshot version was made (the count of
  its versions is the same as before). On the writer's own post it is 303
  and the title is the version's.

## Non-Goals

- **No policy layer.** No `Policy` type, no `can?`-style helper, no
  `RequireOwner` filter, no protocol for "ownable" models. The issue
  rejects this by name: one rule, one model.
- **No framework change.** Nothing under cumulus `Sources/`. If something
  seems to need one, stop and file a gap in `nwwatson/cumulus`; do not
  work around it in the app.
- **No tab counts.** The index has none today (see Understanding). Do not
  add them.
- **Not the post form or editor layout** (#451) and **not visibility or
  the paywall** (#453). Do not edit `app/views/admin/posts/*.html`,
  `app/views/components/admin/post_fields.html` or `Post.Draft`. Sibling
  sessions own those files.
- **Not the M5 pages that do not exist yet**: the post dashboard, AI chat
  and images, the featured image, the REST API, MCP. Their issues cite
  this one and add their own criterion.
- **Not the admin dashboard's "recent posts" list.**
  `app/controllers/admin/DashboardController.swift:16` lists the five most
  recently updated posts of every author, each linked to its edit page
  (`app/views/admin/dashboard/show.html:17`). After this change, a writer
  who follows a link to another writer's post gets a 404. The issue's
  criteria do not name this page and the scope for this issue excludes it.
  Leave it, and say so in the prose-swift PR body so the owner can decide
  on a follow-up issue (scope the list with `Post.editable(by:)`).
- **Not comment moderation.** `AdminCommentsController` is unchanged; the
  issue says so.
- **No role changes and no admin-only pages.** Settings, categories,
  tiers, comps and tokens become admin-only in their own issues.
- **No change of a post's author**, no collaborators, no migration or
  backfill. Every stored post already has an `authorID`.
- **Do not widen `private` test helpers** in `AdminPostsAutosaveTests.swift`
  or `PostVersionsTests.swift`, and do not move existing tests.
- **Do not update prose-swift's `CLAUDE.md`** ledger pointer (it still
  names `m2/README.md`); that is a separate chore.

## Risks

- **Parallel sessions.** Other worktrees are changing the admin posts
  controller's neighbours and may also touch `AdminBrowser.swift`. The
  edits here are one line per lookup and two default parameters, so a
  conflict is small, but rebase before opening the PR (step 0) and again
  before merge.
- **A test that passes for the wrong reason.** A missing form token gives
  422, and an unknown slug gives 404 with or without the rule. The three
  rules and the positive controls in Test Strategy, plus the mutant check
  in step 7, are what guard against this. Do not skip step 7.
- **`Current.user` traps when unset.** Both controllers already read
  `Current.user.value` and both sit inside the `RequireAuthentication`
  group in `app/config/routes.swift`. Do not call `Post.editable(by:
  Current.user.value)` from anything outside that group, and do not read
  `Current.user` inside `Post.editable(by:)` itself: it takes the user as
  an argument so the API and MCP can pass the token's user.
- **`authorID` versus `User.id`.** `Post.authorID` holds an `Identity` id.
  The scope must compare it with `user.identityID`, never `user.id`. The
  scope test with real users catches a mix-up, because the two ids differ.
- **The dashboard link** described in Non-Goals is a visible rough edge
  for writers until a follow-up scopes that list.
- **Text search with an author filter** is an ordinary Mongo query (`$text`
  plus another condition) and needs no new index, but it is only proven by
  the search case in `writerIndexListsOnlyTheirOwn`; keep that case.

## Complexity Assessment

low — one four-line scope and eight one-line lookup changes in two
controllers, with no new routes, views, framework API or data change; most
of the work is the request tests. (The issue is labelled
`complexity:medium`; the label fits the whole rule across the admin, API
and MCP, of which only the admin part exists to change today.)

## Review Follow-ups

The review of prose-swift#42 found nothing blocking. Its non-blocking
findings were fixed as follows, with the owner's approval:

- cumulus #456, #450, #466 and #467 now each carry a criterion citing #483:
  their pages find the post through `Post.editable(by:)`, and a writer gets
  404 on another writer's post. #456 also takes the admin dashboard's
  "recent posts" list, which links writers to edit pages that answer 404.
- `writerIndexListsOnlyTheirOwn` checks the Scheduled tab too.
- The branch was rebased onto prose-swift master after #38 and #39 merged,
  and `bin/check` ran again against a private MongoDB.
