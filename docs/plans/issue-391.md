# Issue #391: Routes: nested resources gain index, show and update; a singular resource and a member action can nest (loves, comment edits, post versions)

## Understanding

ADR 0064 (accepted, `docs/adr/0064-nested-resource-and-nested-member.md`) is
the spec; read it first. It extends ADR 0057. Three things are built, all in
`Sources/CumulusCore/Routing/`:

1. `NestedResources` gains `index`, `show` and `update` beside `create` and
   `destroy`. Initializer labels in order: `index:`, `create:`, `show:`,
   `update:`, `destroy:`. Existing `create:`/`destroy:` call sites compile
   unchanged.
2. New `NestedResource<C, Q>`: a singular resource under a member of a
   `Resources<_, Q>`. `POST` (create) and `DELETE` (destroy) at
   `<parent base>/:<parent param>/<name>`.
3. New `NestedMember<C, Q, P>`: one custom `POST` on a member of a
   `NestedResources<_, Q, P>`.

Prose behaviour checked against the source
(`~/Projects/full-stack-vapor/prose-rails`): `config/routes.rb:40-43`
(`resource :love, only: [:create, :destroy]`; `resources :comments, only:
[:create, :update, :destroy]` under `posts`, `param: :slug`) and `:92-96`
(`resources :post_versions, only: [:index, :show, :create]` with `member {
post :restore }` under `admin/posts`). `LovesController` has no id in the
URL; `CommentsController#update` and `Admin::PostVersionsController#restore`
load `params[:id]` under the post. ADR 0064 matches these.

Interpretations planned against (flagged):

- **"Against the fixture app"** in the issue's Tests section: `CumulusCoreTests`
  does not depend on `CumulusFixtures`; every route suite there declares its
  tables and stub controllers in the test file. The plan does the same.
- **`ObjectId` values**: `CumulusCoreTests` does not link `CumulusData`, so
  test ids are `Int` (as `MemberRoutesTests` does). The routing code is
  generic over `LosslessStringConvertible & Sendable`; nothing is
  `ObjectId`-specific.
