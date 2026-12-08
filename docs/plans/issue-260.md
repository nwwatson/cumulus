# Issue #260: Gap: a `Resources` member whose param value is `new` is unreachable — `/posts/new/edit` is 404

## Understanding

A `Resources` that declares both `new` and `edit` registers `GET <base>/new`
as a literal. Vapor's trie takes that literal and never backtracks to
`:param`, so `GET <base>/new/edit` is 404 and a member whose value is `new`
cannot be edited. The design is settled in
`docs/adr/0037-resources-new-edit-alias.md` (accepted; extends ADR 0010 §3 and
ADR 0027 decision 1 — read it first). The fix: when both `new` and `edit` are
declared, `Resources.collect` also registers an all-literal, unlisted
`GET <base>/new/edit` whose handler runs `edit` with the fixed raw value
`"new"` (`P("new")` nil → 404), behind the same filters. Nothing changes for
the app developer. The issue's `## Acceptance Criteria` section is the
contract; it also asks for a companion prose-swift change that deletes the
`Slug.reserved` workaround.

Note: the ADR was renumbered from 0036 to **0037**. The issue body still says
"ADR 0036"; every reference the implementer writes (doc comments, tests, PR
body) says ADR 0037.

Facts verified on this branch (6703635):

- `Resources.collect`'s local `add(method, suffix, role, handler)` already
  gives an unlisted row when `role` is `nil` (`listed: role != nil`), and
  computes `expectedPlaceholders` and `parameter` from whether `suffix`
  contains `.parameter(param)`. A suffix of two constants with a `nil` role is
  therefore exactly the row the ADR wants: `expectedPlaceholders` 0,
  `parameter` nil, `listed` false. No change to `add` or `PendingRoute` fields
  is needed.
- `Cumulus+Routes.swift` `routes(_:)` appends an unlisted route's
  `(method, path)` to `HiddenRoutesKey`; `RouteValidation.validate` checks
  duplicates across listed rows, hidden rows and the new table by placeholder-
  erased shape. `posts/new/edit` and `posts/:/edit` are different shapes, so
  the alias does not collide with the `edit` row, and a hand-written
  `Get("posts/new/edit", …)` (same table or a later `routes(_:)` call) throws
  `RouteError.duplicate(method: "GET", path: "/posts/new/edit")`.
- Two existing tests pin the old behaviour and must change (Test Strategy).

## Milestone

