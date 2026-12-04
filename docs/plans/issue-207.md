# Issue #207: Routes: CRUD verbs on Resources, Namespace + Resources(in:), method override

## Understanding

Today the routes DSL can only serve GET. `Resources` takes `index:` and
`show:`, and there is no way to put a route under `/admin`. Prose's admin
needs to create, edit and delete posts and to sign in and out, so this
issue adds:

1. **Five more actions on `Resources`**: `new`, `create`, `edit`, `update`,
   `destroy`, with Rails' verbs and paths.
2. **`Namespace("admin")`**, a value passed as `in:` to `Root`, `Resources`
   and the new `Resource`. It prefixes both the served path and the path
   helpers.
3. **A singular `Resource("session", …)`** for a thing with one copy. It has
   no `:param` and its name is written out.
4. **Helpers** `newPath()` and `editPath(_:)`.
5. **`FormOutcome`**, the only thing `create`, `update` and `destroy` may
   return: `.redirect(to:)` answers 303 with `Location`, `.invalid(page)`
   answers 422 with the page.
6. **Method override**: a browser form can only POST, so a POST whose
   URL-encoded body carries `_method=patch|put|delete` reaches `update` or
   `destroy`.
7. **`cumulus routes`** shows the new rows.

ADR 0010 (§1, §5) and ADR 0027 (decisions 1, 2, 4) govern. Where the issue
body and ADR 0027 differ, ADR 0027 wins (it says so in its Consequences).
Two differences matter:

- The issue lists the actions as "index, show, new, …". Swift requires
  arguments in declaration order, so the declared order is ADR 0027's:
  **`index, new, create, show, edit, update, destroy`**. Existing calls
  (`index:` then `show:`) keep compiling.
- The issue's sample wraps routes in `Group(before: StartFormToken())`.
  That filter is #210's. Tests here use stub filters.

### What was probed while planning (2026-12-03)

A scratch SwiftPM package (Vapor 4.122.1, routing-kit 4.9.3, Swift 6.4.2,
macOS, warnings as errors) mimicked the new initializers and served real
requests through Vapor. **Not probed: Linux / Swift 6.2.4.** The
implementer confirms there (step 12). Results the plan relies on:

| Fact | Result |
|---|---|
| Is the body collected before our handler runs? | Yes, always. Vapor's `app.on` defaults to `body: .collect`, so `req.body.data` is already set (or nil when there is no body). No `await` is needed to read `_method`. |
| How large can it be? | On a real server a body over `app.routes.defaultMaxBodySize` (16 KB) is refused with **413 by Vapor before our handler, so before any filter**. The in-memory tester (`app.testing()`) hands over a body of any size (40 KB reached the handler). Raising the limit is #208. |
| `req.headers.contentType == .urlEncodedForm` | True for `application/x-www-form-urlencoded`, with `; charset=UTF-8`, and in any letter case. False for JSON, multipart and a missing header. |
| `req.content.decode(T.self, as: .urlEncodedForm)` with `struct { let _method: String? }` | `_method=delete` gives `"delete"`. No `_method` gives nil. `_method=a&_method=b` gives `"b"` (last wins, as Rack). `_method=` gives `""`. `%5Fmethod=delete` gives `"delete"`. `_method=+delete+` gives `" delete "` (not trimmed). Bare `_method`, `_method[]=x`, and a malformed body (`%zz=`) **throw**. A nil body throws an `Abort`. |
| `req.content.get(String?.self, at: "_method")` | Also reads JSON bodies. **Do not use it.** |
| `_method` in the query string of a POST | Not seen by the body decoder. |
| Router: `GET /posts/new` vs `GET /posts/:slug` | The literal wins. `GET /posts/new/edit` is a 404 (no backtracking). `HEAD /posts/new` reaches the GET handler. |
| Router: other verbs at `/posts/new` | Each verb has its own subtree, so `POST`, `PATCH`, `PUT` and `DELETE /posts/new` reach the member handler with slug `new`. Only the GET pages of a post called `new` are unreachable. |
| All call shapes below compile | `Resources(in:param:…six actions…)`, all seven, the three M1 shapes unchanged, `Resources(in:new:create:)` (no member action), `Resources(create:)`, `Resources(update:)` with an `Int` param, `Resource("session", in:new:create:destroy:)`, `Root(in:…)`, `Root(…)`. Controllers nested in `enum Admin`, a method named `new`. |
| A write action that returns a page | Compile error: `cannot convert value of type '… async throws -> some AsyncResponseEncodable' to expected argument type '… async throws -> FormOutcome'`. Same shape when it returns `String`, and for member actions. |
| Are the new names free (ADR 0023)? | `Namespace`, `Resource` and `FormOutcome` each fail with `cannot find type` in a file importing only Foundation and Vapor (`Request` resolved as the control). No clash in MongoKitten's checkouts. |
| prose-swift today | Builds against this worktree, unchanged, with the recipe in step 13 (163 s cold). |

