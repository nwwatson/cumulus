# Issue #514: Routes: NestedResource gains show (ADR 0064 decision 2), pulled by #456

## Understanding

`NestedResource` (a singular resource under a member of a `Resources`) serves
only `create` (POST) and `destroy` (DELETE). The #456 port needs Rails'
`resources :posts do resource :dashboard, only: [:show] end`, so the type
gains one labelled optional argument, `show:`, served at
`GET <parent base>/:<parent param>/<name>`, and `path(_:)` must work for a
resource that has only `show`.

The call #456 will make (its plan, "Files to Touch", `admin_posts_routes.swift`):

```swift
static let adminPostDashboard = NestedResource("dashboard", under: adminPosts,
    show: Admin.PostDashboardController.show)
```

`adminPosts` is `Resources(in: admin, param: "slug", …)`, so `Q` is `String`
and the route is `GET /admin/posts/:slug/dashboard`. `show` takes no option
that `create`/`destroy` do not take; there is none on this type.

**One interpretation to flag: the parameter is typed `-> any
AsyncResponseEncodable`, not `-> some`.** The issue body writes "`(Request,
Q) -> some AsyncResponseEncodable`". That is the shape of the app's action,
and such an action is accepted. The initializer parameter itself is spelled
`any`, exactly as every other optional read action in the DSL is:
`NestedResources.index`/`show` (ADR 0064 decision 1 writes `any`),
`Resources`, `Resource`. Reasons:

- An optional argument defaulting to `nil` cannot be an opaque (`some`)
  parameter: when the argument is left out there is nothing to infer the
  hidden generic from. A `some` spelling would need a second initializer in
  which `show` is required.
- The issue's note about `Get` keeping a `some` and an `any` initializer
  apart applies to `Get`/`Root`/`PostRoute`, whose action is a required
  positional argument. `Resources` has only `any` initializers on master
  (the note is mistaken about `Resources`). Prose already passes
  `some`-returning actions to `any` parameters
  (`NestedResources(under: adminPosts, …, index: Admin.PostVersionsController.index, …)`),
  and its Dockerfile carries the #194 workaround
  (`-Xswiftc -no-whole-module-optimization`) for Swift 6.2.4.
- Nothing existing changes shape, so no existing call site becomes a new
  `some`→`any` conversion.

No Prose source file is named by the issue, and none is needed: the Rails
behaviour is one `resource :dashboard, only: [:show]` line and the framework
design is ADR 0064 decision 2. The Rails controller is #456's to port.

## Milestone

M5, track C. Pulling need: Prose's per-post dashboard at
`/admin/posts/:slug/dashboard` (#456 step 8, which waits for this and does
not use a `Get(...)` workaround).

## ADR Coverage

ADR 0064 decision 2 (`docs/adr/0064-nested-resource-and-nested-member.md`):
"`show`, `update` and the rest are added, as labelled optional arguments,
when a port pulls them." No `/design-api` run. The ADR gets a dated
in-place note (see Files to Touch); that is the repo's existing form for
recording that a provided-for addition landed (`*Amended 2026-12-16 (#435): …*`
in ADR 0040), not a change to a decision.

## Final public signatures

In `public struct NestedResource<C: Controller, Q: LosslessStringConvertible & Sendable>: RouteContent`:

```swift
public init<Parent: Controller>(
    _ name: String,
    under parent: Resources<Parent, Q>,
    create: (@Sendable (C) -> @Sendable (Request, Q) async throws -> FormOutcome)? = nil,
    show: (@Sendable (C) -> @Sendable (Request, Q) async throws -> any AsyncResponseEncodable)? = nil,
    destroy: (@Sendable (C) -> @Sendable (Request, Q) async throws -> FormOutcome)? = nil,
    file: String = #fileID, line: Int = #line
)

public func path(_ parent: Q) -> RoutePath   // unchanged signature
```

Label order is `create:`, `show:`, `destroy:` (Rails' order, the order
`Resource` and `NestedResources` use). Existing calls (`create:`,
`destroy:`, or both) compile unchanged. One initializer, no overload.

## Files to Touch

- `Sources/CumulusCore/Routing/NestedResource.swift` — add the stored
  `let show: (@Sendable (Request, Q) async throws -> Response)?`; add the
  `show:` parameter and bind it with `RouteHandler.bind($0, to: controller)`
  (the existing `bind<C, P>(… -> any AsyncResponseEncodable …)` overload in
  `Cumulus+Routes.swift`, the one `NestedResources.index` uses); `path(_:)`
  asserts `create != nil || show != nil || destroy != nil`; `collect` adds
  the GET row; doc comments updated (below).
- `Tests/CumulusCoreTests/NestedRoutesTests.swift` — two stub controllers, one
  new private route table, new test cases (Test Strategy).