- **"The duplicate-placeholder check covers all three new shapes"**: a
  `NestedResource` has exactly one placeholder (the parent's), so it cannot
  repeat one and there is nothing to test for it. The check is already
  computed from each `PendingRoute`'s segments
  (`RouteValidation.validate`, `Cumulus+Routes.swift`), so the new
  two-placeholder routes (`show`, `update`, `NestedMember`) are covered with
  no change to the check; the work is the pinning test.
- **The first acceptance criterion** (the ADR) is already done: ADR 0064.

## Milestone

M4 (Interactivity, PRD §5: "Comments … and loves via Turbo streams; … post
versioning with restore"). Pulled by three Prose ports that cannot declare
their routes today: #397 (post versions and restore), #399 (comment edits),
#400 (loves).

## ADR Coverage

ADR 0064 (accepted 2026-12-15, extends 0057) covers every new
app-developer-facing API here: the three `NestedResources` labels,
`NestedResource` and `NestedMember`, their helpers, parsing, form token and
boot check. No gap; no `/design-api` needed.

Two small points the ADR does not spell out, decided here by copying the
existing sibling type (not new design):

- `NestedResource.path(_:)` asserts in debug that `create` or `destroy` is
  declared, as `Resource.path()` asserts an action is served there.
- `NestedResource` with `destroy` but no `create` still takes `POST` at its
  path, unlisted, for `_method=delete` — as `Resource` does (ADR 0027
  decision 2).

## Files to Touch

- `Sources/CumulusCore/Routing/NestedResources.swift` — add stored `index`,
  `show`, `update`; widen the initializer; relax the `path(_ parent:)`
  assert; register the new routes; rewrite the doc comment.
- `Sources/CumulusCore/Routing/NestedResource.swift` — **new**:
  `NestedResource<C, Q>`.
- `Sources/CumulusCore/Routing/NestedMember.swift` — **new**:
  `NestedMember<C, Q, P>`.
- `Sources/CumulusCore/Routing/RouteDefinition.swift` — `RouteContent`'s doc
  list names `NestedResource` and `NestedMember`.
- `Sources/CumulusCore/Routing/RouteEntry.swift` — doc comments only:
  `action` (a `NestedResource` row has a role; a `NestedMember` row is
  `nil`) and `parameter` (two types for `NestedMember` too; cite ADR 0064).
- `Sources/CumulusCore/Routing/RouteError.swift` — doc comment of
  `duplicatePlaceholder` only: also raised for a `NestedMember` under such a
  `NestedResources`. The message text does not change (its remedy, "give the
  nested resource a param: unlike its parent's", is true for both).
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — doc comments only:
  the three-argument `RouteHandler.bind` and `member(placeholders:_:…)` say
  "`NestedResources`' `destroy`"; generalise to nested member actions. No
  code change: the one- and two-placeholder handlers and `RouteValidation`
  already do what is needed.
- `Tests/CumulusCoreTests/NestedRoutesTests.swift` — **new**: stubs, tables
  and suite for ADR 0064 (below).
- `Tests/CumulusCoreTests/RouteTableCommandTests.swift` — one new test,
  `listsNestedRoutes`.
- `.claude/skills/cumulus-conventions/SKILL.md` — the "Member and nested
  writes (ADR 0057)" bullet (about line 514) gains the three new spellings
  (ADR 0064); the app-facing docs are this file plus `///`.
- `docs/issues/m4/README.md` — tick `- [ ] #391 (03-routes-nested-singular-and-member-under-nested)`
  in "Progress — suggested order of work".

Not touched: `Member.swift`, `Resource.swift`, `Resources.swift`,
`MethodOverride.swift` (its `handler` already takes `update:`),
`RouteTableCommand.swift` (format unchanged), `Sources/cumulus` (no CLI or
generator change), `Tests/CumulusDataTests/PublicTypeNameTests.swift` (its
scanner finds public types by itself; it must simply still pass),
`Tests/CumulusCoreTests/MemberRoutesTests.swift` (its exact row pins must
pass unchanged).

## Order of Operations

Each step ends with `swift build` clean (warnings are errors).

1. **`NestedResources`: the three actions.** In `NestedResources.swift`:
   - Stored properties, beside the existing two:
     ```swift
     let index: (@Sendable (Request, Q) async throws -> Response)?
     let show: (@Sendable (Request, Q, P) async throws -> Response)?
     let update: (@Sendable (Request, Q, P) async throws -> Response)?
     ```
   - Initializer (one initializer; all five optional, default `nil`):
     ```swift
     public init<Parent: Controller>(
         under parent: Resources<Parent, Q>,
         param: String,
         index: (@Sendable (C) -> @Sendable (Request, Q) async throws -> any AsyncResponseEncodable)? = nil,
         create: (@Sendable (C) -> @Sendable (Request, Q) async throws -> FormOutcome)? = nil,
         show: (@Sendable (C) -> @Sendable (Request, Q, P) async throws -> any AsyncResponseEncodable)? = nil,
         update: (@Sendable (C) -> @Sendable (Request, Q, P) async throws -> FormOutcome)? = nil,
         destroy: (@Sendable (C) -> @Sendable (Request, Q, P) async throws -> FormOutcome)? = nil,
         file: String = #fileID, line: Int = #line)
     ```
     Bind each with the existing `RouteHandler.bind` overloads, as `create`
     and `destroy` are bound now.
   - `path(_ parent:)`: the assert becomes `index != nil || create != nil`,
     message in the style of `Resources.path()` ("has no index or create
     action in this NestedResources"). `path(_:_:)` is unchanged.
   - `collect(into:)`, in this order (Rails' order, as `Resources.collect`):
     1. `GET <collection>` → `"index"`,
        `RouteHandler.member(placeholder: parentParam, constraint: nil, filters:, action: index)`.
     2. `POST <collection>` → `"create"` (existing code).
     3. `GET <member>` → `"show"`,
        `RouteHandler.member(placeholders: parentParam, param, filters:, action: show)`.
     4. `PATCH <member>` and `PUT <member>` → `"update"`, the same
        two-placeholder handler.
     5. `DELETE <member>` → `"destroy"` (existing).
     6. If `update != nil || destroy != nil`: one unlisted (`role: nil`)
        `POST <member>` with
        `MethodOverride.handler(update: updateHandler, destroy: destroyHandler)`.
        Today this is added only inside `if let destroy`; it must be added
        once, not once per action (twice would be `RouteError.duplicate`).
     The local `add` helper already derives `expectedPlaceholders` (1 or 2)
     and the `parameter` cell from the segment count; keep that.
   - Doc comment: list all five actions, their argument shapes and verbs;
     say `new` and `edit` are still absent (ADR 0064 decision 1); say that a
     table with only `index`/`create` must annotate the type because nothing
     names `P` (decision 9); cite ADR 0064 beside 0057. Keep the Rails
     analogue.
   Verify: `swift build`; `swift test --filter MemberRoutesTests` passes
   unchanged (existing call sites and row pins).

2. **`NestedResource<C, Q>`** in the new `NestedResource.swift`:
   ```swift
   public struct NestedResource<C: Controller, Q: LosslessStringConvertible & Sendable>: RouteContent {
       let base: [String]          // parent.base
       let parentParam: String     // parent.param
       let name: [String]          // name.split(separator: "/")
       let create: (@Sendable (Request, Q) async throws -> Response)?
       let destroy: (@Sendable (Request, Q) async throws -> Response)?
       let file: String
       let line: Int

       public init<Parent: Controller>(
           _ name: String,
           under parent: Resources<Parent, Q>,
           create: (@Sendable (C) -> @Sendable (Request, Q) async throws -> FormOutcome)? = nil,
           destroy: (@Sendable (C) -> @Sendable (Request, Q) async throws -> FormOutcome)? = nil,
           file: String = #fileID, line: Int = #line)

       public func path(_ parent: Q) -> RoutePath
       public func collect(into registrar: inout RouteRegistrar)
   }
   ```
   - Segments: `base` constants, `.parameter(parentParam)`, `name`
     constants. `expectedPlaceholders: 1`, `parameter:
     String(describing: Q.self)`, `controller: String(describing: C.self)`,
     `pattern` as the siblings build it, `listed: role != nil`.
   - Each action's handler is
     `RouteHandler.member(placeholder: parentParam, constraint: nil, filters:, action:)`.
   - Routes, mirroring `Resource.collect`: if `create != nil`, listed
     `POST` `"create"` with `MethodOverride.handler(create:, destroy:)`;
     `DELETE` `"destroy"`; if `create == nil` and `destroy != nil`, the same
     override handler as an unlisted `POST`.
   - `path(_:)`: `RoutePath.joining(base + [RoutePath.encodeSegment(parent.description)] + name)`,
     with a debug assert that `create != nil || destroy != nil`.
   - `///` doc: what it is, the Rails analogue (`resources :posts do
     resource :love, only: [:create, :destroy] end`, `post_love_path(post)`),
     the ADR 0064 sample, why the name is written out (no singularizer, ADR
     0027 decision 1), `_method=delete`, form token, filters come from the
     listing group, only `create`/`destroy` exist, no `param:`.

3. **`NestedMember<C, Q, P>`** in the new `NestedMember.swift`:
   ```swift
   public struct NestedMember<
       C: Controller, Q: LosslessStringConvertible & Sendable, P: LosslessStringConvertible & Sendable
   >: RouteContent {
       let base: [String]        // parent.base
       let parentParam: String   // parent.parentParam
       let segment: String       // parent.segment
       let param: String         // parent.param
       let suffix: [String]      // segment.split(separator: "/")
       let action: @Sendable (Request, Q, P) async throws -> Response
       let file: String
       let line: Int

       public init<Parent: Controller>(
           of parent: NestedResources<Parent, Q, P>,
           post segment: String,
           _ action: @escaping @Sendable (C) -> @Sendable (Request, Q, P) async throws -> FormOutcome,
           file: String = #fileID, line: Int = #line)

       public func path(_ parent: Q, _ value: P) -> RoutePath
       public func collect(into registrar: inout RouteRegistrar)
   }
   ```
   - One `PendingRoute`: `.POST`, segments = `base` constants,
     `.parameter(parentParam)`, `.constant(segment)`, `.parameter(param)`,
     `suffix` constants; `expectedPlaceholders: 2`; `action: nil` (the row
     names the declaration site, as `Member`'s does); `parameter:
     "\(Q.self), \(P.self)"` spelled as `NestedResources` spells it;
     handler `RouteHandler.member(placeholders: parentParam, param, filters:, action:)`.
   - `path(_:_:)`: both values through `RoutePath.encodeSegment`.
   - `///` doc: Rails analogue (`member { post :restore }` inside a nested
     `resources`, `restore_admin_post_post_version_path(post, version)`),
     the ADR 0064 sample, why it is a second type and not a `Member`
     initializer, `POST` only, 404 before any filter when either value does
     not parse, list it beside its parent.

4. **Doc sweeps** (no behaviour): `RouteContent` list in
   `RouteDefinition.swift`; `RouteEntry.action`/`parameter`;
   `RouteError.duplicatePlaceholder`; the two `RouteHandler` comments in
   `Cumulus+Routes.swift`; the SKILL.md bullet.

5. **Tests** (next section). Then `swift format lint --strict` on the new
   files (run `swift format`, do not hand-align).

6. **Ledger**: tick #391 in `docs/issues/m4/README.md` in the same commit.

7. **Gate**: `bin/check`, result stated in the PR body. Then build the test
   tree once in a `swift:6.2-noble` container on its native filesystem with
   a timeout (see Risks: the 6.2.4 hang) and run
   `swift test --filter "NestedRoutesTests|RouteTableCommandTests|MemberRoutesTests"`
   there. `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` is
   **not** needed: nothing under `Sources/cumulus` or its templates changes
   and no generated file mentions these types.

## Test Strategy

Swift Testing, in the idiom of `MemberRoutesTests.swift`: `@testable import
CumulusCore`, `withAdminRoutes(_:)` (from `CRUDRoutesTests.swift`; it
configures secrets, adds the token page and a `RouteLog`),
`formTokenBrowser(app.testing())` / `formTokenHeaders(_:contentType:)` (a
real `TestBrowser`), `Note("A")` as the group filter, `req.adminLog(…)` in
stubs, `CumulusCore.Group` spelled in full (Vapor clash). No Mongo, no
goldens, no generator.

### `Tests/CumulusCoreTests/NestedRoutesTests.swift` (new)

Stubs (top-level, names free in the test module; **every return type
concrete**, `String` or `FormOutcome`, never `some`):

- `DraftsController`: `show(_:id: Int) -> String`. The `Int`-keyed parent.
- `PostVersionsController`: `index(_:draftID: Int) -> String` ("index 4"),
  `create(_:draftID: Int) -> FormOutcome`, `show(_:draftID: Int, id: Int) ->
  String`, `restore(_:draftID: Int, id: Int) -> FormOutcome`.
- `LovesController`: `create(_:slug: String)`, `destroy(_:slug: String)` →
  `FormOutcome`.
- `CommentsController`: `create(_:slug: String)`, `update(_:slug: String,
  id: Int)`, `destroy(_:slug: String, id: Int)` → `FormOutcome`.
- The `String`-keyed parent reuses the existing `PostsController`
  (`RoutesTests.swift`, `show(_:slug:)`); its actions are never requested.

Each action logs `"<role> <values>"` through `req.adminLog` and redirects to
a parent path.

Tables:

```swift
enum NestedRoutes: RouteDefinition {
    static let admin = Namespace("admin")
    static let posts = Resources(param: "slug", show: PostsController.show)
    static let love = NestedResource(
        "love", under: posts, create: LovesController.create, destroy: LovesController.destroy)
    static let comments = NestedResources(
        under: posts, param: "id", create: CommentsController.create,
        update: CommentsController.update, destroy: CommentsController.destroy)
    static let drafts = Resources(in: admin, show: DraftsController.show)
    static let versions = NestedResources(
        under: drafts, param: "version_id", index: PostVersionsController.index,
        create: PostVersionsController.create, show: PostVersionsController.show)
    static let restoreVersion = NestedMember(
        of: versions, post: "restore", PostVersionsController.restore)

    static var body: some RouteContent {
        CumulusCore.Group(before: Note("A")) {
            posts; love; comments; drafts; versions; restoreVersion   // one per line
        }
    }
}
```

Plus private tables: `SkippedNestedRoutes` (`Group(formToken: .skip)` with
`love` and `restoreVersion`); `RepeatedShowRoutes` (a
`NestedResources(under: NestedRoutes.drafts, param: "id", show:)` alone);
`RepeatedUpdateRoutes` (same with a stub `update`, or reuse a comments-shaped
stub keyed `Int`); `RepeatedMemberRoutes` (a `NestedMember` of that repeated
`NestedResources`, listed **without** its parent, so the member's own route
is what trips the check).

Suite `@Suite("NestedResource, NestedMember and nested index/show/update (ADR 0064)") struct NestedRoutesTests`:

| Test | Proves |
|---|---|
| `routeTableRows` | Exact `routeTable` rows in order, as `"METHOD path controller action parameter checksFormToken"`: `GET /posts/:slug … show String false`; `POST /posts/:slug/love LovesController create String true`; `DELETE /posts/:slug/love … destroy String true`; `POST /posts/:slug/comments … create String true`; `PATCH`, `PUT`, `DELETE /posts/:slug/comments/:id … update/update/destroy "String, Int" true`; `GET /admin/drafts/:id … show Int false`; `GET /admin/drafts/:id/post_versions … index Int false`; `POST` same path `create Int true`; `GET /admin/drafts/:id/post_versions/:version_id … show "Int, Int" false`; `POST …/:version_id/restore PostVersionsController - "Int, Int" true`. Also: `app.routes.all` contains the unlisted `POST /posts/:slug/comments/:id` exactly once and no `POST /posts/:slug/comments/:id` row is listed. |
| `nestedUpdateChecksFormToken` (arguments: `PATCH`; `PUT`; `POST` + `_method=patch`; `POST` + `_method=put`, all at `/posts/first/comments/9`) | Without a token: 422, log empty. With `formTokenBrowser` headers (URL-encoded content type for the two POSTs): 303 and log `["A", "update first 9"]`. |
| `methodOverrideReachesNestedDestroy` | `POST /posts/first/comments/9` with `_method=delete` and a token → 303, log `["A", "destroy first 9"]`; the same POST with no `_method` → 404, log empty. |
| `nestedSingularRoutesAndPath` | `NestedRoutes.love.path("first").description == "/posts/first/love"` (and a value needing percent-encoding). With a token: `POST` → `["A", "create first"]`; `DELETE` → `["A", "destroy first"]`; `POST` + `_method=delete` → destroy; `POST` + `_method=patch` → 404, log empty. Without a token: `POST` and `DELETE` are 422, log empty. |
| `nestedIndexAndShowAreReachable` | `GET /admin/drafts/4/post_versions` → 200 `"index 4"`, log `["A", "index 4"]`; `GET …/post_versions/7` → 200, `["A", "show 4 7"]`. No token needed (GET). |
| `memberUnderNestedParsesBothParams` | With a token: `POST /admin/drafts/4/post_versions/7/restore` → 303, log `["A", "restore 4 7"]`. `…/x/post_versions/7/restore` and `…/4/post_versions/x/restore` → 404, log empty (no filter ran). Without a token → 422. `NestedRoutes.restoreVersion.path(4, 7).description == "/admin/drafts/4/post_versions/7/restore"`. |
| `unparseableValueIs404` (arguments) | With a token (the token check runs before parsing, so a tokenless write would be 422): `GET /admin/drafts/x/post_versions`, `GET …/x/post_versions/7`, `GET …/4/post_versions/x`, `PATCH /posts/first/comments/x` → 404, log empty. |
| `duplicatePlaceholderRefusedForNestedMember` (arguments or three `#expect` blocks: show table, update table, member-only table) | `try app.cumulus.routes(…)` throws `RouteError.duplicatePlaceholder` with `name == "id"`, the route's own path (`/admin/drafts/:id/post_versions/:id`, and `/admin/drafts/:id/post_versions/:id/restore` for the member-only table), `file.hasSuffix("NestedRoutesTests.swift")`; afterwards `app.cumulus.routeTable.isEmpty` and `app.routes.all.isEmpty`. Use `withApp` + `secrets.configure()` as `MemberRoutesTests.repeatedPlaceholderRefused` does. |
| `skipTurnsTheCheckOff` | Under `SkippedNestedRoutes`, tokenless `POST /posts/first/love` and `POST …/restore` are 303; every row has `checksFormToken == false`. |
| `indexOnlyNeedsAnAnnotationAndHasACollectionPath` | `let only: NestedResources<PostVersionsController, Int, Int> = NestedResources(under: NestedRoutes.drafts, param: "version_id", index: PostVersionsController.index)` compiles (ADR 0064 decision 9) and `only.path(4)` returns the path — it would trap under the old `create != nil` assert. |
| `paths` | `comments.path("first")`, `comments.path("first", 9)`, `versions.path(4)`, `versions.path(4, 7)`. |

### `Tests/CumulusCoreTests/RouteTableCommandTests.swift`

`listsNestedRoutes`: `withApp`, `secrets.configure()`,
`routes(NestedRoutes.self)`; run the `routes` command through
`CapturingConsole` as `marksASkippedResource` does and expect
`console.lines == RouteTableFormat.lines(app.cumulus.routeTable)`. Then pin
every new route's verb, path and action cell: split each line on runs of two
or more spaces and compare the first three cells to the expected list
(`["POST", "/posts/:slug/love", "LovesController#create"]`, …, both
`PATCH` and `PUT` rows, the `index` and `show` GET rows). For the
`NestedMember` row the third cell is checked with
`hasPrefix("PostVersionsController (CumulusCoreTests/NestedRoutesTests.swift:")`
(the line number is not pinned). Also expect that no line is the hidden
`POST /posts/:slug/comments/:id`.

### Existing tests

None change. `MemberRoutesTests` (exact non-GET rows for `MemberRoutes`,
whose nested resource has `create`/`destroy` only) must pass untouched: that
is the proof that existing call sites compile and register the same routes.
No golden changes. `PublicTypeNameTests` runs as is and covers the two new
public names (neither is a Prose model name, a Foundation/Vapor name or a
MongoKitten name; if it fails, stop and report — a rename is an ADR
question, not an implementer's call).

## Non-Goals

- `new` and `edit` on `NestedResources`; `newPath`/`editPath` helpers.
- `show`, `update`, `new`, `edit` on `NestedResource`; a `param:` on it.
- `Member(get:)` / `NestedMember(get:)`; any verb but `POST` on
  `NestedMember`.
- A `P == String` convenience overload for `NestedResources` (decision 9
  rejects it).
- Deeper nesting: `NestedResources` under `NestedResources`,
  `NestedResource` under `NestedResources`, a member of a singular resource,
  a `Namespace` on the nested types, shallow nesting (decision 8).
- Folding `NestedMember` into `Member`, or `NestedResource` into
  `Resource`; a shared "nested" protocol or generic combinator (rejected in
  the ADR).
- Changing `RouteError`'s cases or message texts, `RouteValidation`,
  `MethodOverride`, the `routeTable` format or `RouteTableCommand`.
- Turbo-stream outcomes (#389/#394), the ports themselves (#397, #399,
  #400), any prose-swift edit.
- Editing ADR 0057 or 0064; touching the CLI, generators or their tests.
- Refactoring the three near-identical `add` helpers in
  `Resources`/`Resource`/`NestedResources` into one (follow-up issue if
  wanted; not required here).

## Risks

- **Swift 6.2.4 (Linux) compile hang**: an action returning `some` over a
  file-private/test type, passed to an `any AsyncResponseEncodable` route
  parameter, never finishes compiling on 6.2.4 (#194; see the comment on
  `OneClickUnsubscribesController` in `RouteTableCommandTests.swift`). The
  new `index`/`show` parameters are exactly that shape. Stubs return
  `String`; do not switch any parameter from `some` to `any` or back. CI is
  off, so step 7's container build with a timeout is the only check.
- **Type inference**: five optional generic closures in one initializer.
  It is the same shape as `Resources.init` (seven), which compiles on both
  toolchains, but the ADR's samples were not compiled. The `NestedRoutes`
  table in step 5 is those samples; if `NestedResources(index:create:show:)`
  or `NestedMember(of:post:_:)` fails to infer, stop and report rather than
  adding overloads (new overloads are API).
- **Hidden POST registered twice**: the unlisted `POST <member>` must be
  added once for `update`/`destroy` together, or boot throws
  `RouteError.duplicate` for any table with both (the comments table has
  both, so `routeTableRows` catches it).
- **Refusal site for a repeated placeholder**: validation throws for the
  first offending route in `body` order, so when a `NestedResources` and its
  `NestedMember` are both listed the error names the resource's line. The
  member-only table exists so the member's own route is proven refused.
- **Token check precedes parsing**: 404 assertions on writes need a valid
  token or they see 422.
- No migration, storage, dependency or generated-app change.

## Complexity Assessment

medium — two small new types and three more actions, all assembled from
handlers, the `_method` override and the boot check that ADR 0057 already
shipped; the cost is the test matrix and the Linux container check, not the
design (the issue's `complexity:high` priced in the ADR, which is done).