### Open questions (planned defaults; a human confirms before or at review)

ADR 0027 says the override handler "has not been prototyped; #207 tests
it". These points are not decided by ADR 0010 or 0027. The plan picks a
default for each so the work can proceed. **None is settled.** Each default
is one small branch in `MethodOverride.swift` plus its test rows, so a
different ruling is cheap.

1. **When is `_method` read: before or after the filters?** Default:
   **before**. Order is: read `_method` (400 or 404 stops here, no filter
   runs) → param check → filters → action. Reasons: Rails resolves the
   method before any `before_action`; ADR 0010 §2 already says a 404 runs
   no filter; ADR 0029 §7 puts #210's token check "before `_method` is
   read" and "before filters run", which fits this order. The alternative
   (filters first) would hide 400/404 from signed-out visitors but would
   run filters for requests that end in a routing 404.
2. **Does a plural `POST /posts` (create) look at `_method`?** ADR 0027
   says the handler sits "at the path that serves `update` or `destroy`",
   which for a plural resource is only `/posts/:param`. Read literally,
   `POST /posts` with `_method=delete` would **create a record**. Default:
   **every POST a resource registers uses the same rule.** At `/posts`:
   no `_method` → create; `patch`/`put`/`delete` → 404 (no such action at
   that path); unknown → 400. This matches the acceptance criterion's
   wording ("a POST carrying …") and Rails. It goes slightly beyond the
   ADR's sentence, so it is flagged.
3. **Letter case.** ADR 0027 writes `patch`, `put`, `delete` in lowercase.
   Rack upcases the value. Default: **ASCII case-insensitive**
   (`DELETE`, `Delete` work). No trimming: `" delete "` is unknown.
4. **Bodies that are not URL-encoded** (multipart, JSON, no
   `Content-Type`). The criterion says "form body" and ADR 0027 decision 3
   is URL-encoded only for M2. Default: **`_method` is not read; the
   request is treated as having none.** So a multipart POST to
   `/posts/:slug` is a 404, and to a singular path with `create` it is a
   create. Rack reads `_method` from multipart too; M5's uploads (an edit
   form with a file) will need that and should file a follow-up. The
   `X-HTTP-Method-Override` header, which Rack also honours, is ignored.
5. **What counts as "unknown" (400)?** Default, the literal reading:
   anything that is present and is not `patch`, `put` or `delete`. That
   includes `post`, `get`, the empty string (`_method=`), a padded value,
   and a body the decoder cannot read `_method` from (bare `_method`,
   `_method[]=x`, malformed escapes). Rack ignores unknown values instead.