M2 (admin CRUD; epic #19's ledger, `docs/issues/m2/README.md` line 136). The
Prose need: the admin posts table (`resources :posts, param: :slug` under
`namespace :admin`) with a post titled "New!", whose slug is `new`; Rails
serves `/admin/posts/new/edit`, and prose-swift carries a `Slug.reserved`
rule Prose does not have (found in the #218 review).

## ADR Coverage

ADR 0037 (`docs/adr/0037-resources-new-edit-alias.md`, accepted). No new
app-developer-facing API: the table and `editPath(_:)` are unchanged.

## Files to Touch

cumulus (this worktree):

- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — `RouteHandler` gains a
  member shape that takes a fixed raw value instead of a placeholder name;
  both shapes share one body. Update the `routeTable` doc comment to name the
  alias as a second kind of unlisted route.
- `Sources/CumulusCore/Routing/Resources.swift` — `collect` adds the alias
  row when `new != nil && edit != nil`. Doc comments: the type's summary, the
  initializer's "`/new` always means `new`, never a param" sentence, and
  `editPath(_:)`.
- `Sources/CumulusCore/Routing/RouteDefinition.swift` — `PendingRoute.listed`
  doc ("False only for the POST handler that exists just for `_method`") names
  the alias too.
- `Sources/CumulusCore/Routing/RouteError.swift` — the `///` on `.duplicate`
  names the alias beside the `_method` POST (doc only; `description` is
  unchanged, see Non-Goals).
- `Tests/CumulusCoreTests/CRUDRoutesTests.swift` — new stubs/tables and
  tests; two existing tests updated.
- `Tests/CumulusCoreTests/RouteErrorTests.swift` — duplicate tests for a
  hand-written `Get` at the alias path (same table, and a second
  `routes(_:)` call).
- `Tests/CumulusCoreTests/RoutePathTests.swift` — only if the
  `editPath("new")` pin fits better beside the other helper pins than in
  `CRUDRoutesTests` (implementer's choice; one place).
- `.claude/skills/cumulus-conventions/SKILL.md` — the routes bullet near line
  474 ("Literal segments beat parameters … the router never backtracks") gains
  one clause for the exception (ADR 0037). It does not otherwise state a
  "new shadows the member" rule.
- `docs/issues/m2/README.md` — tick the #260 box (line 136).
- `.claude/agent-memory/issue-planner/project_port_admin_posts_facts.md`,
  `project_routes_dsl_facts.md` — already updated by the planner; stage them
  by explicit path (agent memory is versioned on purpose).

prose-swift (`~/Projects/full-stack-vapor/prose-swift`, master at 3bed45b,
own branch and draft PR):

- `app/models/Post+Write.swift` — remove `Slug.reserved`, its rule, its use
  in the slug loop, and the doc sentences.
- `Tests/AppTests/AdminPostsTests.swift` — remove the three reserved-slug
  tests; add one test that the slug `new` works.
- `README.md` — remove the "A slug cannot be `new`" bullet (lines 168–171).

Not touched: `Resource.swift`, `MethodOverride.swift`, `RouteTableCommand.swift`,
`RouteEntry.swift`, the CLI scaffold templates and goldens, `docs/adr/*`
(the ADR and the pointers in 0010/0027/README already landed in 6703635).

## Order of Operations

### cumulus

1. **`RouteHandler` (Cumulus+Routes.swift ~151–165).** Refactor `member` so
   one body does constraint → `P(raw)` → 404 → `RequestScope.run { filters;
   action }`, parameterised by how the raw value is obtained. Suggested shape:
   an inner `member(raw: @escaping @Sendable (Request) -> String?,
   constraint:filters:action:)`; the existing
   `member(placeholder:constraint:filters:action:)` keeps its signature and
   calls it with `{ $0.parameters.get(placeholder) }`; a new
   `member(fixed: String, filters:action:)` calls it with `{ _ in fixed }` and
   a nil constraint. Existing callers (`Resources`, `Get`) must not change.
   Parsing stays inside the handler, before the scope and the filters, so an
   unparseable fixed value is a 404 with no filter run — the same order as
   any member route. Verify: `swift build`, existing `CumulusCoreTests` green.
2. **`Resources.collect` (Resources.swift ~146–158).** After the `edit` row,
   add: if `new != nil`, and `edit` is non-nil, `add(.GET, [.constant("new"),
   .constant("edit")], nil, RouteHandler.member(fixed: "new", filters:
   filters, action: edit))`. `nil` role ⇒ unlisted; constant-only suffix ⇒
   `expectedPlaceholders` 0 and `parameter` nil. Add a short comment citing
   ADR 0037 decision 1 (why only GET, why only this one path).
3. **Doc comments** (same commit as step 2):
   - `Resources` type doc: one paragraph — a member whose value is `new` has
     no `show` URL (`/posts/new` is the form), but with `new` and `edit` both
     declared `GET /posts/new/edit` reaches `edit` with `"new"` (ADR 0037);
     Rails reaches it by fall-through.
   - Initializer doc: replace "`/new` always means `new`, never a param" with
     wording that keeps that fact and adds the `/new/edit` exception and that
     it is not a `routeTable` row.
   - `editPath(_:)`: note `editPath("new")` is `/posts/new/edit` and is
     served.
   - `routeTable`: "except the POST handlers that exist only for `_method`
     and the `GET <base>/new/edit` alias (ADR 0037 decision 2)".
   - `PendingRoute.listed`: false for the `_method` POST handler and for the
     `new/edit` alias.
   - `RouteError.duplicate`: add that a resource with `new` and `edit` also
     takes `GET <base>/new/edit`.
4. **Tests** (Test Strategy). Run
   `swift test --filter CumulusCoreTests`.
5. **Skill**: one clause in `.claude/skills/cumulus-conventions/SKILL.md`
   (~line 474): the one exception is inside a `Resources` with `new` and
   `edit`, where `GET <base>/new/edit` is `edit("new")` (ADR 0037).
6. **Ledger**: tick #260 in `docs/issues/m2/README.md`.
7. `swift format` (repo `.swift-format`), then `bin/check`; state the result
   in the PR body. The CLI generator does not change, so the
   `CUMULUS_GENERATOR_BUILD=1` run is not required. No Linux-only surface
   (no paths, no Glibc); a container probe is not required.
8. Commit on `issue-260-new-edit-alias` (imperative subject; body says M2),
   staging explicit paths including the plan and the two memory files.

### Companion: prose-swift

How prose-swift sees cumulus: `Package.swift` line 8 is
`.package(name: "cumulus", path: "../cumulus")` — a **path** dependency on
the **main cumulus checkout** (`~/Projects/full-stack-vapor/cumulus`), not on
this worktree. That checkout is on `master`, 5 commits behind origin, and
does not have this branch's code. To test against the branch, after step 8:

- in the main checkout: `git checkout --detach issue-260-new-edit-alias`
  (detached, because the branch is checked out in the worktree; the checkout's
  only local change is the untracked `.claude/worktree-backups/`), run
  prose-swift's tests, then `git checkout master` again. Do not leave the
  main checkout detached.
- Alternative that leaves the main checkout alone: copy prose-swift to a
  scratch directory and point line 8's `path:` at this worktree. Never commit
  that edit.

Mongo must be running: `AdminPostsTests` skips without it, and a skipped
suite proves nothing here.

9. Branch in prose-swift (e.g. `cumulus-260-drop-reserved-slug`) from master
   3bed45b.
10. `app/models/Post+Write.swift` — restore the pre-f98ce6c shape of these
    spots and keep everything else from that commit:
    - lines 33–35: delete the paragraph "The last rule refuses a slug in
      ``Slug/reserved`` … see ``Slug/reserved``." and its blank `///` line.
      On line 30 the wording "so a custom rule adds the second message
      itself" may stay or go back to "the last rule"; both are true again.
    - lines 46–48: delete the second `.custom { … "is reserved" }` rule.
    - lines 52–54: doc back to "adding `-1`, `-2`, … while another post has
      it. Rails analogue: …" (drop "or it is reserved (the title "New!" gets
      `new-1`)").
    - line 65 and lines 71–77: delete `slugIsTaken(on:)` and its doc, and put
      the query back in the loop:
      `while try await Post.where(\.slug == slug, \.id != id).exists(on: write.db) {`.
      (A single `await` in a `while` condition compiles; the helper existed
      only because of the `||`.)
    - lines 128–137: delete `Slug.reserved` and its doc comment. `Slug`
      keeps `format` and `formatMessage`.
11. `Tests/AppTests/AdminPostsTests.swift` lines 559–612 — delete the
    `// MARK: The reserved slug` block: `reservedTitleGetsASuffix`,
    `reservedSlugIsRefused`, `everyLiteralBesideTheSlugIsReserved`. In its
    place add one test (MARK "The slug `new`"), using the file's existing
    `withSignedIn`, `create`, `update` and `AdminBrowser.get` helpers:
    - create with title "New!" → 303, `location == "/admin/posts/new/edit"`,
      `Post.find(\.slug, "new", on: db).title == "New!"`;
    - `GET /admin/posts/new/edit` → 200 and the body has
      `<form id="post_form" action="/admin/posts/new" method="post">` (the
      edit form, not the new form);
    - `update(app, "new", &browser) { $0["title"] = "Newer" }` → 303 and the
      stored title changed (the `_method` POST to `/admin/posts/new`);
    - `GET /admin/posts/new` is still the new-post form (its form action is
      `/admin/posts`).
    This test fails against cumulus master (404 on the GET) and passes on the
    branch, which is what makes "passes against this branch" a real check.
12. `README.md` lines 168–171 — delete the "A slug cannot be `new`" bullet.
13. `grep -rn "reserved" app Tests README.md` must show only the footer's
    "All rights reserved" lines and the `unreserved` character sets.
14. `swift test` in prose-swift with the main cumulus checkout detached at
    the branch (see above); commit; open a **draft** PR that links cumulus
    #260 and says which cumulus commit it was tested against. It merges only
    after the cumulus PR does. Restore the main checkout to `master`.

## Test Strategy

Swift Testing, `Tests/CumulusCoreTests`, in the style of `CRUDRoutesTests`
(`withAdminRoutes`, `RouteLog`, `Note` filters, `app.testing().test`). No
goldens, no Mongo, no generator build.

New stubs/tables in `CRUDRoutesTests.swift`:

- `Admin.ThingsController` gains `new(_:)` and `edit(_:id: Int)` (existing
  tables that use it name only `update`/`destroy`, so they are unaffected).
- `private enum TypedEditRoutes`: `Group(before: Note("A")) { Resources(new:
  Admin.ThingsController.new, edit: Admin.ThingsController.edit) }`.
- `private enum NewWithoutEditRoutes`: `Resources(param: "slug", new:
  Admin.PostsController.new, show: Admin.PostsController.show)`.
- `DeepRoutes.posts` (edit only, no `new`) already exists for the
  "without `new`" case.

New cases in `@Suite("CRUD routes")`:

1. *alias reaches edit behind its filters, inside a namespace* —
   `AdminRoutes`: `GET /admin/posts/new/edit` → 200, body `edit new`,
   `log.all == ["A", "B", "edit new"]`. Also `PlainAdminRoutes`:
   `GET /posts/new/edit` → `edit new`.
2. *`/new` is still the form* — the existing `newOutranksTheParam` covers it;
   keep it unchanged.
3. *no alias without `new`* — `DeepRoutes`: `GET /admin/blog/posts/new/edit`
   → `edit new` (through `:slug`), and
   `app.routes.all.map(\.description)` does not contain
   `"GET /admin/blog/posts/new/edit"`.
4. *no alias without `edit`* — `NewWithoutEditRoutes`: `GET /posts/new/edit`
   → 404, empty log, and `app.routes.all` has exactly the two listed routes.
5. *a param type that cannot parse `new` is a 404 before any filter* —
   `TypedEditRoutes`: `GET /things/new/edit` → 404 with `log.all.isEmpty`;
   `GET /things/7/edit` → log `["A", "edit 7"]`; `GET /things/new` → the form.
6. *the alias is served but is not a row* — extend
   `theAdminTableRegistersTheExpectedRows`: the `rows` literal is unchanged
   (that is the "`cumulus routes` output unchanged" proof), `served` contains
   `"GET /admin/posts/new/edit"`, and `served.count == rows.count + 2`
   (was `+ 1`).
7. *`editPath("new")`* — `AdminRoutes.posts.editPath("new").description ==
   "/admin/posts/new/edit"` and `PlainAdminRoutes.posts.editPath("new")` →
   `"/posts/new/edit"`.
8. *HEAD* (optional, one line beside `headReachesANewGETRoute`):
   `HEAD /admin/posts/new/edit` → 200.

In `RouteErrorTests.swift` (style of `aHiddenHandlerTakesItsPath` /
`aHiddenHandlerIsTakenInASecondCall`):

9. *a hand-written `Get` at the alias path in the same table throws* — a
   private table with `Resources(param: "slug", new:, edit:)` (from
   `Admin.PostsController`) and `Get("posts/new/edit", HealthController.show)`
   → `RouteError.duplicate(method: "GET", path: "/posts/new/edit")`;
   `app.routes.all.isEmpty`, `routeTable.isEmpty`.
10. *…and in a second `routes(_:)` call* — register the resource table, then
    a table holding only the `Get` → the same error; `routeTable.count == 2`,
    `app.routes.all.count == 3`. This is the pin that the alias went into the
    hidden list.

Existing tests that change, and why it is not a regression:

- `CRUDRoutesTests.aSlugOfNewLosesOnlyItsGETPages` asserts the 404 this issue
  removes. Rename it (e.g. "a slug of new loses only its show page") and
  assert `GET /admin/posts/new/edit` → `edit new` behind `A`, `B`; keep its
  `DELETE /admin/posts/new` half. ADR 0037 is the authority for the flip.
- `theAdminTableRegistersTheExpectedRows`: `+ 1` → `+ 2` (case 6).

Checked and unaffected: every other `app.routes.all` pin
(`MethodOverrideTests` 175/209, `RoutesTests` 465, `RouteErrorTests`
172/184/213/232) uses a table with no `Resources` that has both `new` and
`edit`; `CumulusFixtures` has none either; the scaffold goldens do not pin
Vapor's route list or `/new/edit`.

Mutants worth running once (suite-filtered): drop the `new != nil` half of
the condition (case 3's `routes.all` pin must fail); drop the `edit` half is
a compile error; pass a role instead of `nil` (case 6 fails); skip the
filters in the fixed handler (case 1's log fails).

prose-swift: step 11's test, plus the whole existing suite, against the
branch with Mongo up.

## Non-Goals

- **`Resource` (singular)** — it has no param, so `GET <name>/new` and
  `GET <name>/edit` never shadow each other. `Resource.swift` is not touched.
- No alias for any other method or path: `PATCH`/`PUT`/`DELETE <base>/new`
  and the `_method` POST already work; `GET <base>/new` stays the form; no
  `show`-of-`new` URL.
- No alias when `new` and `edit` are declared by **two separate**
  `Resources` values for the same controller (e.g. `Resources(new:)` beside
  `Resources(param:, edit:)`). The ADR's rule is "a `Resources` that declares
  both"; the split form stays shadowed. Do not teach `routes(_:)` to detect
  it.
- No change to `RouteError.duplicate`'s `description` (the `_method` hint is
  keyed on POST; a GET hint keyed on a `/new/edit` suffix would be false for
  two hand-written routes). Doc comment only. A follow-up issue can ask for a
  hint if a developer trips on it.
- No `cumulus routes` row, flag or footnote for the alias; no change to
  `RouteEntry` or `RouteTableCommand`.
- No routing-kit backtracking, custom responder, or general "literal
  collides with param" detection (ADR 0037 Rejected, ADR 0010 §3).
- No nested-resource handling (ADR 0037 "Not covered").
- No edits to ADR 0037, 0010 or 0027.
- In prose-swift: do not touch the other f98ce6c changes (cleaning-order
  tests, `clearingTheSlugGivesItBack`, `PlainText`, the oracle README), and
  do not add transliteration or any other slug rule.

## Risks

- **Stale references to "ADR 0036"** in the issue body and in commit
  9e74ccc's old message; the file and the pointers in 0010/0027/README say
  0037. Write 0037 everywhere.
- **The main cumulus checkout is shared.** Detaching it for the prose-swift
  run affects any other session using `../cumulus`; do it briefly and restore
  `master`. It is also 5 commits behind origin/master — the branch contains
  those commits, so prose-swift is tested against newer framework code than
  its master was; a failure unrelated to slugs would come from there.
- **An `Int`/`ObjectId` `Resources` with `new` and `edit` now reserves
  `GET <base>/new/edit`** for a route that always 404s, so a hand-written
  `Get` there is refused at boot. ADR 0037 accepts this (decision 1); every
  scaffolded app gets the hidden route. Nothing pins Vapor's route count in
  the generator tests, but `CUMULUS_GENERATOR_BUILD=1 swift test --filter
  CumulusCLITests` is the check if anyone doubts it.
- **Swift 6.2.4 type-checking** of the `RouteHandler` refactor: keep the
  shared body a plain generic static function with explicit closure types
  (no `some`/`any` conversions); the existing `member` is already that shape.

## Complexity Assessment

low — about fifteen lines in two source files reusing the existing
unlisted-route path, doc-comment edits, roughly ten test cases, and a
mechanical revert in prose-swift.

## Amendment 1 (review of #271, non-blocking finding 1)

**Problem.** The alias handler (`RouteHandler.member(fixed:…)`) passes `"new"` to the action but leaves `req.parameters` empty, because the route is all literals. A before filter or action that reads `req.parameters.get("<param>")` gets nil at `<base>/new/edit` but `"new"`-equivalent values at `<base>/:param/edit`. The alias should be indistinguishable from the `:param/edit` route.

**Change.**
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift`: `member(fixed:…)` also takes the placeholder name, and before the filters run it calls `req.parameters.set(placeholder, to: fixed)`, so filters and the action see the same parameter as on `:param/edit`. The 404-before-filters order for an unparseable value stays.
- `Sources/CumulusCore/Routing/Resources.swift`: pass `param` at the alias call site.
- `docs/adr/0037-resources-new-edit-alias.md` decision 1: replace "with the member value fixed to `"new"` and not read from `req.parameters`" with wording saying the value is fixed to `"new"` and also set as `req.parameters[<param>]`, so filters see what they see on `:param/edit`. (This ADR is accepted but unmerged and on this PR.)
- Doc comment on `member(fixed:…)` states this.

**Test.** In `Tests/CumulusCoreTests/CRUDRoutesTests.swift`, a before filter (or extend an existing test filter) that records `req.parameters.get("<param>")`: at `<base>/new/edit` it records `"new"`, the same as `<base>/hello/edit` records `"hello"`. It must fail before the change.

**Out of scope.** Finding 2 (duplicate-error hint) is not changed.