- `docs/adr/0064-nested-resource-and-nested-member.md` — two dated notes,
  nothing else edited: at the end of decision 2, `*Amended <date> (#514):
  `show` is added, pulled by #456: `show:` between `create:` and
  `destroy:`, `(Request, Q) -> any AsyncResponseEncodable`, at `GET
  <parent base>/:<parent param>/<name>`; `path(_:)` asserts that any of
  the three is declared.*`; and directly after the `cumulus routes` block,
  a note carrying the new row:
  `GET     /admin/posts/:slug/dashboard    PostDashboardController#show    …  String`.
- `.claude/skills/cumulus-conventions/SKILL.md` — the routes paragraph near
  line 604 says `NestedResource("love", under: posts, create:, destroy:)` —
  `(Request, Q) -> FormOutcome`; add that `show:` is a GET returning a
  rendered page, with the `dashboard` example.
- `docs/issues/m5/README.md` — add the checklist box under "Wave 2",
  directly above the `#456` line, ticked in the same PR:
  `- [x] #514 — Gap: `NestedResource` gains `show` (ADR 0064 decision 2), found planning #456 (before 29)`.
  In the dependency table, the row `| 29 | #456 | #454, #455, #480 |`
  becomes `| 29 | #456 | #454, #455, #480, #514 |`.
- `docs/plans/issue-514.md` — this plan.

Not touched, checked: `RouteEntry.swift` (its `action` doc already lists
`show` for a `NestedResource` row), `RouteDefinition.swift`,
`MethodOverride.swift`, `Cumulus+Routes.swift`, `RouteTableCommand.swift`,
the CLI and generators, `docs/adr/README.md`.

## Order of Operations

1. `NestedResource.swift`, code:
   - stored property and init parameter as in "Final public signatures";
   - `path(_:)` assertion widened to include `show`;
   - in `collect`, the existing nested `member(_:)` helper already turns a
     `(Request, Q) -> Response` into a handler that 404s an unparseable
     parent before any filter; use it for `show`. Emit rows in the order
     `Resource.collect` uses: `POST create`, then `GET show`, then `DELETE
     destroy`, then the unlisted `_method` POST (only when `create == nil &&
     destroy != nil`, unchanged). The GET goes through the local `add(.GET,
     "show", handler)`; it is not wrapped in `MethodOverride`. A show-only
     resource registers exactly one route.
2. `NestedResource.swift`, doc comments:
   - type summary: "`create`, `show` and `destroy` routes under the
     parent's member path";
   - the paragraph "It serves `POST` (create) and `DELETE` (destroy) …
     Both actions take the parent's value, `(Request, Q) -> FormOutcome`"
     becomes three actions: `show` at `GET`, `(Request, Q) -> any
     AsyncResponseEncodable` (an action declared `-> some
     AsyncResponseEncodable` is accepted), no form token; `create` and
     `destroy` as today;
   - replace "Only `create` and `destroy` exist; the other actions are
     added when a port needs them." with "`new`, `edit` and `update` do not
     exist; they are added when a port needs them (ADR 0064 decision 2).";
   - init comment: add "`show` at `GET`";
   - add the dashboard declaration as a second example line, with Rails
     analogue `resource :dashboard, only: [:show]` /
     `post_dashboard_path(post)`.
3. Tests (Test Strategy). `swift test --filter NestedRoutesTests`.
4. ADR 0064 notes, SKILL.md, ledger box and dependency row.
5. `swift format` on the two Swift files, then `bin/check`; state its
   result in the PR body.

## Test Strategy

Swift Testing, in the existing suite `NestedRoutesTests`
(`Tests/CumulusCoreTests/NestedRoutesTests.swift`), same idioms as its
neighbours: `withAdminRoutes`, `Note("A")`, `req.adminLog`,
`formTokenBrowser`/`formTokenHeaders`. No Mongo, no goldens.