6. **Which actions does the singular `Resource` take?** The issue needs
   `new`, `create`, `destroy`. ADR 0027 decision 2 speaks of `Resource`
   serving `update`, so the default is Rails' six: **`new, create, show,
   edit, update, destroy`** (no `index`). If the ruling is "only what
   Prose M2 uses", drop `show`, `edit`, `update` and `editPath()`.
7. **What does `.invalid(…)` accept?** ADR 0027 says "some rendered page".
   Default: **`Rendered<Page>` only**, the value `render(…)` returns.
8. **Table rows.** `update` is two rows (PATCH, then PUT), as in
   `rails routes`. Rows within one resource follow the label order
   (`index, new, create, show, edit, update, destroy`), so M1 tables
   print exactly as before.
9. **The controller column for namespaced controllers.**
   `Admin.PostsController` prints as `PostsController`, the same as the
   public one. The path column tells them apart. Default: leave it.
10. **No validation of `Namespace("…")` or `Resource("…")` names.** They
    are literal path segments, split on `/`. A name starting with `:` is
    not rejected. Default: document it, add no new `RouteError` case.

Decisions the human confirms are recorded in the PR body. Accepted ADRs
are not edited (docs/adr/README.md); if a ruling needs a permanent record,
that is a separate "extends 0027" chore.

## Milestone

**M2** (docs/PRD.md §5: "write and publish a post through the Swift
admin"). The Prose need is `prose-rails/config/routes.rb:71–74, 88`:
`namespace :admin` with `root "dashboard#show"`, `resource :setup`,
`resource :session` and `resources :posts`, plus the sign-out and
post-delete buttons that post `_method=delete`. #216 and #218 (the port)
cannot be written without it.

## ADR Coverage

Covered. No `/design-api` run is needed.

- **ADR 0010** §1 (the seven roles, Rails' verbs and paths), §5
  (`Namespace` as a value, `Resources(in:)`), §6 (the route table), §7
  (helpers on the route value).
- **ADR 0027** decision 1 (`Resource`, `in:` on `Root`/`Resources`/
  `Resource`, `newPath()`, `editPath(_:)`), decision 2 (`_method` in the
  router), decision 4 (`FormOutcome`, 303 and 422).
- **ADR 0023/0024** (public type names): the three new names were probed
  free; `PublicTypeNameTests` scans `Sources/CumulusCore` and pins them
  automatically once they exist.

The ten open questions above are gaps inside decision 2 and small
spellings. They do not add API beyond what the ADRs name.

## Files to Touch

**CumulusData overlap: none in `Sources/CumulusData`.** Two files under
`Tests/CumulusDataTests` change, because the compile-fail harness for the
whole package lives there (one new fixture, one new test function). If
#204 also edits `CompileFailTests.swift`, expect a trivial merge conflict.

New source files:

- `Sources/CumulusCore/Routing/Namespace.swift` — `public struct
  Namespace: Sendable` holding literal path segments; `init(_ name:
  String)`.
- `Sources/CumulusCore/Routing/Resource.swift` — the singular `public
  struct Resource<C: Controller>: RouteContent` with `path()`,
  `newPath()`, `editPath()`.
- `Sources/CumulusCore/Routing/MethodOverride.swift` — internal: reads
  `_method` from a request, and builds the one POST handler that picks
  `create`, `update` or `destroy`.
- `Sources/CumulusCore/FormOutcome.swift` — `public struct FormOutcome:
  AsyncResponseEncodable, Sendable` with `.redirect(to:notice:alert:)` and
  `.invalid(_:)`. Beside `Rendered.swift`, since it is a response type.

Changed source files:

- `Sources/CumulusCore/Routing/Resources.swift` — the initializer gains
  `in:`, `new:`, `create:`, `edit:`, `update:`, `destroy:`; the
  `where P == String` overload gains `in:`, `new:`, `create:` and makes
  `index:` optional; new helpers `newPath()`, `editPath(_:)`; paths gain
  the namespace prefix; `collect(into:)` registers the new rows and the
  hidden POST handler.
- `Sources/CumulusCore/Routing/Root.swift` — `init` gains a leading
  `in namespace: Namespace? = nil`; path and helper use it.
- `Sources/CumulusCore/Routing/RouteDefinition.swift` — `PendingRoute`
  gains `listed: Bool` (false for the hidden POST handler); doc comments
  on `RouteContent` name the new values.
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — `routes(_:)`
  registers every pending route but adds a `RouteEntry` only for listed
  ones, and remembers hidden ones in app storage so a second
  `routes(_:)` call still sees them as taken; `RouteValidation.validate`
  takes those into account.
- `Sources/CumulusCore/Routing/RouteError.swift` — the `.duplicate`
  description gains a note for POST (see step 6); doc comment updated.
- `Sources/CumulusCore/Routing/RouteEntry.swift` — doc comments only
  ("`.GET` for every M1 route", the list of roles).
- `Sources/CumulusCore/Routing/RouteTableCommand.swift` — doc comment
  only. The formatter already sizes the method column from the data.
- `Sources/CumulusCore/Controller.swift` — doc comment: write actions
  return `FormOutcome`.

Tests:

- `Tests/CumulusCoreTests/CRUDRoutesTests.swift` (new) — stub controllers
  in an `enum Admin`, the admin route tables, verb/path/precedence
  request tests, the route-table unit test.
- `Tests/CumulusCoreTests/MethodOverrideTests.swift` (new) — the override
  matrix.
- `Tests/CumulusCoreTests/FormOutcomeTests.swift` (new) — 303 and 422.
- `Tests/CumulusCoreTests/RoutePathTests.swift` — helper cases for
  namespaces, `newPath()`, `editPath(_:)`.
- `Tests/CumulusCoreTests/RouteErrorTests.swift` — duplicates that involve
  a hidden POST handler; second `routes(_:)` call.
- `Tests/CumulusCoreTests/RouteTableCommandTests.swift` — a second golden
  for the admin table; the `entry` helper takes a method.
- `Tests/CumulusDataTests/CompileFail/routes-write-action-returns-page.swift`
  (new) — the compile-fail fixture.
- `Tests/CumulusDataTests/CompileFailTests.swift` — one test for that
  fixture; the header comment lists it.

Docs:

- `.claude/skills/cumulus-conventions/SKILL.md` — the "Controllers and
  routing" bullets that say "M2 adds the other five", "Namespaces (M2)"
  and "Branching render-vs-redirect is an M2 gap" are rewritten to
  describe what now exists.
- `docs/issues/m2/README.md` — tick **only** the `#207` box.

