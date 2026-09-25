# Issue #104: Query builder: KeyPath predicates, sort/skip/limit, find/first/all/count/exists/count(groupedBy:), scopes as static queries

## Understanding

Build the read side of the ODM that ADR 0013 §3–§5 and §9 specify and
that every M1 public page needs: a `Sendable` `Query<M>` value (filter,
sort keys, skip, limit — no connection), `Predicate<M>` built from
KeyPath operators and static factories with values BSON-encoded at
construction, chainable `where`/`sort`/`skip`/`limit`, terminals that take
`on: Database` (`all`, `first`, `find`, `count`, `exists`,
`count(groupedBy:)`), `ModelNotFound<M>` as a Vapor `AbortError` (404
through the stock middleware), static forwards on `Model`, and
`Array<M>.byID()`. Scopes need nothing from the framework beyond "a
`Query<M>` is a value": they are computed `static var`s the app writes.

**Branch baseline.** This plan is written against `origin/master` at
`39637ca` (PR #137, #103 merged 2026-09-25), which is four commits ahead
of the branch the planner ran on (`bcbf938`). #103 landed what the
terminals consume: `public struct Database: Sendable` with `.mongo:
MongoDatabase` (`Sources/CumulusData/Database.swift`), `req.db`
(`Request+Database.swift`), `app.cumulus.database.connect(to:)` /
`.current` (`DatabaseConfiguration.swift`), and the shared
`CumulusTesting.TestDatabase` skip helper (moved out of
`CumulusFixturesTests`). The fixture's `configure(_:)` already connects to
`CUMULUS_TEST_MONGO_URL` when reachable and boots without a database
otherwise. **Step 0 is therefore: rebase/merge the implementation branch
onto `origin/master` before touching anything** — the branch's
`public typealias Database = MongoDatabase` is gone on master and the
terminals must be written against the struct.

**What the Prose sources actually do** (read, not summarised):

- `post/publishable.rb:5–8`: `live` = `published.where(published_at:
  ..Time.current).or(scheduled.where(published_at: ..Time.current))` —
  status ∈ {published, scheduled} AND `published_at <= now`; a `NULL`
  `published_at` never satisfies the range in SQL either, so Mongo's
  "missing/null never satisfies `$lte`" is the same behaviour, not a
  divergence. `page/publishable.rb:5` is the single-status version.
- `posts_controller.rb:8–16`: featured = `live.featured.by_publication_date
  .limit(1)`; listing = `live.where.not(id: featured).by_publication_date`;
  page = `offset(o).limit(10)`; `next_page` = `offset(o+10).exists?`.
  `exists?` is a `LIMIT 1` select, not a count — the ADR's `exists` rule.
- `posts_controller.rb:26`: `find_by!(slug:)` → `RecordNotFound` → 404.
- `post/discoverable.rb:11–17`: `previous_post` / `next_post` are
  `published_at <`/`>` on the post's own (non-nil for a live post) value,
  `order(published_at:)`, `.first`.
- `post/discoverable.rb:21–32` (related): tag-sharing candidates via a
  join; ADR §9 replaces it with `.containsAny(\.tagIDs, post.tagIDs)` and
  Swift-side ranking — this issue supplies only the predicate.
- `page/navigable.rb:5`: `live.where(show_in_navigation: true)
  .order(:position, :title)` — two sort keys, call order = priority.
- `authors_controller.rb:5`: `Identity.authors.with_handle.order(:name)`
  (`identity/profileable.rb:14–15`: `with_handle` = `where.not(handle:
  [nil, ""])` — `!=` on an optional field plus `!= ""`; `authors` is a
  subquery the port will express differently, not this issue's concern).
- `authors/index.html.erb:41`: `identity.user.posts.live.count` per row —
  the N+1 that `count(groupedBy: \.authorID)` collapses to one `$group`.

**Interpretations and one scope addition, flagged:**

1. ADR 0013 §5's canonical `var category: Query<Category> {
   Category.where(\.id == categoryID) }` compares a non-optional field to
   an *optional* value ("a nil id matches nothing"). The issue's operator
   list omits it, but #121 (port-public-models) transcribes that exact
   line. It is one overload (`KeyPath<M, V> == V?`, nil ⇒ a never-matching
   `{path: {$in: []}}`), so this plan includes it; if overload resolution
   makes `\.publishedAt == date` ambiguous in the probe (Risks), drop the
   overload and leave a note for #121 to spell it
   `.in(\.id, categoryID.map { [$0] } ?? [])` — no new API either way.
2. `byID()` needs `id` on every `Model`. The protocol has no `id`
   requirement today; `@Model` already refuses a struct without `var id:
   ObjectID` (`MacroDiagnostic.missingID`), so adding `var id: ObjectID {
   get }` to `Model` is the ADR's stated convention made a requirement, and
   the only hand conformances in the repo are the two in
   `Tests/CumulusDataTests/ModelTests.swift`.
3. `count(on:)` ignores `skip`/`limit`/`sort` (MongoKitten's
   `count(_ filter:)` has none; Rails' `count` on an offset relation is
   the same shape Prose uses at `authors_controller.rb:17`, unlimited).
   `count(groupedBy:)` likewise applies only the filter. Both documented on
   the method.
4. The compile-fail fixture runs as a Swift Testing case that hands a
   fixture file to `swiftc -typecheck` against the modules `swift build`
   just produced — the mechanism `SourceLocationTests` already uses for
   template negatives, extended with the clang module maps the real
   `CumulusData` import needs (probed on macOS in this session; see Test
   Strategy for the exact recipe and Risks for the Linux half).
5. The pending chore from #118: its ledger box (`docs/issues/m1/README.md`
   line 93 on master, `- [ ] #118 — render-non-html`) is still unticked on
   `origin/master` although #118 closed on 2026-09-24 with ADR 0012. Per the
   2026-09-25 decision it is ticked in this issue's build commit and named
   in the PR body.

## Milestone

**M1 — Public Prose, read-only** (docs/PRD.md §5, line 185: "ODM reads
(models, scopes, finds, …)"). Pulled by every public page in the port:
`posts_controller.rb:6–26` (listing, pagination, `find_by!`),
`page/navigable.rb:5` (navigation on every request),
`post/discoverable.rb:11–32` (prev/next, related),
`authors_controller.rb:4–17` and `authors/index.html.erb:41` (per-author
counts). #121, #124, #125 are blocked on this.

## ADR Coverage

**ADR 0013 (`docs/adr/0013-odm-surface.md`, accepted 2026-09-25) covers the
whole surface. No `needs-adr`.**

- §3 names `Query<M>` as a `Sendable` value, the operator set (`==`, `!=`,
  `<`, `<=`, `>`, `>=`, optional fields against the wrapped type, `== nil`),
  the factories (`.in`, `.notIn`, `.contains`, `.containsAny`, `.exists`,
  `.or`), variadic `where` ANDing across calls, `Query.description`,
  scopes as computed `static var`s composed linearly.
- §4 names the terminals (`all`, `first`, `find(_:_:on:)` throwing
  `ModelNotFound<M>` that names model and filter and conforms to
  `AbortError` `.notFound`, `count`, `exists` as `limit(1)` + `_id`
  projection, `count(groupedBy:on:) -> [V: Int]`), the builders
  (`sort(_:_:)` call order = priority, `skip`, `limit`), and the six static
  forwards on `Model`.
- §5 names `Array<M>.byID() -> [ObjectID: M]` and the optional-value `==`
  line (Understanding item 1).
- §9 fixes `count(groupedBy:)` as the one M1 aggregation
  (`$match`/`$group`/`$sum`) and closes #107.
- §10/§12 (via #103) fix `on: Database` and that `Document` stays out of
  the public API — which is why the emitted documents are `package`
  properties and only `description` is public.

Two details the ADR does not spell and this plan decides without new
public surface: how multiple predicates are ANDed on the wire (`$and`,
so two predicates on one field never collide) and the sort-order enum's
name (`SortOrder`, cases `.ascending`/`.descending`, the spelling the ADR's
example `sort(\.publishedAt, .descending)` already uses). Neither
changes an app-facing signature. The `Model.id` requirement is the
ADR's convention ("`var id: ObjectID // by convention → "_id"`") — flag it
in the PR body as the one protocol change; it is not a new API.

## Files to Touch

- `Sources/CumulusData/Predicate.swift` — **new.** `public struct Predicate<M: Model>: Sendable, CustomStringConvertible` wrapping one BSON `Document` fragment; the six comparison operators on `KeyPath<M, V>` / `KeyPath<M, V?>` vs `V`, `== nil` / `!= nil`, the optional-value `==` (Understanding 1); static factories `.in`, `.notIn`, `.contains`, `.containsAny`, `.exists`, `.or`; path resolution through `M.fieldPath` (nil ⇒ `preconditionFailure` naming the model, ADR §2) and value encoding through `BSONEncoder().encodePrimitive` at construction.
- `Sources/CumulusData/Query.swift` — **new.** `public struct Query<M: Model>: Sendable, CustomStringConvertible` (`public init()`; `package` `filter: Document`, `sortDocument: Document`, `skipCount`, `limitCount`); builders `where(_:...)`, `sort(_:_:)`, `skip(_:)`, `limit(_:)`; `public enum SortOrder: Sendable`; `description` renders the four via `Document.debugDescription`.
- `Sources/CumulusData/Query+Terminals.swift` — **new.** `extension Query`: `all(on:)`, `first(on:)`, `find(_:_:on:)`, `count(on:)`, `exists(on:)`, `count(groupedBy:on:)` over `db.mongo[M.collection]` (MongoKitten `find`/`count`/`buildAggregate`), plus the private `GroupRow<V>` decoding struct for the pipeline result.
- `Sources/CumulusData/ModelNotFound.swift` — **new.** `public struct ModelNotFound<M: Model>: AbortError, Sendable, CustomStringConvertible` — `status = .notFound`, `reason` naming `M` and the rendered filter (a `String`, never a `Document`), `filter` string for tests.
- `Sources/CumulusData/Model.swift` — add `var id: ObjectID { get }` to `Model` (byID, Understanding 2); doc comment names the macro as the way it is satisfied.
- `Sources/CumulusData/Model+Query.swift` — **new.** `extension Model`: static `where`, `sort`, `all`, `first`, `find`, `count` forwarding to `Query<Self>()`; `extension Array where Element: Model { func byID() -> [ObjectID: Element] }`.
- `Sources/CumulusFixtures/Controllers/NotesController.swift` — **new.** `show(_ req:)`: `Note.find(\.title, title, on: req.db)` then `render(PagesHome(note:))` (reuses the one page) — the real route through which `ModelNotFound` → 404 is asserted.
- `Sources/CumulusFixtures/CumulusFixtures.swift` — register `app.get("notes", ":title", use: NotesController().show)`.
- `Sources/CumulusFixtures/README.md` — inventory: "Two controllers", naming `NotesController` and #104 (growth rule requires it).
- `Package.swift` — `CumulusDataTests` gains `exclude: ["CompileFail"]` (the fixture directory must not compile into the test target).
- `Tests/CumulusDataTests/QueryTests.swift` — **new.** No-Mongo unit suites over a private `@Model("articles") Article`: predicate documents per operator/factory, composition (`$and`, sort order, skip/limit commutation, `first` forcing `limit 1`), `count(groupedBy:)` pipeline, `description`, `byID()`, `ModelNotFound` status/reason.
- `Tests/CumulusDataTests/QueryIntegrationTests.swift` — **new.** Real-Mongo suite (skips cleanly) seeding ten `Article`s: skip/limit/sort, `exists` with skip, `find` miss, `count`, `count(groupedBy:)`, optional comparison against a document lacking the field and one with explicit null, `.in` on an enum, `.containsAny`, embedded path.
- `Tests/CumulusDataTests/CompileFailTests.swift` — **new.** Runs `swiftc -typecheck` over `CompileFail/` fixtures against the built modules; negative pin plus a positive control.
- `Tests/CumulusDataTests/CompileFail/wrong-root-keypath.swift` — **new.** Two hand-conformed models and `Post.where(\Category.name == "x")` on a marked line.
- `Tests/CumulusDataTests/ModelTests.swift` — the two hand conformances gain `var id: ObjectID` (Understanding 2); the pluralisation pin is unchanged.
- `Tests/CumulusFixturesTests/FixtureAppTests.swift` — two Mongo-gated cases: `GET /notes/<absent>` is 404 through the stock error middleware; `GET /notes/<seeded>` is 200 and renders the note.
- `docs/issues/m1/README.md` — tick line 99 (`#104 — query-builder`) and line 93 (`#118 — render-non-html`, Understanding 5). Line numbers are `origin/master`'s.

Not touched, on purpose: `Sources/CumulusData/Database.swift` (terminals
go through `db.mongo`, no new member), the macros, `Embedded.swift`,
`FieldPath.swift`, `Sources/cumulus/AppTemplate/**` (see Non-Goals),
`docs/adr/**`, `CumulusView`/`CumulusCore`.

## Order of Operations

0. **Rebase onto `origin/master` (≥ `39637ca`).** Confirm
   `Sources/CumulusData/Database.swift` defines `public struct Database`
   and `Sources/CumulusTesting/TestDatabase.swift` exists. Nothing below
   compiles against the old typealias.

1. **`Model.id` requirement** (`Model.swift`, `ModelTests.swift`). Add
   `var id: ObjectID { get }`; give the two test conformances a stored
   `var id = ObjectID()`. `swift build --build-tests` proves every
   `@Model` in the repo (fixture `Note`, `Kitchen` in `ModelMacroTests`,
   the generated-app `Note` is compiled only by the generator test)
   already satisfies it. Verifiable: build green.

2. **`Predicate<M>`** (`Predicate.swift`). Internal shape:
   `let document: Document` (Sendable: `Document: Primitive: Sendable`).
   Two private helpers: `path(_ keyPath: PartialKeyPath<M>) -> String`
   (`M.fieldPath(kp)?.string ?? preconditionFailure("\(M.self) has no
   stored field for \(kp); paths into array elements and through optionals
   are not queryable (ADR 0013 §2)")`) and `bson(_ value: some Encodable)
   -> Primitive` (`(try? BSONEncoder().encodePrimitive(value)) ?? Null()`
   is **not** acceptable — an encoding failure is a programmer error like
   an unresolvable path: `do { … } catch { preconditionFailure(...) }`,
   and a genuine `nil` result (a value that encoded nothing) becomes
   `Null()`). Values that are already `Primitive` short-circuit inside
   `encodePrimitive`.
   Operators (free functions, all `-> Predicate<M>`):
   - `==`, `!=`: `<M: Model, V: Encodable>(KeyPath<M, V>, V)` and
     `(KeyPath<M, V?>, V)`; emit `{p: v}` / `{p: {$ne: v}}`.
   - `<`, `<=`, `>`, `>=`: same two shapes with `V: Encodable & Comparable`
     (keeps `\.featured < true` from compiling); emit `$lt`/`$lte`/`$gt`/
     `$gte`. Mongo's range operators never match missing/null — no extra
     clause.
   - `== nil` / `!= nil`: `(KeyPath<M, V?>, _OptionalNilComparisonType)`;
     emit `{p: null}` (matches absent **and** null, which is how the macro
     encodes `nil`) / `{p: {$ne: null}}`.
   - Optional value: `(KeyPath<M, V>, V?)` for `==` only; nil emits
     `{p: {$in: []}}` (Understanding 1). Probe the three spellings in
     Risks before keeping it.
   Factories (`static func` on `Predicate`): `in(_ kp: KeyPath<M, V>, _
   values: [V])` and the `KeyPath<M, V?>` twin → `{p: {$in: [...]}}`;
   `notIn` → `$nin`; `contains(_ kp: KeyPath<M, [E]>, _ element: E)` →
   `{p: e}`; `containsAny(_ kp: KeyPath<M, [E]>, _ values: [E])` →
   `{p: {$in: [...]}}`; `exists(_ kp: PartialKeyPath<M>)` → `{p: {$exists:
   true}}`; `or(_ predicates: Predicate<M>...)` → `{$or: [...]}`.
   Arrays encode through `encodePrimitive([values])` (BSON gives an array
   `Document`); do not hand-build with `Document(isArray:)`.
   Every operator's doc comment names the Rails analogue (`where(field:
   value)`, `where.not`, `where(field: ..x)`).

3. **`Query<M>`** (`Query.swift`). Stored: `package var predicates:
   [Document]`, `package var sortDocument: Document` (ordered; BSON
   `Document` preserves insertion order), `package var skipCount: Int?`,
   `package var limitCount: Int?`. `package var filter: Document` computed:
   `[]` → `[:]`, one → it, many → `["$and": docs]`. Builders return copies:
   `where(_ predicates: Predicate<M>...)` appends each; `sort(_ kp:
   KeyPath<M, V>, _ order: SortOrder = .ascending)` appends
   `path: Int32(±1)`; `skip`/`limit` set. `description`:
   `Query<Article>(filter: <filter.debugDescription>, sort: <…>, skip:
   <n|none>, limit: <n|none>)` — pin the exact shape in the unit test so
   the format is a decision, not an accident.

4. **`ModelNotFound<M>`** (`ModelNotFound.swift`). `import Vapor` (already
   an edge: `Request+Database.swift`). `public let filter: String`
   (`query.filter.debugDescription`), `public var status:
   HTTPResponseStatus { .notFound }`, `public var reason: String { "No
   \(M.self) matches \(filter)" }`, `description == reason`. `package
   init(query: Query<M>)`. Doc comment: Rails `ActiveRecord::RecordNotFound`
   → 404 via `rescue_from`; here Vapor's `ErrorMiddleware` reads `status`.

5. **Terminals** (`Query+Terminals.swift`). One private helper `func
   cursor(in db: Database) -> FindQueryBuilder` applying filter, then sort
   (`.sort(sortDocument)` only when non-empty), skip, limit — every read
   goes through it so `all`/`first`/`exists` cannot drift.
   - `all(on:) -> [M]`: `cursor.decode(M.self).drain()`.
   - `first(on:) -> M?`: `limit(1)` (overriding any `limit`) then
     `.decode(M.self).firstResult()`.
   - `find<V: Encodable>(_ kp: KeyPath<M, V>, _ value: V, on:) -> M`:
     `self.where(kp == value).first(on:)` else `throw
     ModelNotFound(query: narrowed)` — the thrown filter includes the
     scope's predicates (`Post.live.find(\.slug, …)` names both), which is
     the "naming the filter" criterion. Add the `KeyPath<M, V?>` twin.
   - `count(on:) -> Int`: `db.mongo[M.collection].count(filter)`.
   - `exists(on:) -> Bool`: `cursor.limit(1).project(["_id": 1])
     .firstResult() != nil` — skip is honoured (pagination's
     `skip(offset + 10).exists`), never `count`.
   - `count<V: Hashable & Decodable>(groupedBy kp: KeyPath<M, V>, on:) ->
     [V: Int]`: `buildAggregate { Match(where: filter); Group(["_id":
     "$\(path)", "count": ["$sum": 1]]) }.drain()`, each row decoded as
     `private struct GroupRow<V: Decodable>: Decodable { let _id: V; let
     count: Int }` through `BSONDecoder`. Expose the pipeline as `package
     var groupPipeline(for:) -> [Document]` so the unit test pins the
     stages without Mongo. `V = ObjectID?` (a `categoryID` grouping) works
     through synthesized `decodeIfPresent`; a null `_id` under a
     non-optional `V` throws BSON's `BSONValueNotFound` — a document that
     would not decode as `M` either; say so in the doc comment.
   `$sum: 1` comes back as Int32 — verify `BSONDecoder` widens it to `Int`
   in step 8's integration case before relying on it.

6. **Static forwards and `byID()`** (`Model+Query.swift`). `static func
   \`where\`(_:...)`, `sort`, `all(on:)`, `first(on:)`, `find(_:_:on:)`,
   `count(on:)` — each one line onto `Query<Self>()`. `byID()` builds
   `Dictionary(map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first
   })` — never the trapping `uniqueKeysWithValues`.

7. **Unit tests** (`QueryTests.swift`) — write alongside steps 2–6; they
   need no Mongo and are the fast loop. Suite/case list in Test Strategy.

8. **Integration tests** (`QueryIntegrationTests.swift`) against the real
   server, gated with `.enabled("MongoDB unreachable at
   CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }`. Obtain
   the `Database` the way `DatabaseTests.requestSeesTheConnectedDatabase`
   does: `withApp { app in let db = try await
   app.cumulus.database.connect(to: TestDatabase.url) … }`. Seed through
   `db.mongo[Article.collection]` (`deleteAll(where: [:])` then
   `insertEncoded` / raw `insert` for the field-less document) — there is
   no `insert(on:)` yet (ADR §11 belongs to the importer's issue).

9. **Fixture route + tests** (`NotesController.swift`,
   `CumulusFixtures.swift`, `README.md`, `FixtureAppTests.swift`). Both new
   cases carry the Mongo gate: **without a connected database `req.db`
   traps** (`preconditionFailure`, #103), so an ungated request to
   `/notes/:title` would crash the test process, not fail a test.

10. **Compile-fail fixture** (`CompileFail/wrong-root-keypath.swift`,
    `CompileFailTests.swift`, `Package.swift` exclude). Recipe in Test
    Strategy. Probe the emitted diagnostic on both toolchains before
    pinning its wording (Risks).

11. **Ledger + gate.** Tick lines 99 and 93 of `docs/issues/m1/README.md`.
    Run `swift format --in-place --recursive Sources Tests Plugins`, then
    `bin/check` with Mongo running (the dev machine has it on 27017) and
    once with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/x` to prove
    the skip path; record both in the PR body along with the Linux
    container probe of step 10 and the #118 tick.

## Test Strategy

All Swift Testing. Suites and cases:

**`Tests/CumulusDataTests/QueryTests.swift`** — no Mongo. Private model:

```swift
@Embedded private struct SEO: Equatable { var title = "" }
@Model("articles") private struct Article: Equatable {
    var id: ObjectID; var title: String; var status: Status = .draft
    var publishedAt: Date?; var featured: Bool = false; var position: Int = 0
    var tags: [String] = []; var authorID: ObjectID; var categoryID: ObjectID?
    var seo: SEO = SEO()
    enum Status: String, Codable, Sendable { case draft, scheduled, published }
}
```

- `@Suite("Predicate documents")` — parameterised over
  `(Predicate<Article>, Document)`: `\.title == "a"` → `["title": "a"]`;
  `\.featured != true` → `$ne`; `\.position < 3`, `<=`, `>`, `>=`;
  `\.publishedAt <= date` (optional field, wrapped value) → `["publishedAt":
  ["$lte": date]]`; `\.publishedAt == nil` → `["publishedAt": Null()]`;
  `\.publishedAt != nil` → `$ne: null`; `\.status == .published` →
  `"published"` (enum encodes as its raw value); `\.id == someOptionalID`
  with a value and with `nil` → `["_id": ["$in": []]]`; `\.seo.title ==
  "x"` → `"seo.title"`; `.in(\.status, [.published, .scheduled])` →
  `$in` with raw strings; `.notIn`; `.contains(\.tags, "swift")` →
  `["tags": "swift"]`; `.containsAny(\.tags, ["a", "b"])` → `$in`;
  `.exists(\.publishedAt)`; `.or(a, b)` → `$or`. Compare `Document`s with
  `==` (BSON `Document` is `Equatable`).
- `@Suite("Query composition")`: `where` with two predicates emits
  `$and`; two `where` calls AND (same document as one call with both);
  `sort(\.position).sort(\.title)` emits `["position": 1, "title": 1]` in
  that order and `sort(\.publishedAt, .descending)` emits `-1`;
  `skip(5).limit(10)` and `limit(10).skip(5)` are equal values; a later
  `limit` replaces; an empty query's filter is `[:]`; `description` equals
  a pinned literal for one fully-populated query; `Query<Article>` is
  `Sendable` (a `@Sendable` closure capturing it compiles — a
  compile-time pin, no runtime assertion needed).
- `@Suite("count(groupedBy:) pipeline")`: `Article.where(\.status ==
  .published).groupPipeline(for: \.authorID)` is exactly
  `[["$match": …], ["$group": ["_id": "$authorID", "count": ["$sum": 1]]]]`.
- `@Suite("byID")`: three models → dictionary keyed by `id`; duplicates
  keep the first.
- `@Suite("ModelNotFound")`: `ModelNotFound(query: Article.where(\.title
  == "x")).status == .notFound`; `reason` contains `"Article"` and
  `"title"`; `(error as any AbortError).status == .notFound`.
- **Unresolvable KeyPath traps** (`preconditionFailure`) cannot be
  asserted with Swift Testing (`#expect(processExitsWith:)` is unavailable
  on the CI toolchains) — do not add an exit test; the doc comment and
  ADR §2 carry it.

**`Tests/CumulusDataTests/QueryIntegrationTests.swift`** — real Mongo,
`@Suite("Query against MongoDB")`, every case gated with the
`TestDatabase.isReachable()` trait, collection `articles` reset per case
with `deleteAll(where: [:])`. Seed ten `Article`s with deterministic
whole-second dates (BSON stores ms), positions 0–9, two authors, statuses
mixed, tags overlapping; plus one raw-inserted document **without**
`publishedAt` and one with `publishedAt: null`.

- `skip/limit/sort`: `sort(\.position).skip(3).limit(4).all` returns
  positions 3…6 in order.
- `exists` honours skip: `skip(9).exists == true`, `skip(10).exists ==
  false`.
- `first` returns the highest `position` under `.descending`; `first` on
  an empty match is `nil`.
- `find` hit returns the model; miss throws `ModelNotFound<Article>` whose
  `status == .notFound` and whose `filter` names the scope's predicate
  too.
- `count` ignores `limit`.
- `count(groupedBy: \.authorID)` equals the seeded per-author totals; the
  optional-key variant `count(groupedBy: \.categoryID)` yields a `nil` key
  for documents without a category (pins `GroupRow<ObjectID?>`).
- **Optional comparison**: `\.publishedAt <= .now` excludes both the
  field-less and the null document; `\.publishedAt == nil` returns exactly
  those two; `\.publishedAt != nil` returns the rest.
- `.in(\.status, [.published, .scheduled])`, `.containsAny(\.tags, …)`,
  `.contains`, and `\.seo.title == …` each return the expected id set.

**`Tests/CumulusFixturesTests/FixtureAppTests.swift`** — add to the
existing `@Suite("Fixture app")`, both Mongo-gated:

- `"GET /notes/:title with no such note is 404"` — `withApp(configure:
  CumulusFixtures.configure)`, `deleteAll` the notes collection, `GET
  /notes/nope` → `.notFound`. This is the end-to-end proof that a thrown
  `ModelNotFound` reaches Vapor's `ErrorMiddleware` as a 404 through a real
  route; the conformance itself is unit-pinned above.
- `"GET /notes/:title renders the found note"` — seed one `Note` through
  `app.cumulus.database.current!.mongo[Note.collection].insertEncoded`,
  `GET /notes/Ada` → `.ok`, body equals `PagesHome(note:).renderedHTML()`.

**`Tests/CumulusDataTests/CompileFailTests.swift`** — `@Suite("Compile-fail
fixtures")`, skipped when `swiftc` is not on `PATH` (copy
`SourceLocationTests.swiftcRuns`'s shape). Mechanism, probed on this
machine (Swift 6.4, swiftbuild build system, `.build/debug` →
`out/Products/Debug`):

```
swiftc -typecheck -I <root>/.build/debug \
  -Xcc -fmodule-map-file=<each *.modulemap under
        .build/out/Intermediates.noindex/GeneratedModuleMaps/> \
  -Xcc -fmodule-map-file=<each */Sources/*/include/module.modulemap under
        .build/checkouts/, excluding paths containing Benchmarks or Tests> \
  Tests/CumulusDataTests/CompileFail/wrong-root-keypath.swift
```

Without the module maps the import fails with `missing required module
'_NumericsShims'` / `'CNIOAtomics'` (probed) — so the test **must** include
a positive control: the same fixture with the marked line removed (write
it to a temp file at runtime) exits 0. Without that control a
missing-module error would make the negative pass vacuously. Locate
`<root>` from `#filePath` (the goldens do the same), and resolve
`.build/debug` with `realpath` — it is a symlink under both build systems.
The negative asserts exit ≠ 0 **and** stderr contains
`wrong-root-keypath.swift:<line>:` for the marked line **and** the
diagnostic's model names. Probe wording against the real `Predicate`: with
a generic stand-in (`func == <M: Model, V>(KeyPath<M, V>, V) ->
Pred<M>`, `static func where(_: Pred<Self>...)`) the 6.4 compiler reports
`cannot convert value of type 'KeyPath<Category, String>' to expected
argument type 'KeyPath<Post, String>'` at the `\Category.name` column; the
real operator set may move the error to `Predicate<Category>` vs
`Predicate<Post>` — pin whatever the probe shows on **both** toolchains,
and keep the model names as the load-bearing substring. Under the
`treatAllWarnings(as: .error)` rule the fixture must be warning-free
apart from the intended error (the control run proves it).

**Existing tests / goldens.** No golden changes. `ModelTests.swift`'s two
conformances gain an `id` — the pluralisation assertions are untouched,
so not a regression. No template goldens are involved.
`CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` is not
required: the generator's template files do not change (Non-Goals), and
the generated app's `Note` already has `id`.

## Non-Goals

- **No aggregation builder, `Match`/`Group` public types, `$project`,
  `$setIntersection`, or raw pipelines** — #107 is closed for M1 (ADR §9);
  `count(groupedBy:)` is the whole aggregation surface. Do not make the
  `groupPipeline` accessor public (`Document` stays out of the public API,
  ADR §12; #109 will scan for it).
- **No text search** (#108), **no `insert`/`save`/`delete`/`update`**
  (importer issue / M2), **no cursor streaming or `AsyncSequence`
  terminals**, **no `includes`/eager loading** (ADR §5 rejected it), no
  `Query` instance-member scopes (`extension Query where M == Post`) —
  additive later, per ADR §3.
- **No `find(id:)`, `find(slug:)` or any labelled finder** — ADR §4
  rejected labels; `find(\.id, id, on:)` is the spelling.
- **No `$regex`, `$elemMatch`, `$size`, `$all`, `$not`, paths into array
  elements, or `.contains` on strings** — the predicate set is exactly the
  one Prose needs. `like`-style search is #108's.
- **Do not merge same-field predicates or "optimise" `$and` away**; do not
  dedupe or re-order sort keys; do not add `distinct`, `pluck`, `sum`,
  `min`, `max`.
- **Do not expose `Document`, `Primitive`, `Sorting`, `FindQueryBuilder`
  or any MongoKitten type** in a public signature; `db.mongo` remains the
  only escape hatch.
- **Do not touch `Sources/cumulus/AppTemplate/**`** — the generated app's
  `Note` and `configure` need nothing from this issue; the port issues
  (#121, #124) are the first consumers. Changing the template would pull
  the three-minute generator build into this PR for no criterion. If the
  reviewer wants the fixture/template inventory kept "in step" per the
  fixture README, that is a one-line follow-up chore, not this PR.
- **Do not extract a shared "seed ten documents" helper** into
  `CumulusTesting` — two suites, two private seeders; extract when a third
  appears.
- **Do not add `#expect(processExitsWith:)` exit tests** for the
  `preconditionFailure` paths, and do not convert those traps into thrown
  errors — ADR §2 chose the trap.
- **Do not edit ADR 0013** for the `Model.id` requirement, the `$and`
  choice, or the `SortOrder` name — accepted records are never edited
  (`docs/adr/README.md`); the PR body records them.
- **Do not re-enable CI**, do not add a container step to `bin/check`; the
  Linux probe is manual and goes in the PR body.
- **Do not put the compile-fail run in `bin/check` as a shell step** — it
  is a Swift Testing case so the gate's three steps stay literally what
  the script's header says.

## Risks

- **Operator overload resolution / type-checker time.** Six global
  operators × (non-optional, optional-field, optional-value) shapes, all
  constrained to `M: Model`, sit next to the stdlib's `KeyPath ==
  KeyPath`. Probe, before writing tests: `\.status == .published`
  (implicit member through `V`), `\.publishedAt <= .now` (`Date.now` via
  the optional-field overload), `\.publishedAt == date` vs `\.publishedAt
  == nil` vs `\.id == optionalID` (ambiguity between the optional-field
  and optional-value `==`), and `Post.where(\.id != featured.id, …)`
  inside a variadic call. If `\.id == optionalID` is ambiguous, drop that
  overload (Understanding 1) rather than add `@_disfavoredOverload` —
  memory from #102: Swift ranks by availability/specificity in ways that
  silently pick the wrong candidate. Watch `swift build` for
  "expression too complex" on the ADR's `live` scope; if it appears, the
  fix is narrower constraints, not a type-erased predicate.
- **Compile-fail harness portability (Linux).** The module-map recipe was
  probed only on macOS/swiftbuild. Swift 6.2 in `swift:6.2-noble` may use
  the native build system: modules under `.build/<triple>/debug/` (and
  possibly `…/debug/Modules/`), C-target maps at
  `.build/<triple>/debug/<CTarget>.build/module.modulemap`, and no
  `GeneratedModuleMaps/`. The test should search all three map locations
  and pass both `<debug>` and `<debug>/Modules` as `-I`; probe inside the
  container on its native filesystem (`git archive "$(git write-tree)" |
  docker run -i … tar -x`, then `swift build --build-tests && swift test
  --filter CompileFail`), and record the result in the PR body. If the
  harness cannot be made to run there in reasonable time, gate the suite
  on macOS with the same `.enabled(if:)` courtesy and file a follow-up —
  do not drop the pin.
- **`.build` layout is an internal contract.** `.build/debug` as a symlink
  and `GeneratedModuleMaps/` are SwiftPM implementation details; a
  toolchain bump can move them. The positive control turns such a move
  into a loud failure rather than a vacuous pass; say so in the test's doc
  comment.
- **`req.db` traps without a connection.** Any fixture test that requests
  `/notes/...` without the Mongo gate crashes the whole test process
  (`preconditionFailure`), taking every other suite with it. Both new
  fixture cases carry the gate; a reviewer should check no ungated case
  can reach that route.
- **`GroupRow` decoding.** `$sum: 1` returns Int32; BSON's decoder
  widening to `Int` is expected but unverified — the integration case
  pins it. A `nil` `_id` under a non-optional `V` throws (BSON's
  `BSONValueNotFound`, not `DecodingError` — #102's finding); documented,
  not caught.
- **`Model.id` requirement ripples to hand conformances.** Only
  `ModelTests.swift` in the repo (grepped on master); the port has none.
  Any external `.package(path:)` consumer with a hand conformance would
  break — none exists.
- **`Predicate` values are encoded at construction with a trap on
  failure.** `encodePrimitive` throws only for a value whose `encode(to:)`
  throws — unreachable for the stdlib/Foundation/enum types models use.
  Keep the trap message specific (model, path, error text).
- **Mongo `!=`/`$nin` match missing fields** (`\.id != x` also matches
  documents without `_id`, irrelevant; `\.handle != ""` on an optional
  field matches documents lacking `handle` — exactly what
  `with_handle`'s `where.not(handle: [nil, ""])` does *not* want). The
  port spells `with_handle` as `\.handle != nil, \.handle != ""`; note it
  in the operator doc comment so #121 does not trip on it. No framework
  change.
- **`exists` after `sort`** sends a sort with `limit 1` — correct and
  cheap with an index, but a sorted `exists` on an unindexed field is a
  collection sort; `hasMore` in the port is on `byPublicationDate`, which
  #106 indexes. Nothing to do here beyond the doc comment.

## Complexity Assessment

**high — the label holds.** The surface is wide (six operators × three
KeyPath shapes, six factories, four builders, six terminals, a Vapor
error type, a protocol change, a pipeline decoder), every predicate must
be pinned twice (document emission without Mongo, behaviour with it), the
optional-field/optional-value overloads sit on Swift's overload-ranking
edge and need probing rather than reasoning, and the compile-fail pin
requires a new `swiftc -typecheck` harness whose module-map recipe has
been verified on one platform only. Each piece is individually small; the
count and the two probe-gated decisions are what make it high rather than
medium.

## Amendment 1 — review of PR #138

The review's one Blocking finding: `foundNoteRenders`
(`Tests/CumulusFixturesTests/FixtureAppTests.swift:83-100`) inserts a
`Note` and then `GET`s it, while `FixtureModelTests` (`:29` and `:49`)
runs `collection.deleteAll(where: [:])` on the same `notes` collection.
Swift Testing schedules the two suites — and the two cases inside
`FixtureModelTests` — in parallel, so the wipe can land between the insert
and the read (reproduced: 1 failure in 6 runs, 404 instead of 200).
`bin/check:39` runs `swift test --skip-build` with no filter, so the flake
would gate merges to `master`.

Chosen direction: `FixtureModelTests` deletes only the documents it
created, by `_id`. Not chosen: a `.serialized` parent over the fixture
suites (slower, and it hides the real defect — a test that empties a
shared collection).

### Is delete-by-id alone sufficient?

Yes. Audited every assertion in the two suites that touch `notes`:

- `FixtureModelTests.roundTripsThroughItsCollection` — inserts a note
  with a fresh `ObjectID()`, reads it back with
  `findOne(["_id": note.id], as: Note.self)`, compares for equality.
  Scoped to its own id.
- `FixtureModelTests.decodesAHandInsertedDocumentMissingDefaultedFields`
  — inserts a raw document under a fresh `ObjectID()`, reads it back with
  `findOne(["_id": id], as: Note.self)`, asserts the defaulted fields.
  Scoped to its own id.
- `FixtureAppTests.missingNoteIs404` — requests
  `/notes/absent-<UUID>`; a title no test ever inserts. Scoped by unique
  title; already cleans up nothing because it inserts nothing.
- `FixtureAppTests.foundNoteRenders` — inserts a note titled
  `Ada-<UUID>`, requests it, then `deleteOne(where: ["_id": note.id])`.
  Scoped by unique title and already deletes by id.

No case counts, lists (`all`), or otherwise reads `notes` without an
`_id` or unique-title filter, so nothing depends on the collection being
empty. The `deleteAll` calls are pure housekeeping (they pre-date this PR
— `git diff master` on the file is empty — and were harmless only while
`FixtureModelTests` was the sole writer). Replacing each with a
delete-by-id after the read is the whole fix; no assertion needs
re-scoping. Leftovers from a case that fails between insert and delete are
inert: every reader filters on an id or a per-run UUID title, and the
fixture app's `GET /` renders `PagesController.note`, an in-memory value.

### Other suites that touch a shared collection — audited, none need work

`grep -rn 'deleteAll\|db\[\|mongo\[' Tests` finds three more users:

- `Tests/CumulusDataTests/QueryIntegrationTests.swift:80-81` —
  `deleteAll(where: [:])` on `articles`, but the `Article` model is
  `private` to that file, the suite is `.serialized`, and no other suite
  names the collection. Its assertions *do* depend on exactly ten
  documents, which is why it must keep the wipe; safe because it is the
  sole writer. No change.
- `Tests/CumulusDataTests/DatabaseTests.swift:75-78` —
  `deleteAll(where: [:])` on `database_probe`; the only case in the repo
  that names that collection, and its read is by `_id`. No hazard today;
  leave it (see Non-Goals).
- `Tests/CumulusFixturesTests/FixtureTemplateTests.swift` — no Mongo.

`Tests/CumulusDataTests/ModelMacroTests.swift` and
`Tests/CumulusCLITests/NewCommandTests.swift` match `notes`/`Note` only as
a field name and a generated file path; neither opens a collection.

### Files to Touch

- `Tests/CumulusFixturesTests/FixtureModelTests.swift` — in both Mongo
  cases, remove `try await collection.deleteAll(where: [:])` and add
  `_ = try await collection.deleteOne(where: ["_id": <id>])` after the
  last assertion (`note.id` in the first case, `id` in the second), the
  same shape `foundNoteRenders` already uses. Update the suite doc comment
  if it still implies the collection is reset.
- `Sources/CumulusData/Query.swift:56-58` — the review's repeated-`sort`-
  key nit, accepted because it is one `///` clause on text this PR added:
  state that sorting a key already present moves it to the end of the
  sort (BSON `Document`'s subscript setter removes the old entry and
  appends — verified in `.build/checkouts/BSON/Sources/BSON/Document/
  Document+Subscripts.swift`, the remove-then-`appendValue` branch), so
  `sort(\.a).sort(\.b).sort(\.a, .descending)` emits `["b": 1, "a": -1]`.
  Doc comment only; no behaviour change, no new test (no Prose scope
  re-sorts a key).
- PR #138 body — delete the "Follow-ups (not filed yet)" bullet about
  `FixtureModelTests`' `deleteAll`; it is fixed here, not deferred. No
  ledger box: nothing is being filed.

No source target other than the one doc comment changes. No golden, no
ADR, no `docs/issues/m1/README.md` change.

### Order of Operations

1. Rebase/confirm the branch is at the reviewed head; `swift build
   --build-tests` once so the loop below can use `--skip-build`.
2. Edit `FixtureModelTests.swift`: swap each `deleteAll(where: [:])` for
   a trailing `deleteOne(where: ["_id": …])`. Keep the insert-before-read
   order; the delete goes *after* the `#expect`/`#require` lines so a
   failure leaves the document for inspection (harmless, per above).
3. Grep the Tests tree for `deleteAll(where: [:])` and confirm only the
   two sole-writer sites (`QueryIntegrationTests`, `DatabaseTests`)
   remain.
4. Add the one-clause `///` note to `Query.sort` in `Query.swift`.
5. `swift format lint --strict` on both files; rebuild.
6. Run the verification loop in Test Strategy (Mongo up, then refused
   port).
7. Amend the PR body: remove the follow-up bullet, add the loop result
   (runs × green) and the `bin/check` result. Commit as a review-response
   commit on `issue-104-query-builder`; push.

### Test Strategy

No new test cases: the fix removes the cross-suite write, and every
existing assertion is already id- or UUID-scoped. Proof is repetition,
not a new pin.

- **Race gone (Mongo up on :27017):** `for i in $(seq 1 10); do swift
  test --skip-build --filter CumulusFixturesTests || echo "FAIL run $i";
  done` — 10 consecutive runs (the review reproduced the flake within 6),
  expect 12 tests green every run and no `FAIL` line. Then at least one
  full `swift test --skip-build` (what `bin/check` runs) to prove the
  fixture suites also coexist with `CumulusDataTests`' Mongo cases.
- **Skip path unchanged:** `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/x
  swift test --skip-build --filter CumulusFixturesTests` — the two
  `FixtureModelTests` Mongo cases and the three gated `FixtureAppTests`
  cases skip; `collectionNameIsDeclared`, `getRootRendersTheHomePage`,
  `unknownRouteIs404` and the template cases still run; no trap.
- **Existing tests/goldens:** none change. `QueryTests` sort cases
  (`sortKeysKeepCallOrder`, `descendingSortsAreMinusOne`, the description
  pin) are untouched because the `Query.swift` change is comment-only.
- **Gate:** `bin/check` green, stated in the PR body.

### Non-Goals

- **`Predicate`/`SortOrder` vs Foundation ambiguity** (review
  non-blocking 1): a rename is an ADR decision; the user files the issue
  separately. Do not rename, alias, or add a `typealias` here.
- **Direct `FindCommand` assertion** (non-blocking 2): do not make
  `cursor(in:)` `package` or add `findCommand(on:)`.
- **Nits other than the `sort` clause:** `Predicate` statics stay
  internal; `samFieldPredicatesAreKept` keeps its spelling; the
  `FixtureAppTests.swift:56-59` comment is left as written (after the fix
  its one-way claim is simply true; rewording is optional and out of
  scope).
- **Do not `.serialized` the fixture suites** or add a shared parent
  suite; the direction is delete-by-id.
- **Do not touch `DatabaseTests`' `deleteAll` on `database_probe`** or
  `QueryIntegrationTests`' wipe of `articles`; both are sole writers and
  the latter's ten-document assertions require it.
- **Do not add a shared "clean collection" helper to `CumulusTesting`**;
  two `deleteOne` lines do not justify one.
- **Do not add a `defer`/cleanup wrapper**; Swift `defer` cannot `await`,
  and leaked rows are inert by construction.

### Risks

- The flake was reproduced at ~1 in 6; ten green runs is strong but not
  proof. If it recurs after the fix, the remaining suspect is the two
  `FixtureModelTests` cases racing *each other* (also fixed by this
  change) — look for any new `deleteAll` before blaming scheduling.
- `deleteOne` after the assertions means a failing case leaves a document;
  `notes` in `cumulus_test` grows by one per failed run. Acceptable, and
  matches what `foundNoteRenders` already does.