Stubs (top level, names are free in the test module; return **concrete
types only**, per the file's header comment about Swift 6.2.4):

```swift
struct PostDashboardController: Controller {      // show only, Int parent
    func show(_ req: Request, draftID: Int) async throws -> String   // logs and returns "dashboard \(draftID)"
}
struct BookmarksController: Controller {          // all three, String parent
    func create(_ req: Request, slug: String) async throws -> FormOutcome   // logs "bookmark \(slug)", redirects to NestedRoutes.posts.path(slug)
    func show(_ req: Request, slug: String) async throws -> String          // logs and returns "bookmarked \(slug)"
    func destroy(_ req: Request, slug: String) async throws -> FormOutcome  // logs "unbookmark \(slug)"
}
```

New private table (a new table, so the exact-row pins of `NestedRoutes` and
`EdgeNestedRoutes` do not move):

```swift
private enum SingularShowRoutes: RouteDefinition {
    static let dashboard = NestedResource(
        "dashboard", under: NestedRoutes.drafts, show: PostDashboardController.show)
    static let bookmark = NestedResource(
        "bookmark", under: NestedRoutes.posts, create: BookmarksController.create,
        show: BookmarksController.show, destroy: BookmarksController.destroy)
    static var body: some RouteContent {
        CumulusCore.Group(before: Note("A")) { dashboard; bookmark }   // one per line
    }
}
```

Cases:

1. `nestedSingularShowAlone` — "a show-only singular resource serves GET
   with the parent's value, and has a path".
   - `SingularShowRoutes.dashboard.path(4).description == "/admin/drafts/4/dashboard"`
     (debug build: proves the assertion accepts show-only).
   - `GET /admin/drafts/4/dashboard` with no token headers → 200, body
     `"dashboard 4"`, log `["A", "dashboard 4"]`.
   - `GET /admin/drafts/x/dashboard` → 404, log unchanged (404 before the
     filter).
   - With `formTokenBrowser` headers: `POST`, `DELETE`, and `POST` with
     body `_method=delete` to `/admin/drafts/4/dashboard` → 404 each, log
     unchanged (no write route was registered).
   - `app.routes.all.map(\.description).filter { $0.hasSuffix("/dashboard") }
     == ["GET /admin/drafts/:id/dashboard"]`.
2. `nestedSingularShowRows` — exact `routeTable` rows for the table, in the
   suite's `routeTableRows` format:
   ```
   GET /admin/drafts/:id/dashboard PostDashboardController show Int false
   POST /posts/:slug/bookmark BookmarksController create String true
   GET /posts/:slug/bookmark BookmarksController show String false
   DELETE /posts/:slug/bookmark BookmarksController destroy String true
   ```
   This pins the role, the parameter column, the row order and that the
   GET does not check the form token.
3. `nestedSingularShowWithWrites` — "show combines with create and
   destroy". `GET /posts/first/bookmark` (no token) → 200 `"bookmarked
   first"`; `POST` with browser headers → 303; `DELETE` → 303; `POST` with
   `_method=delete` → 303; log is `["A", "bookmarked first", "A", "bookmark
   first", "A", "unbookmark first", "A", "unbookmark first"]`; and
   `SingularShowRoutes.bookmark.path("a b").description ==
   "/posts/a%20b/bookmark"`.

Mutants these kill: show bound to the wrong verb or wrapped in
`MethodOverride` (cases 1, 2); assertion not widened (case 1 traps); show
registered without the parent parse (case 1's 404); adding show breaking
the `_method` POST (case 3); row order (case 2).

No existing test changes. The existing `routeTableRows`,
`nestedSingularRoutesAndPath` and `oneActionNestedResource` must pass
untouched; if one needs an edit, the change has altered create/destroy
behaviour and is wrong.

Gate: `bin/check`. The CLI generator is not touched, so
`CUMULUS_GENERATOR_BUILD=1` is not needed.

## Non-Goals

- No `some` overload of the initializer and no switch of any existing
  parameter between `some` and `any` (see Understanding). If #456 hits the
  Swift 6.2.4 hang in a release build despite its Dockerfile flag, that is
  a separate issue against #194's workaround, not a reason to add an
  overload here.
- No `new`, `edit` or `update` on `NestedResource`, no `editPath`, no
  `acceptingUploads`: no port pulls them.
- No change to `NestedResources`, `NestedMember`, `Resource`, `Resources`,
  `MethodOverride`, `RouteEntry` or the `cumulus routes` format.
- No exit test for the `path(_:)` assertion on a resource with no action
  (the existing assertion has none either).
- No rewrite of ADR 0064's decision text or its Prose sample; two dated
  notes only.
- No prose-swift change: the dashboard route, controller and view are #456.
- No refactor to share `collect` code between `NestedResource` and
  `Resource`.

## Risks

- **Swift 6.2.4 (Linux) hang, #194.** A `-> some` action over a module type
  passed to an `any` parameter hangs `swift-frontend` in the same file (debug,
  private types) or under WMO (release). This plan adds no such conversion
  inside cumulus: the test stubs return `String`. Do not write a test
  controller that returns `render(…)` or any `some`. CI is off, so if the
  implementer wants Linux proof, build `CumulusCoreTests` in a
  `swift:6.2-noble` container from `git archive` with a timeout; it is not
  required for a change that mirrors `NestedResources.index`.
- **Not compiled by the planner.** The worktree had no `.build`; the
  signature was not probed. It reuses, type for type, the binding
  `NestedResources.index` already uses (`(C) -> (Request, Q) -> any
  AsyncResponseEncodable` through `RouteHandler.bind`), so a surprise is
  unlikely. If `bind` is reported ambiguous between its `any
  AsyncResponseEncodable` and `FormOutcome` overloads, give the closure
  passed to `show.map` an explicit result type rather than changing `bind`.
- **Label order is source-visible.** Swift requires labelled arguments in
  declaration order, so a call must write `create:` before `show:` before
  `destroy:`. Existing calls have no `show:` and are unaffected.
- **prose-swift depends on the main cumulus checkout by path.** #456 step 8
  sees this only after the PR merges and the shared checkout is moved; that
  is the coordinator's step, not part of this issue.

## Complexity Assessment

low — one optional argument, one stored property, one GET row and a widened
assertion in a single file, mirroring `NestedResources.index`, plus three
test cases and doc notes.