Not touched, on purpose: `Sources/cumulus/Routes.swift` (its help text
stays true), `Sources/cumulus/AppTemplate/**`, `Sources/CumulusFixtures/**`,
`Get.swift`, `Group.swift`, every existing test's expectations, any ADR.

## Order of Operations

Run every test command with
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_207`.
Nothing in this issue needs MongoDB; the variable keeps the rest of the
suite off other sessions' databases. Tests that need Mongo skip when it
is not running.

0. `git fetch origin && git rebase origin/master`. Run
   `swift build --build-tests` once: a fresh worktree has no `.build`,
   and the compile-fail harness needs one.

1. **`Namespace`.** A `Sendable` struct that stores
   `name.split(separator: "/")` as strings. Document: Rails analogue
   `namespace :admin`; segments are literal; ADR 0010 §5 explains why it
   is a value and not a block. It is **not** `RouteContent`.
   Verify: `swift build`.

2. **`FormOutcome`.** Two static factories:
   - `redirect(to: RoutePath, notice: String? = nil, alert: String? = nil)`
     → `Response(status: .seeOther)` with `Location` set to
     `path.description`, no body. Store `notice` and `alert` as internal
     properties; they have no effect until #209 (say so in the doc
     comment).
   - `invalid<Page: Template>(_ page: Rendered<Page>)` → encode the page
     as `Rendered` does, then set the status to 422 whatever status
     `render` was given.
   Document the Rails analogues (`redirect_to …, status: :see_other`;
   `render :new, status: :unprocessable_entity`) and why a plain page is
   refused (Turbo treats a 200 answer to a form as an error, ADR 0027
   decision 4).
   Verify: `FormOutcomeTests` (step 9) can be written first.

3. **`Root(in:)`.** Add `in namespace: Namespace? = nil` as the first
   parameter. `path()` and the registered segments become the namespace's
   segments (`/admin`). `Root(PostsController.index)` must still compile.
   Do **not** change the action parameter from `some` to `any` (#168 is
   #208's).

4. **`Resources`: the seven roles.** Declared order:
   `in:, param:, index:, new:, create:, show:, edit:, update:, destroy:,
   file:, line:`. `index`, `new`, `show`, `edit` take
   `… async throws -> any AsyncResponseEncodable`; `create`, `update`,
   `destroy` take `… async throws -> FormOutcome`. Collection actions are
   `(Request)`, member actions `(Request, P)`. The `where P == String`
   overload becomes `in:, index:, new:, create:` with all three optional.

   Rows, in this order (existing `index` → `show` order is unchanged):

   | Role | Method | Path | Listed |
   |---|---|---|---|
   | index | GET | `/posts` | yes |
   | new | GET | `/posts/new` | yes |
   | create | POST | `/posts` | yes |
   | show | GET | `/posts/:param` | yes |
   | edit | GET | `/posts/:param/edit` | yes |
   | update | PATCH | `/posts/:param` | yes |
   | update | PUT | `/posts/:param` | yes |
   | destroy | DELETE | `/posts/:param` | yes |
   | (override) | POST | `/posts/:param` | **no**, only when `update` or `destroy` is declared |

   With a namespace, every path starts with its segments.

   Helpers: `path()` → `/posts` (debug assert becomes "has `index` or
   `create`", because the create form posts there); `path(_:)` unchanged;
   `newPath()` → `/posts/new` (debug assert: has `new`); `editPath(_:)` →
   `/posts/<encoded>/edit` (debug assert: has `edit`). All prefixed by
   the namespace. The asserts follow ADR 0010 §7.

5. **`MethodOverride` (internal).** Two pieces.

   *Reading the value*, a pure function of the request:
   - If `req.headers.contentType != .urlEncodedForm`, or `req.body.data`
     is nil → **none**. Never read the query string or a header.
   - Otherwise decode `struct { let _method: String? }` with
     `req.content.decode(_:as: .urlEncodedForm)`. A thrown error →
     **unknown**. Nil → **none**.
   - Lowercase the value (ASCII). `patch` or `put` → **update**;
     `delete` → **destroy**; anything else, including `""` → **unknown**.

   *The POST handler* for one path. It is given up to three already-built
   handlers (`create`, `update`, `destroy`), each of which is the normal
   `RouteHandler.collection`/`.member` closure (param check → one
   `RequestScope` → filters → action). It does only this:

   ```
   none     → create handler, or throw Abort(.notFound) if there is none
   update   → update handler, or 404
   destroy  → destroy handler, or 404
   unknown  → throw Abort(.badRequest)
   ```

   It calls exactly one of them, so filters run exactly once and inside
   one scope, and a 400 or 404 runs no filter. Keep the whole decision in
   this one function: #210 will put its token check at the top of it.

   Where it is registered:
   - plural `POST /posts`: only when `create` is declared; listed as the
     `create` row; handlers = `(create, nil, nil)`.
   - plural `POST /posts/:param`: when `update` or `destroy` is declared;
     **not listed**; handlers = `(nil, update, destroy)`.
   - singular `POST /session`: when any of `create`, `update`, `destroy`
     is declared; listed as the `create` row if `create` is declared,
     otherwise not listed; handlers = `(create, update, destroy)`.

   Direct `PATCH`, `PUT` and `DELETE` requests go to their own
   registrations and never consult `_method`. GET never does either,
   because no GET route uses this handler.

6. **Hidden handlers still take their path.** In `routes(_:)`:
   - register every pending route with Vapor;
   - append a `RouteEntry` only when `listed` is true;
   - store the hidden ones (method and display path) under a second
     private storage key;
   - pass both lists to `RouteValidation.validate` as "already taken", so
     a later table cannot reuse `POST /posts/:slug`.
   The duplicate check inside one table already sees hidden routes,
   because it runs over `registrar.routes`.

   `RouteError.duplicate`'s description, for POST only, becomes:
   `POST /posts is declared twice (a resource with update or destroy also
   answers POST at its path, for _method)`. Without the note the message
   would say "declared twice" to someone who wrote one `create` and one
   `destroy`. The case and its payload do not change.

7. **`Resource` (singular).** `init(_ name: String, in: Namespace? = nil,
   new:, create:, show:, edit:, update:, destroy:, file:, line:)`. Every
   action is a collection action `(Request)`; `create`, `update`,
   `destroy` return `FormOutcome`. Rows:

   | Role | Method | Path |
   |---|---|---|
   | new | GET | `/session/new` |
   | create | POST | `/session` (the override-aware handler) |
   | show | GET | `/session` |
   | edit | GET | `/session/edit` |
   | update | PATCH, PUT | `/session` |
   | destroy | DELETE | `/session` |

   Helpers: `path()`, `newPath()`, `editPath()`. The controller column
   comes from `C`; the path comes from `name`, never from the controller.
   Doc comment: Rails analogue `resource :session`; the name is written
   out because Cumulus has no singularizer (ADR 0027 decision 1).

8. **Doc comments** in `RouteEntry.swift`, `RouteTableCommand.swift`,
   `RouteDefinition.swift`, `Controller.swift`. Every new public symbol
   gets `///` with its Rails analogue (CLAUDE.md).

9. **Tests** (see Test Strategy). Write the request tests against the
   in-memory tester, as `RoutesTests` does.

10. **Compile-fail fixture** and its test (see Test Strategy).

11. **Docs**: rewrite the three skill bullets; tick `#207` in
    `docs/issues/m2/README.md` in the same commit.

12. **Gates.** `swift format --in-place --recursive Sources Tests`, then
    `bin/check`. The CLI generator and template do not change, so the
    generator build is not required. **Linux**: CI is off, so run
    `swift test --filter CumulusCoreTests` and
    `swift test --filter "Compile-fail fixtures"` in a `swift:6.2-noble`
    container on its own filesystem (pipe `git archive "$(git write-tree)"`
    into the container; a worktree cannot be cloned inside one). This is
    the first time the new initializers, the diagnostic wording and the
    three type names meet Swift 6.2.4 and Linux Foundation. If the
    diagnostic differs there, pin only the part both toolchains share.

13. **Build prose-swift against this branch, without changing it or the
    main cumulus checkout.** prose-swift is at
    `/Users/nwwatson/Projects/full-stack-vapor/prose-swift`; its
    `Package.swift` depends on `.package(name: "cumulus", path:
    "../cumulus")`, the *main* checkout. Do not edit that line and do not
    switch the main checkout's branch (other sessions are using it).
    Instead build a throwaway copy whose `../cumulus` is this worktree:

    ```sh
    W=/Users/nwwatson/Projects/full-stack-vapor/cumulus/.claude/worktrees/issue-207-crud-routes-def452
    T="$(mktemp -d /private/tmp/prose-207.XXXXXX)"   # probed under /private/tmp
    mkdir "$T/prose-swift"
    ln -s "$W" "$T/cumulus"
    git -C /Users/nwwatson/Projects/full-stack-vapor/prose-swift archive HEAD | tar -x -C "$T/prose-swift"
    swift build --package-path "$T/prose-swift" --build-tests
    rm -rf "$T"
    ```

    `git archive` only reads prose-swift. The build writes only inside
    `$T` (checked: the worktree stayed clean). Expected result: **builds
    with no change to prose-swift**, because every changed initializer
    only gained parameters with defaults. Put the last line of the build
    output in the PR body. If it fails, that failure is the compile error
    the criterion asks for: report it in the PR and list the edit
    prose-swift needs; do not push to prose-swift from this issue.

## Test Strategy

Swift Testing throughout. Request tests use `withApp` and
`app.testing().test(…)`, with a `RouteLog` as in `RoutesTests.swift`, so
each test can assert which filters and which action ran. New stub
controllers live in `enum Admin { … }` so their names do not collide with
the stubs `RoutesTests.swift` already declares in the same test module,
and so the suite proves that `Admin.PostsController` gives the segment
`posts`. Write actions return `.redirect(to: RoutePath)` built from the
table's own helpers. Spell the table type with its module where a test
file also imports Vapor (`Vapor.Routes` exists).

**`CRUDRoutesTests`** (suite "CRUD routes")
- *Route table (unit):* the admin table (`Root(in:)`, a seven-action
  `Resources(in:param:)`, a `Resource(in:)` with new/create/destroy inside
  nested `Group`s) produces exactly the expected rows: method, path,
  controller, action, filters, parameter. The hidden POST is **not** in
  `routeTable` but **is** in `app.routes.all`.
- *Each verb reaches its action* (parameterised): GET index, GET new,
  POST create, GET show, GET edit, PATCH update, PUT update, DELETE
  destroy; the same for the singular resource; `GET /admin` for the root.
- *`new` outranks the param* (the criterion's pinned ordering):
  `GET /admin/posts/new` runs `new`, not `show` with slug `new`. One
  `Resources` always registers `new` before `show`, so also prove the
  order does not matter: a second table lists
  `Resources(param: "slug", show: …)` and then `Resources(new: …)` for the
  same controller (same segment, different paths, so no duplicate), which
  registers `show` first. Also pin `GET /admin/posts/new/edit`
  → 404, and `DELETE /admin/posts/new` → `destroy` with `new` (documents
  that only the GET pages are shadowed).
- *Absent actions:* a resource with only `index` and `create` answers 404
  to `GET /posts/new`, `PATCH /posts/x`, `DELETE /posts/x`,
  `POST /posts/x`.
- *Namespace:* the same resource with and without `in:` serves at
  `/admin/posts` and `/posts`; a two-segment namespace works.
- *Filters:* a write action behind nested groups logs
  `["A", "B", "action"]`; a throwing filter stops `create`.
- *Typed param on a write action:* `PATCH /things/abc` with an `Int`
  param is a 404 and runs no filter.
- *HEAD* on a new GET route is 200.

**`MethodOverrideTests`** (suite "Method override"). One parameterised
test over rows of (path, content type, body) → (status, action that ran,
filter log). Rows, for a plural resource with all actions:

| Request | Expect |
|---|---|
| POST member, `_method=delete` | destroy; filters once |
| POST member, `_method=patch` | update |
| POST member, `_method=put` | update |
| POST member, `_method=DELETE` | destroy |
| POST member, `title=x&_method=patch` | update |
| POST member, `_method=patch&_method=delete` | destroy (last wins) |
| POST member, `Content-Type` with `; charset=UTF-8` | honoured |
| POST member, no `_method` | 404, no filter |
| POST member, no body | 404, no filter |
| POST member, `_method=bogus` / `post` / `get` / empty / `+delete+` | 400, no filter |
| POST member, bare `_method`, `_method[]=delete`, `%zz=` | 400, no filter |
| POST member `?_method=delete`, body `title=x` | 404 (query ignored) |
| POST member, JSON `{"_method":"delete"}` | 404 |
| POST member, multipart with `_method` | 404 |
| POST member, `_method=delete`, no `Content-Type` | 404 |
| POST collection, no `_method` | create |
| POST collection, `_method=delete` | 404, **create did not run** |
| POST collection, `_method=bogus` | 400 |
| GET member `?_method=delete` with a `_method=delete` body | show; destroy did not run |
| POST `/posts/new`, no `_method` | 404 |

Further cases:
- a resource with `update` only: `_method=delete` → 404; with `destroy`
  only: `_method=patch` → 404;
- a resource with neither: `POST /posts/x` → 404 and `app.routes.all` has
  no POST at that path;
- singular: no `_method` → create; `_method=delete` → destroy;
  `_method=patch` with no `update` → 404; a singular resource with only
  `destroy`: plain POST → 404, `_method=delete` → destroy, and no POST
  row in `routeTable`;
- "the chosen action runs behind its usual filters": the log for an
  override equals the log for the direct `DELETE`;
- a `Forbid` filter around the resource: `_method=delete` → 403, action
  did not run; `_method=bogus` → 400 and the filter did not run (pins
  open question 1).

Do not write a 413 test here: the in-memory tester does not enforce the
body limit, and the limit is #208's.

**`FormOutcomeTests`** (suite "FormOutcome"), following
`RenderedTests`' setup:
- `.redirect(to:)` → status 303, `Location` equals the path including an
  encoded segment and a query string, empty body;
- `notice:`/`alert:` do not change the response;
- `.invalid(render(page))` → 422, `text/html; charset=utf-8`, body is the
  rendered page; `.invalid(render(page, status: .ok))` and
  `status: .created` are still 422;
- through a route: a `create` returning each outcome gives 303 and 422
  over HTTP.

**`RoutePathTests`** — `path()`, `path(_:)`, `newPath()`, `editPath(_:)`
with and without a namespace, percent-encoding in `editPath`, the
singular helpers, `Root(in:).path()`.

**`RouteErrorTests`**
- a `Resource("posts", destroy:)` beside a `Resources` whose `create`
  serves `POST /posts` → `.duplicate(method: "POST", path: "/posts")`,
  nothing registered, and the description contains the `_method` note;
- two tables: the first declares a resource with `destroy`, the second
  tries a route that needs `POST /posts/:slug` → `.duplicate`; proves
  hidden handlers survive across `routes(_:)` calls;
- a singular and a plural resource that share a path → `.duplicate`;
- a plural resource and a root catch-all `Get(":slug", …)` with a
  different placeholder name boot cleanly (different verbs and positions
  never conflict); two resources under one namespace with different
  `param:` names boot cleanly.
  Never write a test that would reach Vapor's own `precondition`.

**`RouteTableCommandTests`** — the "golden". Keep
`formatsTheProseTable` byte-for-byte: it proves M1 output did not move.
Add `formatsTheAdminTable` with a hand-built entry list and the exact
expected lines, including `POST`, `PATCH`, `PUT`, `DELETE`, the
`/admin/...` paths and the wider method column, and assert no hidden row
and no trailing spaces. The `entry` helper gains a `method` parameter
defaulting to `.GET`. `NewCommandTests`' regex for the generated app
(`^GET  /\s+PagesController …`) stays valid: that app is GET-only.

**Compile error** ("returning a plain page is a compile error"). Use the
repo's existing mechanism: a fixture handed to `swiftc -typecheck` by
`CompileFailTests`. `routes-write-action-returns-page.swift` declares a
controller whose `create` returns `some AsyncResponseEncodable` and one
`// COMPILE-FAIL` line passing it as `create:`. The test names
`"to expected argument type"` and `"async throws -> FormOutcome'"`. The
harness also typechecks the file without that line, warnings as errors,
which is the positive control (so the fixture must also contain a valid
resource whose write actions return `FormOutcome`). The fixture must be
format-clean (`bin/check` lints `Tests/` recursively). Do not add a
fixture for "mixing two controllers": its diagnostic has no stable
wording.

**Existing tests that change:** none in expectation. `RoutesTests`,
`RouteErrorTests`' current cases, `FixtureAppTests` and the Prose golden
must pass untouched; that, plus the prose-swift build, is the evidence
that no existing route changed at runtime. `PublicTypeNameTests` will
start probing `Namespace`, `Resource` and `FormOutcome` on its own.

No golden template files and no MongoDB tests are involved.

## Non-Goals

- **#208:** `req.form`, the `Abort.redirect(to: RoutePath)` overload,
  raising the body limit, a 413 test, and #168 (`Root`/`Get` accepting
  `any`). `Root` and `Get` keep `some AsyncResponseEncodable`.
- **#209:** flash. `notice` and `alert` are stored and do nothing.
- **#210:** `StartFormToken`, the token check, `Group(formToken:)`. Leave
  only the single decision function it will hook into.
- `Get(in:)`, `Post(…)` or any free-standing non-GET route value. Not in
  either ADR.
- Nested resources, shallow routes, `member`/`collection` routes (the
  issue's Out of scope).
- Reading `_method` from multipart, JSON, the query string or
  `X-HTTP-Method-Override`.
- A `path:` override on `Resources`, a singularizer, or deriving the
  singular name from the controller.
- A `middleware:` argument on `Group` (ADR 0029 §7 closes that).
- Changing the controller column to a qualified name, or adding a
  helper-name column.
- Validating namespace or resource names; new `RouteError` cases.
- Phantom types that make `newPath()` a compile error when `new` is not
  declared (ADR 0010 §7 rules it out).
- Moving or generalising the compile-fail harness out of
  `CumulusDataTests`.
- Editing `Sources/CumulusData`, the app template, `CumulusFixtures`,
  prose-swift, or any accepted ADR.
- Ticking any box in `docs/issues/m2/README.md` other than `#207`.

## Risks

- **The ten open questions.** If a ruling differs from a default, the
  change is confined to `MethodOverride.swift`, `Resource.swift` and
  their test rows.
- **Hidden routes and existing assumptions.** One existing test asserts
  `app.routes.all` equals `routeTable` for the M1 table. That stays true
  there, but is false for any table with `update` or `destroy`. Do not
  "fix" that test by listing the hidden row.
- **Overload resolution.** The `where P == String` overload now has every
  action optional, so `Resources()` compiles and serves nothing. The
  probe showed all M1 shapes still resolve on 6.4.2; 6.2.4 is unprobed.
  If an M1 shape becomes ambiguous on Linux, restore a required
  parameter rather than adding a third overload.
- **The diagnostic wording** is pinned from one toolchain.
- **A parallel edit of `CompileFailTests.swift`** by #204.
- **Body size.** `_method` is decoded from the whole collected body, and
  `req.form` (#208) will decode it again. At 16 KB this is nothing; #208
  should keep it in mind when it raises the limit.
- **`new` as a slug.** A post whose slug is `new` loses its GET pages but
  can still be updated or deleted by a direct request. ADR 0027 accepts
  this; the tests document it.
- **Names with `:`** in a `Namespace` or `Resource` are registered as
  literals but shown like placeholders in the table.
- **prose-swift copy.** The recipe builds prose-swift's committed `HEAD`.
  If prose-swift has unmerged local work, build that separately.

## Complexity Assessment

**high** — about four new public types and a seven-role initializer are
routine, but the override handler is new routing behaviour with a large
decision table, hidden registrations change how boot validation and the
route table relate, and ten points need a human ruling.

## Review follow-ups (PR #229)

The review found nothing blocking. Two of its notes are done on the same PR:

- **Compile-fail coverage.** `routes-singular-write-action-returns-page.swift` adds a second fixture. It pins the singular `Resource` and a write slot other than `create` (`destroy`). Loosening that parameter to `any AsyncResponseEncodable` was tried, and the new test failed as it should.
- **Multipart `_method`.** Filed as #230 under M5. There is no M5 checklist yet (later milestones stay coarse, per docs/PLAN.md), so no box was added to the M2 one.

Left as is: the order when a bad param and an unknown `_method` arrive together (400 wins), and a resource declared with no actions, which compiles and serves nothing.
