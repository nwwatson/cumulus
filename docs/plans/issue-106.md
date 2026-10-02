# Issue #106: Index migrations: declarative `static var indexes` diffed against the live database by `cumulus db prepare`

## Understanding

Ship the index half of ADR 0013 §8: a model declares its indexes as an
array literal of `Index<Self>` values built from its own KeyPaths, the app
registers its model types in `app.cumulus.models`, and one idempotent
command — `App db prepare`, wrapped by `cumulus db prepare` — lists the
live indexes of every registered model's collection, diffs them against the
declarations, creates what is missing, reports what differs or is
undeclared, and exits with a status a deploy gate can read. Nothing is ever
dropped without `--prune` (undeclared) or `--force` (conflicting).

What exists on `origin/master` today (audited criterion by criterion):

| Criterion | State |
|---|---|
| `Model.indexes` / `Index<M>` | Absent. `Sources/CumulusData/Model.swift` has `collection`, `id`, `fieldPath(_:)` only. `Predicate<M>.path(_:)` (`Predicate.swift:33`) is the existing KeyPath → path resolver with the ADR 0013 §2 trap; `Index` reuses it. |
| `app.cumulus.models` | Absent. `app.cumulus` (`Sources/CumulusCore/Cumulus.swift`) is a value struct holding `application`; `app.cumulus.database` (`DatabaseConfiguration.swift`) is the precedent for hanging state off it through `Application.storage`. |
| `App db prepare` subcommand | Absent. Vapor exposes `app.asyncCommands.use(_:as:)` and `AsyncCommandGroup`/`AsyncCommand` (ConsoleKit 4.16.1, re-exported by Vapor); `app.execute()` runs whichever command the arguments name, `serve` by default. |
| `cumulus db prepare` | Absent. `Sources/cumulus/CLI.swift` lists `New, Generate, Dev, Routes`. `Dev` + `Builder` + `runToCompletion` are the subprocess pattern to copy. |
| Generated `bin/setup` line | Absent. `bin/setup` runs toolchain check → mongosh ping → `bin/check`. |
| Generated Dockerfile entrypoint | **Does not exist.** `Sources/cumulus/AppTemplate/Dockerfile` has a bare `CMD ["./App", "serve", …]` and no `ENTRYPOINT`, no `bin/docker-entrypoint`. See below. |
| Generator two-way tree test | Exists (`NewCommandTests.generatedTree`), so any new template file must be listed. |

**Where the issue's assumptions do not match the code — and what this plan
does about each:**

1. **There is no generated Dockerfile entrypoint to put `db prepare` in.**
   Issue #119 owns `bin/docker-entrypoint` (its body: "`ENTRYPOINT
   ["./bin/docker-entrypoint"]` — runs `./App db prepare` then `exec
   "$@"`"), and this issue's own criterion says "19 wires the container;
   this issue ships the command". This plan therefore adds the `db prepare`
   line to `bin/setup` only and leaves `Dockerfile` untouched. The
   generator test that forbids `--prune`/`--force` scans **every** generated
   file, so it will cover `bin/docker-entrypoint` the day #119 adds it; the
   implementer leaves a comment on #119 saying so (step 14). Not inventing
   an entrypoint here keeps #119's non-root/asset/`/up` design in one place.
2. **An error thrown from a Vapor command is a crash, not an exit code.**
   `app.execute()` rethrows, the generated `Entrypoint.main` rethrows, and
   the Swift runtime traps on an error at top level — probed 2026-10-02
   with a scratch `@main enum { static func main() async throws { throw … } }`:
   `Fatal error: Error raised at top level: boom`, exit 133 on macOS (SIGTRAP;
   132 on Linux). A `--check` gate or a conflict report must not end in a
   backtrace, so the framework command owns its exit: it prints the report,
   closes the pool it opened (`Database.close()`, `package`) and calls
   `exit(1)` for the non-zero outcomes; success returns normally and
   `Entrypoint` shuts the app down and exits 0. This is a code comment on
   the command, not an ADR.
3. **`listIndexes` on a collection that does not exist yet is a server
   error** (code 26 `NamespaceNotFound`, probed against MongoDB 8.0.26 via
   `mongosh`), and MongoKitten surfaces it as a thrown
   `MongoGenericErrorReply` (`executeCodable` falls back to decoding the
   error reply when `MongoCursorResponse` fails to decode). The preparer
   treats code 26 as "no indexes"; `createIndexes` then creates the
   collection (`createdCollectionAutomatically: true`).
4. **Mongo persists `sparse: false` / `unique: false` when they are sent
   explicitly** and omits them otherwise (probed: an index created with
   `sparse: false` lists as `"sparse": false`; one created without the key
   lists without it). So the encoder leaves `CreateIndexes.Index.unique`
   /`.sparse` as `nil` when false, and the comparator reads an absent flag
   as `false`. Otherwise a second run would see a phantom conflict.
5. **Index name conflicts come in two Mongo shapes**: same name, different
   spec → code 86 `IndexKeySpecsConflict`; same keys, different name → code
   85 `IndexOptionsConflict`. Both are refused by the server, so the diff
   reports both as conflicts *before* sending anything (the name is derived
   from the keys, so the second shape only arises from a hand-made index).
6. **The branch is three docs-only commits behind `origin/master`**
   (`#110`'s merge: `docs/plans/issue-110.md`, `docs/perf/inner-loop.md`,
   `bin/bench-rebuild`, ledger line for #110). No source file differs.
   Rebase is step 0.
7. **`MongoGenericErrorReply` lives in the `MongoClient` module**, which
   `MongoKitten` re-exports only symbol-by-symbol (`MongoConnection`,
   `MongoCluster`, `MongoConnectionPool` — `Exports.swift`), so catching it
   by type needs `import MongoClient` and the `MongoClient` product on the
   `CumulusData` target. Same package, not a new dependency — exactly the
   `MongoCore` precedent already in `Package.swift`, and ADR 0015 lists
   `MongoClient` among the driver modules permitted under
   `Sources/CumulusData/`.

Interpretations fixed here where the issue is silent:

- **`sparse`** is accepted and encoded (ADR 0013 §8 names it) although no
  Prose index needs it; it costs one Bool.
- **Descending keys are not offered.** ADR 0013 §8: "ascending keys in
  declaration order". A Mongo index serves both sort directions for a
  single key, and the only compound index Prose needs
  (`status`+`publishedAt`) is read with an equality on `status`, so
  direction is irrelevant. #108 extends the type for text keys; direction
  can come with a real pull.
- **Index names are Mongo's defaults** (`<path>_1` joined by `_`), so a
  hand-run `db.posts.createIndex({slug: 1})` and `db prepare` agree on the
  name — the idempotence the issue relies on.
- **"Nothing to do" counts undeclared indexes as nothing to do.** They are
  reported every run, but without `--prune` they are not a pending change,
  so `--check` exits 0 over them. A deploy with an old index lying around
  must not be blocked by a gate that cannot fix it.
- **Mongo-side failures are per index.** Indexes are created one
  `createIndexes` call at a time (the issue wants "one line per
  creation"; Mongo rejects an empty `indexes` array, code 2, and aborts a
  whole batch on the first failure). On a failure the already-created
  indexes stay — Mongo has no transaction for DDL — and the report says
  which were created before the error.

## Milestone

**M1 — Public Prose, read-only** (PRD §5). The pull is Prose's
`db/structure.sql`: `CREATE UNIQUE INDEX "index_categories_on_slug"` (line
25), `"index_tags_on_slug"` (27), `"index_identities_on_handle"` (46), and
the posts/pages indexes the issue cites. Without the unique `slug` indexes
#122's importer can write duplicates that `find(\.slug, …)` then resolves
arbitrarily; without `status_1_publishedAt_1` every listing in #124 is a
collection scan. #119 runs this command at container start and #121 declares
the port's indexes with this type. PRD §4.1 names index migrations as the
only M1 migration mechanism; §4.6 lists `cumulus db prepare`.

## ADR Coverage

**ADR 0013 §8 (accepted) covers every app-facing type and spelling this
issue adds**: `static var indexes: [Index<Self>]` with default `[]` as an
array literal (result builder rejected), `Index(_ keys: PartialKeyPath<M>...,
unique: Bool = false, sparse: Bool = false)`, ascending keys in declaration
order, `app.cumulus.models` as the registration point, and `cumulus db
prepare` as the only creator. §10 places `models` under `app.cumulus` as a
CumulusData extension of the CumulusCore namespace. ADR 0015's inventory is
unchanged by this plan: `Index<M>`'s public signature mentions `FieldPath`
and `Bool` only; `models` is `[any Model.Type]`; every driver type
(`CreateIndexes.Index`, `MongoIndex`, `MongoGenericErrorReply`) stays at
`package` or internal visibility, so `DriverBoundaryTests`' allowlist does
not change.

Not covered by an ADR, and not needing one: the command-line flags
`--check`, `--prune`, `--force`, the report's line format, and the
register-on-connect decision are command-line and implementation surface
spelled out by the issue body, not Swift API; they are documented in
`docs/cli/db-prepare-output.md` and `///` comments. **No `/design-api`
needed.** If a reviewer judges the `exit(1)`-from-a-command behaviour
(Understanding item 2) worth a record, it would be a one-paragraph
`extends 0013` note, not a blocker.

## Files to Touch

### CumulusData — the type, the diff, the command
- `Sources/CumulusData/Model.swift` — add the requirement `static var
  indexes: [Index<Self>] { get }` with `///` (Rails: `add_index` in a
  migration; divergence: declared on the model, diffed by name) and the
  default `extension Model { public static var indexes: [Index<Self>] { [] } }`.
- `Sources/CumulusData/Index.swift` (new) — `public struct Index<M: Model>:
  Sendable, Equatable, CustomStringConvertible`. `public init(_ keys:
  PartialKeyPath<M>..., unique: Bool = false, sparse: Bool = false)` resolves
  each key eagerly through `Predicate<M>.path(_:)` (same ADR 0013 §2 trap for
  a computed/array/optional-chained path) so the stored value holds
  `[FieldPath]`, not KeyPaths (a `PartialKeyPath` is not `Sendable`); traps
  with a message naming the model on an empty key list or a repeated path.
  Public reads: `fields: [FieldPath]`, `unique`, `sparse`, `name: String`
  (`fields.map { "\($0.string)_1" }.joined(separator: "_")` → `slug_1`,
  `status_1_publishedAt_1`, `seo.title_1`), `description` (`{ status: 1,
  publishedAt: 1 } unique`). `package var specification: IndexSpecification`
  erases `M` for the planner.
- `Sources/CumulusData/IndexPlan.swift` (new, all `package`) —
  `IndexSpecification: Hashable, Sendable` (`collection`, `name`, `keys:
  [IndexKey]`, `unique`, `sparse`), `IndexKey: Hashable, Sendable` (`path:
  String`, `order: Int32` — always `1` today; #108 widens it),
  `LiveIndex: Hashable, Sendable` (same fields, built from a `MongoIndex`:
  `key` document walked in order, values accepted as `Int32`/`Int`/`Double`;
  absent `unique`/`sparse` → `false`), and `IndexPlan` with the pure
  `static func diff(declared: [IndexSpecification], live: [LiveIndex],
  prune: Bool, force: Bool) -> IndexPlan` producing `creates`, `conflicts:
  [(declared, live)]` (same name with different keys/unique/sparse, **or**
  same keys under another name), `undeclared` (live names not declared,
  `_id_` excluded), `drops` (undeclared when `prune`; the live side of each
  conflict when `force`, in which case the conflict moves to `creates`), and
  `isEmpty` (`creates`, `conflicts`, `drops` all empty — `undeclared`
  alone is not a pending change).
- `Sources/CumulusData/IndexPreparer.swift` (new, `package`) — `struct
  IndexPreparer` with `static func prepare(models: [any Model.Type], on db:
  Database, options: IndexPrepareOptions) async throws -> IndexReport`.
  Per model (in registration order): `db.mongo[M.collection].listIndexes()
  .drain()` (catch `MongoGenericErrorReply` with `code == 26` → `[]`), build
  `LiveIndex`es, `IndexPlan.diff`, then — unless `options.check` — drop
  each `drops` entry (`dropIndex(.name(_:))`), then create each `creates`
  entry with one `createIndexes([spec])` call whose `CreateIndexes.Index`
  has `unique`/`sparse` set only when `true`; a thrown
  `MongoGenericErrorReply` becomes `IndexPrepareError.serverRefused(
  collection:, index:, code:, codeName:, message:)` carried in the report
  (not rethrown) and stops the run. `IndexReport` holds the per-collection
  plans, the created/dropped names, the optional error, and `lines(check:)
  -> [String]` plus `exitStatus(check:) -> Int32` — the whole contract
  below, computed without I/O so it is unit-testable. `IndexPrepareOptions`
  = `check`, `prune`, `force` Bools.
- `Sources/CumulusData/DatabaseCommands.swift` (new, internal) — `struct
  DatabaseCommandGroup: AsyncCommandGroup` (`commands: ["prepare":
  DatabasePrepareCommand()]`, help "Database maintenance") and `struct
  DatabasePrepareCommand: AsyncCommand` with `Signature` flags `check`,
  `prune`, `force` (ConsoleKit `@Flag(name:help:)`; the `prune` help text is
  a `static let pruneHelp` ending "run it only after every instance of the
  previous app version has drained — a running old version may still be
  using the index", `force` help says "drops and rebuilds conflicting
  indexes; data-affecting on a unique index"). `run`: `guard let db =
  context.application.cumulus.database.current` (else print the `req.db`
  advice and `exit(1)`), `let models = context.application.cumulus.models`,
  call the preparer, print `report.lines(check:)` through
  `context.console.output`, and if `exitStatus != 0`: `await db.close()`
  then `exit(status)` with the comment from Understanding item 2.
- `Sources/CumulusData/Models.swift` (new) — `extension Application.Cumulus
  { public var models: [any Model.Type] { get; nonmutating set } }` backed
  by a private `ModelsKey: StorageKey` (`Value = [any Model.Type]`; probed
  `Sendable` under `-swift-version 6 -strict-concurrency=complete`). `///`
  explains the Rails divergence (no runtime class enumeration; one list in
  `configure`).
- `Sources/CumulusData/DatabaseConfiguration.swift` — in `connect(to:)`,
  after storing the database: `application.asyncCommands.use(
  DatabaseCommandGroup(), as: "db")`. Comment: the command needs a
  connection, so the connection registers it; `connect` is already
  once-only, so the registration is too.
- `Package.swift` — `CumulusData` gains `.product(name: "MongoClient",
  package: "MongoKitten")` beside the existing `MongoCore` product, with the
  same "same package, not a new dependency" comment (Understanding item 7).

### cumulus-cli — the wrapper
- `Sources/cumulus/Db.swift` (new) — `struct Db: ParsableCommand`
  (`commandName: "db"`, abstract "Database maintenance for the app in the
  current directory.", `subcommands: [Prepare.self]`) and `struct Prepare:
  ParsableCommand` with `@Argument directory = "."`, `@Flag check`, `@Flag
  prune` (help text contains the "fully drained" sentence), `@Flag force`.
  `run()`: validate the directory with the helper below; `Builder(app:)
  .build()` — on failure `throw ExitCode.failure` (swiftc output already
  reached the terminal); `binaryPath()`; run `[binary, "db", "prepare"] +
  flags` via `runToCompletion` with inherited stdio and `currentDirectoryURL
  = app`; `throw ExitCode(status)` when non-zero, `ExitCode.failure` on
  `.uncaughtSignal`. `static func appArguments(check:prune:force:) ->
  [String]` is the pure, pinned forwarding.
- `Sources/cumulus/Dev.swift` — extract the Package.swift/`app/` guard into
  `static func applicationDirectory(_ directory: String) throws -> URL`
  (internal, throws `DevError.notAnApplication`) and call it from `Dev.run`
  and `Db.Prepare.run`; behaviour unchanged.
- `Sources/cumulus/CLI.swift` — `subcommands: [New.self, Generate.self,
  Dev.self, Db.self, Routes.self]`.

### `cumulus new` template
- `Sources/cumulus/AppTemplate/app/config/configure.swift` — after
  `connect()`: `app.cumulus.models = [Note.self]` with a two-line comment
  ("every model with indexes goes here; `cumulus db prepare` creates them").
- `Sources/cumulus/AppTemplate/app/models/Note.swift` — add `static var
  indexes: [Index<Note>] { [Index(\.title)] }` and one `///` bullet (the
  title lookup the example controller would do; `cumulus db prepare` creates
  `title_1`).
- `Sources/cumulus/AppTemplate/bin/setup` — after `bin/check`: `echo "==
  Preparing the database (indexes) =="` then `swift run App db prepare`
  (plain — no flags; comment says why: a rolling deploy shares the database
  between versions, and `--prune`/`--force` belong to a hand-run after the
  old version is drained). `bin/check` already requires Mongo, so this runs
  only when it is reachable.
- `Sources/cumulus/AppTemplate/README.md` — a "Database indexes" paragraph:
  declare on the model, register in `configure.swift`, run `cumulus db
  prepare` (or `swift run App db prepare`) — idempotent, safe at every
  deploy; "`--help` lists the options that drop indexes" — **without
  spelling the flags**, so the tree-wide generator scan has no exemption.
- `Sources/cumulus/AppTemplate/Dockerfile` — **unchanged** (#119;
  Understanding item 1).

### Fixture app (kept in step with the template, per its README)
- `Sources/CumulusFixtures/Models/Note.swift` — same `indexes` as the
  template's `Note`.
- `Sources/CumulusFixtures/CumulusFixtures.swift` — `app.cumulus.models =
  [Note.self]` after the connect `do/catch` (registration does not need a
  connection).
- `Sources/CumulusFixtures/README.md` — the `Note` bullet gains "declares
  one index (#106)"; the `configure` paragraph gains the registration.

### Tests
- `Tests/CumulusDataTests/IndexTests.swift` (new) — name derivation,
  option encoding, description, equality, the two traps' messages are
  documented (no death tests).
- `Tests/CumulusDataTests/IndexPlanTests.swift` (new) — the pure diff
  table and the `lines`/`exitStatus` contract.
- `Tests/CumulusDataTests/IndexIntegrationTests.swift` (new) — the Mongo
  matrix.
- `Tests/CumulusDataTests/CompileFail/wrong-root-index-keypath.swift` (new)
  and a case in `CompileFailTests.swift`.
- `Tests/CumulusDataTests/DatabaseTests.swift` — one Mongo-gated case:
  `connect(to:)` registers `db`; one no-Mongo case: `models` round-trips
  through `app.cumulus`.
- `Tests/CumulusFixturesTests/FixtureModelTests.swift` — `Note.indexes`
  names `title_1`; Mongo-gated: preparing the fixture's models creates it
  on `notes` and a second run is empty (create-only on the shared
  collection — no delete, so the sole-writer rule holds).
- `Tests/CumulusCLITests/DbCommandTests.swift` (new) — parsing, forwarding,
  help text, non-application directory.
- `Tests/CumulusCLITests/NewCommandTests.swift` — placeholder/tree cases
  unchanged in shape; add the no-flags scan, the `bin/setup` positive
  control, the `configure.swift` registration assertion, and the
  `CUMULUS_GENERATOR_BUILD=1` `db prepare` run.

### Docs
- `docs/cli/db-prepare-output.md` (new) — the output contract table
  (below), the exit-status table, and the Dockerfile hand-off to #119.
- `docs/issues/m1/README.md` — tick line 101 (`#106`).
- `.claude/skills/cumulus-conventions/SKILL.md` — extend the existing
  "Indexes:" bullet (line 258) with: `cumulus db prepare` is idempotent and
  never drops without `--prune`/`--force`; `--check` is the gate; generated
  startup paths run it plain.

## Order of Operations

0. `git fetch origin && git rebase origin/master` — three docs-only
   commits; no conflicts expected.
1. **`Index<M>` and the protocol requirement** (`Model.swift`, `Index.swift`).
   Build. Verify with a scratch model in `IndexTests` that
   `[Index(\.slug, unique: true), Index(\.status, \.publishedAt)]` infers
   as `[Index<Post>]` (probed on 6.4: heterogeneous `PartialKeyPath<M>`
   variadics infer) and that a model without a declaration gets `[]`.
2. **`IndexPlan` and `IndexSpecification`/`LiveIndex`/`IndexKey`**
   (`IndexPlan.swift`) with `IndexPlanTests` — no Mongo, pure data. Pin the
   `_id_` exclusion, both conflict shapes, prune/force moves, `isEmpty`.
3. **`IndexReport.lines`/`exitStatus`** (in `IndexPreparer.swift`, still no
   I/O) with the rest of `IndexPlanTests`.
4. **`Package.swift`: `MongoClient` product**; then **`IndexPreparer.prepare`**
   against the driver. `swift build` must stay warning-free: `MongoIndex`
   is not `Sendable` — drain the cursor and convert to `LiveIndex` inside
   one function, never hold `[MongoIndex]` across an `await` boundary that
   crosses isolation.
5. **`app.cumulus.models`** (`Models.swift`) + the `DatabaseTests`
   round-trip case.
6. **`DatabaseCommandGroup`/`DatabasePrepareCommand`** and the
   registration in `connect(to:)`; `DatabaseTests` "connect registers db".
   Run `swift test --filter CumulusDataTests` with Mongo up and with
   `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/x` (skip path).
7. **`IndexIntegrationTests`** (Mongo matrix, step-by-step in Test
   Strategy). Loop it ≥10 times with `--skip-build` to prove the per-case
   collections do not race.
8. **Compile-fail fixture** + `CompileFailTests` case; confirm the control
   typechecks warning-free (the harness demands it).
9. **Fixture app**: `Note.indexes`, `models` registration, README,
   `FixtureModelTests` additions. `swift test --filter CumulusFixturesTests`
   both with Mongo and on the skip path.
10. **CLI**: `applicationDirectory` extraction, `Db.swift`, `CLI.swift`,
    `DbCommandTests`. `swift run cumulus db prepare --help` prints the
    drained sentence.
11. **Template**: `configure.swift`, `Note.swift`, `bin/setup`,
    `README.md`; `NewCommandTests` additions (no-flags scan, positive
    control, registration assertion). Then
    `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` with
    Mongo up — the nested run now also executes `App db prepare` (step 12
    below describes the assertions).
12. **Docs**: `docs/cli/db-prepare-output.md`, SKILL bullet, ledger tick.
13. `swift format --in-place --recursive Sources Tests`, `/preflight`,
    `bin/check`; then the Linux proof: `git archive "$(git write-tree)"`
    piped into a `swift:6.2-noble` container, `swift build` + `swift test
    --filter 'CumulusDataTests|CumulusCLITests'` (Mongo absent there — the
    skip path must be clean; `[any Model.Type]`'s `Sendable` and
    `exit(_:)` from Glibc are the two Linux-sensitive spots).
14. Comment on #119: "`db prepare` ships with #106; the Dockerfile
    entrypoint runs plain `./App db prepare` — `NewCommandTests.
    generatedFilesNeverPassPruneOrForce` scans every generated file, so the
    entrypoint is covered once it exists." Open the PR with the `bin/check`
    result, the generator-build result, the container result, and the
    ≥10-run loop result in the body.

## Test Strategy

Swift Testing throughout; no golden files change (no template-compiler
behaviour is touched); no driver mocks — every Mongo case hits the real
server through `app.cumulus.database.connect(to: TestDatabase.url)` inside
`withApp`, gated by the repo's `.enabled("MongoDB unreachable at
CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }` spelling.

**Why one shared database, not "a throwaway database named per test":**
`@Model("…")` collection names are compile-time constants and
`TestDatabase.url` is the one URL every suite shares (a second database
would need URL surgery on a string that may carry credentials and replica
hosts). Each Mongo case below therefore owns a **private model with a
unique collection name** (`index_create`, `index_idempotent`, …) in
`CumulusDataTests`, is its sole writer (fixture rule, #138 review), resets
it with `try? await db.mongo[C].drop()` at the start (the collection may
not exist yet — hence `try?`; the first assertion then proves
`listIndexes` reports only `_id_` or NamespaceNotFound), and drops it at
the end. Distinct collections per case keep Swift Testing's parallel runs
independent; verify with a ≥10-run `swift test --skip-build --filter
IndexIntegrationTests` loop.

**`@Suite("Index declarations")` — `IndexTests.swift`** (no Mongo; private
`@Model("index_articles") Article` with `slug`, `status`, `publishedAt:
Date?`, `categoryID: ObjectID?`, `seo: SEO` embedded)
- `derivesMongoDefaultNames`: `Index(\.slug).name == "slug_1"`;
  `Index(\.status, \.publishedAt).name == "status_1_publishedAt_1"`;
  `Index(\.seo.title).name == "seo.title_1"`; `Index(\.id).name == "_id_1"`
  (`\.id` resolves to `_id`, so the derived name is `_id_1`, which is not
  the server's `_id_` — pin both, so the planner can never confuse them).
- `preservesKeyOrder`: `Index(\.publishedAt, \.status).fields.map(\.string)
  == ["publishedAt", "status"]` and its name differs from the reversed one.
- `encodesOptions`: `specification.unique`/`sparse` default `false`;
  `Index(\.slug, unique: true, sparse: true)` sets both; `description` is
  `{ slug: 1 } unique sparse`.
- `defaultsToNoIndexes`: a private model without the declaration has
  `indexes.isEmpty`.
- `isStableAcrossEvaluations`: `Article.indexes == Article.indexes` (the
  computed static rebuilds the array; equality proves determinism).
- The empty-key and repeated-path traps are `preconditionFailure`s; Swift
  Testing has no death tests, so they are documented on `init`, not pinned
  (the repo's existing stance, `DatabaseTests`' closing comment).

**`@Suite("Index plan")` — `IndexPlanTests.swift`** (no Mongo; builds
`IndexSpecification`/`LiveIndex` values by hand)
- `createsWhatIsMissing`: declared `slug_1`, live `[_id_]` → one create,
  nothing else, `!isEmpty`.
- `nothingToDoWhenLiveMatches`: live `slug_1 unique` (absent `sparse`) vs
  declared `unique: true` → `isEmpty`.
- `absentFlagsReadAsFalse`: live `authorID_1` with `sparse: false` persisted
  vs declared default → no conflict (Understanding item 4).
- `conflictOnFlippedUnique`: same name, live not unique → one conflict,
  no create; `force: true` → one drop + one create, no conflict.
- `conflictOnSameKeysOtherName`: live `by_slug` on `{slug: 1}` vs declared
  `slug_1` → conflict (code-85 shape).
- `conflictOnReorderedCompound`: live `status_1_publishedAt_1` whose key
  document is `{publishedAt: 1, status: 1}` → conflict (order matters).
- `reportsUndeclaredWithoutDropping`: live `legacy_1` → in `undeclared`,
  not in `drops`, `isEmpty == true`; with `prune: true` → in `drops`.
- `neverTouchesTheIDIndex`: `_id_` is in neither `undeclared` nor `drops`
  even under `prune`.
- `linesAndExitStatus` (table-driven on `IndexReport`):

  | report | `--check` | lines contain | exit |
  |---|---|---|---|
  | empty plans, no models | no | `no models registered in app.cumulus.models`, `nothing to do` | 0 |
  | one create, performed | no | `create     posts.slug_1  { slug: 1 } unique`, `created 1 index` | 0 |
  | one create | yes | `would create  posts.slug_1  { slug: 1 } unique`, `--check: 1 change pending` | 1 |
  | nothing | yes | `nothing to do` | 0 |
  | one conflict, no force | either | `conflict   posts.slug_1  declared { slug: 1 } unique, live { slug: 1 }`, `1 conflict; rerun with --force to drop and recreate (data-affecting)` | 1 |
  | one undeclared, no prune | either | `undeclared posts.legacy_1  { legacy: 1 } (kept; --prune drops it)` | 0 |
  | one undeclared, prune | no | `drop       posts.legacy_1  { legacy: 1 }` | 0 |
  | server error on `posts.slug_1` | no | `error      posts.slug_1  <message> (DuplicateKey, code 11000)` and the names created before it | 1 |

**`@Suite("Index integration")` — `IndexIntegrationTests.swift`** (all
Mongo-gated; `@testable import CumulusData`; each case: its own private
model(s), `withApp`, connect, drop, act through `IndexPreparer.prepare`,
assert through `db.mongo[C].listIndexes().drain()` — the oracle the issue
names — then drop)
- `createsEveryDeclaredIndexOnAnEmptyCollection`: model declares
  `Index(\.slug, unique: true)`, `Index(\.status, \.publishedAt)`,
  `Index(\.categoryID, sparse: true)`; before: `listIndexes` throws code 26;
  after: names `["_id_", "slug_1", "status_1_publishedAt_1",
  "categoryID_1"]`, `slug_1.unique == true`, `categoryID_1.sparse == true`,
  `status_1_publishedAt_1.key` keys in declaration order; report has three
  `create` lines, exit 0.
- `secondRunCreatesNothing`: run twice; second report `lines` contain
  `nothing to do`; `listIndexes` identical before/after the second run
  (compare `[name, key, unique, sparse]` tuples).
- `flippedUniqueIsAConflictAndNothingIsDropped`: create `slug_1` by hand
  via `createIndexes` without `unique`; declared is `unique: true`; report
  has one `conflict` line naming both definitions, exit 1; `listIndexes`
  unchanged; then `force: true` → `drop` + `create`, `slug_1.unique == true`.
- `undeclaredIsReportedNotDropped`: hand-create `legacy_1`; prepare → line
  `undeclared index_undeclared.legacy_1 …`, exit 0, `legacy_1` still listed;
  `prune: true` → dropped, `drop` line.
- `checkWritesNothing`: empty collection, `check: true` → exit 1, `would
  create` lines, `listIndexes` still throws code 26 (nothing was created —
  not even the collection).
- `duplicateKeysSurfaceTheServerError`: insert two documents with the same
  `slug` via `db.mongo[C].insert`, declared `Index(\.slug, unique: true)` →
  report error line contains the collection name, `slug_1`, `E11000` and
  `DuplicateKey`, exit 1; `listIndexes` shows no `slug_1`.
- `preparesModelsInRegistrationOrder`: two models; the report's lines put
  the first model's collection first (the deploy log is predictable).

**`@Suite("Database lifecycle")` — existing, plus**
- `connectRegistersTheDbCommandGroup` (Mongo-gated): after `connect(to:)`,
  `app.asyncCommands.commands["db"] != nil`.
- `modelsRoundTripThroughTheNamespace` (no Mongo): `withApp { app in
  app.cumulus.models = [Article.self]; #expect(app.cumulus.models.count ==
  1); #expect(app.cumulus.models.first == Article.self) }` — compare with
  `ObjectIdentifier` or `==` on metatypes; default is `[]`.

**`@Suite("Compile-fail fixtures")` — existing, plus**
- `wrongRootIndexKeyPathDoesNotCompile`: fixture
  `wrong-root-index-keypath.swift` mirrors `wrong-root-keypath.swift` (two
  hand-conformed models) with `static var indexes: [Index<Post>] {
  [Index(\.title), Index(\Category.name)] }` — second element marked
  `// COMPILE-FAIL`. Probed wording (6.4): `cannot convert value of type
  'PartialKeyPath<Category>' to expected argument type 'PartialKeyPath<Post>'`;
  `naming: ["PartialKeyPath<Category>", "PartialKeyPath<Post>"]`. The
  control (line removed) must typecheck warning-free — the hand-written
  conformance must now also compile without declaring `indexes` (the
  default covers it), which the existing fixture proves as a side effect.
  Re-pin the wording on 6.2 in the container (CLAUDE.md's Linux probe).

**`@Suite("Fixture model")` — existing, plus**
- `declaresTheTitleIndex`: `Note.indexes.map(\.name) == ["title_1"]`.
- `prepareCreatesTheDeclaredIndexOnNotes` (Mongo-gated): `prepare(models:
  [Note.self], …)` then `listIndexes` on `notes` contains `title_1`; a
  second run reports `nothing to do`. Create-only on the shared `notes`
  collection; never drop it (other suites seed it concurrently).

**`@Suite("cumulus db command")` — `DbCommandTests.swift`** (no build)
- `parsesCheckPruneForce`: `CumulusCLI.parseAsRoot(["db", "prepare",
  "--check", "--prune", "--force", "/x"])` yields `Db.Prepare` with all three
  true and `directory == "/x"`; defaults are false and `"."`.
- `forwardsFlagsToTheApp`: `Db.Prepare.appArguments(check: true, prune:
  false, force: true) == ["db", "prepare", "--check", "--force"]`.
- `helpNamesTheDrainRule`: `Db.Prepare.helpMessage()` contains `fully
  drained`; and (CumulusDataTests, `IndexTests`)
  `DatabasePrepareCommand.pruneHelp` contains the same sentence.
- `refusesANonApplicationDirectory`: temp dir → `DevError.notAnApplication`
  (reused error, reused helper).

**`@Suite("cumulus new")` — existing, plus**
- `generatedFilesNeverPassPruneOrForce`: for every created file, contents
  contain neither `--prune` nor `--force`; positive control: `bin/setup`
  contains `db prepare` and `configure.swift` contains
  `app.cumulus.models = [Note.self]`. (The README must not spell the flags —
  Files to Touch says so.)
- `generatedAppBuildsAndServesThePage` (unchanged name; gated on
  `CUMULUS_GENERATOR_BUILD=1`): after the build, when Mongo is reachable,
  run `"$(swift build --show-bin-path)/App" db prepare` in the generated
  app with `MONGO_URL=<TestDatabase.url with its database replaced by
  cumulus_generated_106>` and `--env testing` **not** passed (the generated
  app resolves `MONGO_URL` in development) — status 0, output contains
  `create     notes.title_1`; run it again — output contains `nothing to
  do`; run `db prepare --check` — status 0; run `db prepare --help` —
  output contains `fully drained`. Then drop `cumulus_generated_106` via
  `db.mongo` on a connection opened by the test (the one place a test
  touches a second database, and it is the generated app's, not a suite's).

**Existing tests that change and why it is not a regression:**
`NewCommandTests.generatedTree` is **unchanged** — no new template file is
added (the Dockerfile entrypoint is #119's). `CompileFailTests` gains a
case; its harness is untouched. `FixtureModelTests` gains two cases;
`Note`'s shape is unchanged. `DriverBoundaryTests` must pass unmodified —
if it reports a new public hit, the fix is to lower that declaration to
`package`, never to widen the allowlist. No golden changes.

## Non-Goals

- **No `bin/docker-entrypoint`, no `ENTRYPOINT`, no Dockerfile change** —
  #119, which also owns the non-root user and `/up`. The no-flags scan is
  written tree-wide so it covers #119's file for free.
- **No `--prune`/`--force` in `bin/setup`, the Dockerfile, CI workflow or
  any generated file** — the issue's zero-downtime criterion; the scan
  enforces it.
- **No descending keys, no TTL (`expireAfterSeconds`, M3 cache), no text
  index (`TextIndex`, #108), no partial filters, no collation.** `IndexKey.
  order` is `Int32` and always `1`; #108 widens the key representation
  when it adds `"text"` keys and the weights document — do not pre-build a
  `kind` enum now.
- **No `collMod`/`prepareUnique` conversion path** instead of
  drop-and-recreate — the issue's comment defers it to a real M2 need.
- **No data migrations, no `db/migrate`, no `cumulus db migrate`, no
  `cumulus db seed`** — PRD §4.1's later mechanism; #122 brings SiteSetting.
- **No automatic `db prepare` at app boot** (a `connect()` that also creates
  indexes). Index builds on a large collection block; the issue puts the
  step in the deploy entrypoint on purpose, and a boot that writes DDL
  would surprise `AppTests`.
- **No index creation from `Query` terminals or the importer.** The
  importer (#122) runs `db prepare` as a step; it does not call the
  preparer itself.
- **No `Model.indexes` emitted by the `@Model` macro.** The default lives in
  a protocol extension; the macro's `names:` list is unchanged, so
  `CumulusDataMacrosTests`' expansion pins do not move.
- **No `AsyncCommand` for `serve`-side anything, no `cumulus db` beyond
  `prepare`, no `cumulus routes` work** (#114).
- **No retry/backoff around `listIndexes`/`createIndexes`** — the pool
  reconnects; a failure is reported and exits non-zero.
- **No `--yes`/confirmation prompt for `--force`** — ConsoleKit's `-y/-n`
  globals exist but a deploy script cannot answer prompts; the flag's help
  text is the warning.
- **No change to `Entrypoint.swift`** (catching errors to map exit codes).
  The command owns its exit; changing the template's entrypoint would be a
  hand-applied diff in prose-swift for no gain.
- **Do not edit ADR 0013 or 0015** (accepted records are never edited).
- **Do not add a public `Database.indexes(for:)`/`listIndexes` helper** —
  the wrapper stays one property (ADR 0001, #103 Non-Goals).

## Risks

- **Exit from inside a Vapor command.** `exit(1)` after `db.close()` skips
  `Application.asyncShutdown()`; nothing else in a `db prepare` process
  holds resources that matter (no server was started), and the NIO threads
  die with the process. If a reviewer prefers a thrown error, the only
  alternative that avoids the top-level trap is editing the generated
  `Entrypoint` — a template diff every app must carry; say so in the PR.
- **`MongoIndex` is not `Sendable`** (MongoKitten 7.16.3). Keep the cursor
  drain and the `LiveIndex` conversion in one synchronous-after-await
  function; warnings are errors.
- **`[any Model.Type]` under strict concurrency** — probed `Sendable` on
  6.4; `Model: Sendable` makes its existential metatype `Sendable` under
  SE-0470 on 6.2 as well, but the container build (step 13) is the proof.
- **Shared `cumulus_test` database.** The integration suite's per-case
  collections must not collide with `articles`, `notes`, `database_probe`
  or each other; prefix every one with `index_`.
- **Generator build test grows** by four short `App` invocations (sub-second
  each after the build); the 30-minute limit is untouched.
- **Mongo versions.** Probed on 8.0.26 (`mongosh`): codes 26/85/86/11000/27/
  72/2 and the `sparse: false` persistence. Older servers (the compose
  file's `mongodb-atlas-local:8.0`) match; nothing older is targeted.
- **`swift run App db prepare` in `bin/setup`** rebuilds nothing after
  `bin/check` but prints SwiftPM's "Building for debugging…" line; harmless.
- **#121's port models** will declare the real Prose indexes with this
  type; if the port finds a missing option (a descending compound key), it
  is a gap issue, not a reason to widen this one.

## Complexity Assessment

**high — agree with the label, narrowly.** No single piece is hard: the
type is a struct over `[FieldPath]`, the diff is a pure function over two
small lists, the driver calls are three documented helpers, and both the
CLI and the template changes follow `Dev`/`Builder`/`#103` patterns
exactly. What earns `high` is breadth plus two non-obvious contracts: it
touches four source targets, the fixture, the template and five test
targets; the exit-code story needs the top-level-trap fact (Understanding
item 2) or `--check` crashes; and the idempotence criterion hinges on
Mongo's `sparse: false` persistence and `NamespaceNotFound` behaviour
(items 3–4), either of which produces a phantom "change" on every run if
missed. The Mongo matrix (seven integration cases, each a sole-writer
collection, looped) and the three-environment verification (Mongo up,
Mongo refused, Linux container with the nested generator build) are the
bulk of the hours.

# Amendment (review round 1, PR #147)

The build round is **committed on this branch** (`9ca11fe` "Add
declarative model indexes and `db prepare`"): `Index<M>`, `IndexPlan`,
`IndexPreparer`, the `db` command group, `app.cumulus.models`, the
`cumulus db` wrapper, the template/fixture changes, the docs contract and
the m1 tick all exist and the review found every acceptance criterion met.
**Do not redo them.** This amendment is a delta on that commit, addressing
the review's Should Fix 1 and 2 and its three nits
(`/private/tmp/.../scratchpad/review-147.md`, also at PR #147's review
comment). Should Fix 3 (the #119 hand-off comment, plan step 14) is **not**
part of this amendment — the orchestrator posts it. Everything above this
line stays as the record of round 1; where a section below restates an
earlier one, the amendment wins.

## Understanding (delta)

**Should Fix 1 — a false green from the deploy gate.** `LiveIndex.matches`
(`Sources/CumulusData/IndexPlan.swift:65-67`) compares keys, order,
`unique` and `sparse` only. A live index of the declared name that carries
an option the declaration cannot express is invisible: the plan says
`nothing to do`, exit 0, including under `--check`. Probed 2026-10-02
against MongoDB 8.0.26 (`mongosh`), each live index hand-made, then the
plain declared `createIndexes` sent against it:

| Live same-name index carries | `listIndexes` shows the key | Server's verdict on the declared create |
|---|---|---|
| `partialFilterExpression` | yes (`partialFilterExpression: {…}`) | **86 `IndexKeySpecsConflict`** |
| `expireAfterSeconds` (TTL) | yes | **85 `IndexOptionsConflict`** |
| `hidden: true` | yes | **85 `IndexOptionsConflict`** |
| `collation` | yes (expanded to ten sub-keys) | **86 `IndexKeySpecsConflict`** |
| `weights`/`default_language`/`language_override`/`textIndexVersion` (text) | yes, and `key` is `{ _fts: "text", _ftsx: 1 }` | 86 (already a key mismatch today) |
| `2dsphereIndexVersion` | yes, and `key` is `{ loc: "2dsphere" }` | 86 (already a key mismatch today) |
| `background: true` (legacy, pre-4.2 apps) | **yes — persisted** | **`ok`, `note: "all indexes already exist"`** |
| `sparse: false` sent explicitly | yes | `ok`, already exists |
| `unique: false` sent explicitly | **no — not persisted** (corrects Understanding item 4, which is harmless: absent reads as `false`) | `ok` |

So every option the server itself refuses to reconcile is visible as a
top-level key of the `listIndexes` document, and exactly one persisted key
(`background`) is *not* a conflict to the server. The fix is therefore the
server's own rule, not a per-option list: **a live index of the declared
name is a conflict when any listed key outside the neutral set `v`, `key`,
`name`, `ns`, `unique`, `sparse`, `background` is present.** No declaration
API is added (TTL/partial/collation stay out of scope; ADR 0013 §8 is
unchanged) — the planner only learns to *see* what it cannot express, and
the conflict line names the option(s) so a person knows what to do.

The only way to see those keys is the raw `listIndexes` document:
MongoKitten 7.16.3's `MongoIndex` decodes `expireAfterSeconds` and
`2dsphereIndexVersion` but not `partialFilterExpression`, `collation`,
`hidden` or the text keys, and `MappedCursor.underlyingCursor` is
`fileprivate`, so `listIndexes()` cannot be unwrapped. `MongoConnection.
executeCodable(_:decodeAs:namespace:sessionId:…)` (module `MongoClient`,
already imported by `IndexPreparer.swift`) with `MongoCursorResponse`
(`public` in `MongoClient`; `cursor.firstBatch: [Document]`) is the same
call MongoKitten's own `listIndexes()` makes, minus the `.decode(MongoIndex
.self)`. Probed: with the server's hard cap of 64 indexes per collection
all present, `listIndexes` answers `cursor.id == 0` and 64 documents in
`firstBatch`, so no `getMore` is ever needed. `db.mongo.pool`,
`commandNamespace` and `logMetadata` are `public` on `MongoDatabase`.
Error shape is unchanged: the failing decode of a code-26 reply goes
through the same `executeCodable` fallback the current code already
handles in `isNamespaceNotFound`.

**Should Fix 2 — two models, one collection, one name, two specs.**
`IndexPreparer.prepare` (`IndexPreparer.swift:29-37`) concatenates every
model's specifications per collection and `IndexPlan.diff` compares
declared-vs-live only. Probed: `[DupA: Index(\.slug), DupB: Index(\.slug,
unique: true)]` on one empty collection creates `slug_1` for `DupA`, then
the server refuses `DupB`'s with 86 — reported as `error`, exit 1,
`created 1 index`. Not silent, but a write happened for a mistake that was
visible before any I/O, and the report blames the server. Two models
declaring the *same* index identically (`[DupC: Index(\.slug), DupD:
Index(\.slug)]`) produce two `create` lines and `created 2 indexes`
(the second one-index `createIndexes` call returns `ok` with `note: "all
indexes already exist"`). The doc comment on `prepare` ("Models sharing a
collection are planned together, so neither sees the other's indexes as
undeclared") claims more than the diff does.

Fix: a pure merge step before any I/O. Identical declarations collapse to
one (first model wins the line; declaration order is kept). Same collection
and name with a different spec is a **declaration conflict** carrying both
model names; when any exists, `prepare` returns a report of all of them and
**writes nothing to any collection**, exit 1, under every flag — `--force`
drops live indexes, and there is nothing live to drop here; the fix is in
the source. (Because names are derived from keys, "same keys under another
name" cannot arise between two declarations; only same-name-different-spec
can.) The "planned together" sentence is replaced by what is now true.

**Nits.** (a) `CumulusCLITests` imports `CumulusData`, `MongoKitten` and
`Logging` (`Tests/CumulusCLITests/NewCommandTests.swift:2-6`) and declares
only `cumulus-cli` + `CumulusTesting` (`Package.swift:177-180`).
`CumulusData` and the `MongoKitten` product are declarable and get listed.
**`Logging` cannot be listed**: `swift-log` is not a `.package(…)` of this
manifest (`Package.swift:30-35` — Vapor and MongoKitten carry it), and
adding one is a dependency ADR (CLAUDE.md) for a module we only reach
transitively. The honest closure is to stop importing it: the only use is
building a `Logger` for `Database.connect(to:logger:)` in `dropDatabase`
(`NewCommandTests.swift:450-456`), which is exactly what
`TestDatabase.isReachable()` already does inside `CumulusTesting`
(`Sources/CumulusTesting/TestDatabase.swift:31-42`, which imports `Logging`
for the same reason). A `TestDatabase.connect(to:)` helper moves the
logger construction into the shared-helper home; the drop itself stays in
the CLI test because `CumulusTesting` may not import `MongoKitten`
(`DriverBoundaryTests` "driver imports stay inside CumulusData and
CumulusQueue" scans `Sources/`). (b) The generated README stacks two
alternative invocations in one block (`Sources/cumulus/AppTemplate/
README.md:26-30`). (c) `Index.swift:34-38` says a path "through an
optional" traps while the example indexes `\.publishedAt` (`Date?`) — a
KeyPath *to* an optional, which is fine. One clause fixes it. (d) Found
while probing: `IndexPlan.Conflict`'s doc comment (`IndexPlan.swift:80-83`)
assigns 86 to "same name, other keys or options" and 85 to "same keys,
another name"; the server uses 85 for same-name-other-*options* too (TTL,
hidden). One sentence makes it "the server refuses either shape (85/86)".

## Milestone (delta)

Unchanged — M1. The pull is the same deploy gate: #119's entrypoint and
`bin/setup` run `db prepare`, and a gate that says green over an index the
server would refuse to create is not a gate.

## ADR Coverage (delta)

**No new API surface.** `LiveIndex`, `IndexDeclaration`, `IndexPlan.
DeclarationConflict`, the raw `listIndexes` call and `MongoCursorResponse`
are all `package`/`private` inside `CumulusData`; `Index<M>`'s public
signature and `Model.indexes` are untouched; ADR 0013 §8's declaration set
(`unique`, `sparse`) is unchanged and no TTL/partial/collation declaration
is added. `TestDatabase.connect(to:)` is `public` in `CumulusTesting`
(test support, not app-developer API; it returns the already-public
`Database`). `DriverBoundaryTests`' allowlist does not change: nothing new
is `public` in `Sources/CumulusData/`.

## Files to Touch (delta)

### Should Fix 1 — see the option, refuse to match it
- `Sources/CumulusData/IndexPlan.swift` — `LiveIndex` gains `package var
  options: [String]` (sorted names of listed keys outside the neutral set;
  `init` gets `options: [String] = []` so every existing caller compiles),
  `package static let neutralKeys: Set<String> = ["v", "key", "name", "ns",
  "unique", "sparse", "background"]` with a comment citing the probe
  (`background` is persisted and is not a conflict to the server), `matches`
  adds `&& options.isEmpty`, and `definition` appends ` with
  <opt>[, <opt>…]` when `options` is non-empty (`{ slug: 1 } unique with
  partialFilterExpression`; `{ createdAt: 1 } with expireAfterSeconds`;
  `{ _fts: 0, _ftsx: 1 } with default_language, language_override,
  textIndexVersion, weights`). `indexDefinition(keys:unique:sparse:)` takes
  the extra `options:` argument; `IndexSpecification.definition` passes
  `[]`. Nit (d): fix the `Conflict` doc comment's code attribution.
- `Sources/CumulusData/IndexPreparer.swift` — `liveIndexes(of:on:)` stops
  using `listIndexes().drain()`/`MongoIndex` and runs the `listIndexes`
  command itself: a private `struct ListIndexes: Encodable { let
  listIndexes: String }`, `let connection = try await db.mongo.pool.next(
  for: .basic)`, `connection.executeCodable(ListIndexes(listIndexes:
  collection), decodeAs: MongoCursorResponse.self, namespace: db.mongo.
  commandNamespace, sessionId: nil, logMetadata: db.mongo.logMetadata,
  traceLabel: "ListIndexes<\(collection)>")`, then `reply.cursor.firstBatch
  .map { try LiveIndex(listed: $0, collection:) }`. Comment: the raw
  document is read because `MongoIndex` drops the options a declaration
  cannot express, and the 64-index cap means `firstBatch` is complete
  (probed, `cursor.id == 0`). The `catch where isNamespaceNotFound(error)`
  stays as is. Add `extension LiveIndex { package init(listed document:
  Document, collection: String) throws }` here (keeps `IndexPlan.swift`
  free of driver imports): `name` from `document["name"] as? String`, keys
  from `document["key"] as? Document` walked in order with the existing
  `order(_:)` (now `fileprivate`→`static` so the extension can call it),
  `unique`/`sparse` as `document["unique"] as? Bool ?? false` (same for
  `sparse`), `options` = `document.keys.filter { !LiveIndex.neutralKeys.
  contains($0) }.sorted()`. A document without a `String` `name` or a
  `Document` `key` throws `UnreadableIndexError(collection:, document:
  String(describing:))` — a new `package struct … : Error,
  CustomStringConvertible` in this file; it is *thrown* (the "anything
  else is thrown" class in `prepare`'s doc comment), never carried in the
  report, so `IndexPrepareError` and the output contract do not grow. Also
  remove the now-unused `MongoIndex` mention from the `liveIndexes` doc
  comment.
- `docs/cli/db-prepare-output.md` — the `conflict` row: "The live index of
  that name differs in keys, key order, `unique` or `sparse`, **or carries
  an option a declaration cannot express** (`partialFilterExpression`,
  `expireAfterSeconds`, `collation`, `hidden`, text or geo settings) —
  named after `with` in the live definition, e.g. `live { slug: 1 } unique
  with partialFilterExpression`. `--force` drops it and creates the plain
  declared index — the TTL/partial semantics are lost; that is the point of
  the conflict." The definition paragraph gains the `with …` clause and
  that `background` (persisted by older servers/apps) is ignored, as the
  server ignores it.

### Should Fix 2 — declaration conflicts before any write
- `Sources/CumulusData/IndexPlan.swift` — `package struct IndexDeclaration:
  Hashable, Sendable { model: String; index: IndexSpecification }`;
  `IndexPlan.DeclarationConflict: Hashable, Sendable { first:
  IndexDeclaration; second: IndexDeclaration }` (same collection and name,
  different spec; `first` is the earliest declaration of that name in
  registration order, `second` the offending one — one conflict per
  offending declaration, so three models disagreeing yield two lines);
  `package struct MergedDeclarations: Hashable, Sendable { specifications:
  [IndexSpecification]; conflicts: [DeclarationConflict] }`; `package
  static func merge(_ declarations: [IndexDeclaration]) ->
  MergedDeclarations` — pure: walk in order; an `index` equal to one
  already kept is skipped (dedupe, first wins); a same-collection-same-name
  `index` that differs is a conflict and is **not** added to
  `specifications`. Comment: derived names make "same keys, other name"
  impossible between declarations.
- `Sources/CumulusData/IndexPreparer.swift` — `specifications(of:)` becomes
  `declarations(of:) -> [IndexDeclaration]` with `model: String(describing:
  M.self)`; `prepare` builds per-collection `[IndexDeclaration]`, runs
  `IndexPlan.merge` on each, and **if any collection has conflicts returns
  `IndexReport(collections: [], declarationConflicts: <all of them, in
  collection then declaration order>)` before touching the server** (also
  under `check`); otherwise diffs the merged `specifications`. Doc comment:
  replace "Models sharing a collection are planned together, so neither
  sees the other's indexes as undeclared" with "Models sharing a collection
  are merged first: a duplicate declaration counts once, and two models
  declaring the same index name differently is a declaration conflict —
  reported with both model names, and nothing is written to any collection
  (no flag resolves it; fix the models). Within one merged collection
  neither model's indexes are undeclared to the other."
  `IndexReport` gains `package var declarationConflicts:
  [IndexPlan.DeclarationConflict]` (init default `[]`). `lines(check:)`:
  the `no models registered…` guard adds `declarationConflicts.isEmpty`;
  after the per-collection loop, one line per conflict —
  `conflict   posts.slug_1  declared { slug: 1 } by DupA, declared
  { slug: 1 } unique by DupB` (same `line(_:_:_:)` helper, verb `conflict`,
  name `<collection>.<name>`) — then the summary `N declaration
  conflict(s); two models declare the same index differently — fix the
  models (no flag resolves it); nothing was written`; the `nothing to do`
  guard adds `declarationConflicts.isEmpty`. `exitStatus(check:)`: `if
  !declarationConflicts.isEmpty { return 1 }` first.
- `docs/cli/db-prepare-output.md` — per-index table: a `conflict   posts.
  slug_1  declared { slug: 1 } by DupA, declared { slug: 1 } unique by DupB`
  row ("Two registered models on one collection declare the same index
  name with different options. Nothing is written to any collection;
  `--force` does not resolve it."); summary table: the `N declaration
  conflict(s); …` row; exit-status `1` row gains "a declaration conflict";
  the Flags table's `--force` cell gains "Does not resolve a declaration
  conflict." One sentence under the per-index table: a duplicate
  declaration (two models, same index, same options) is created once and
  reported once.

### Nits
- `Package.swift:177-180` — `CumulusCLITests` dependencies become
  `["cumulus-cli", "CumulusData", "CumulusTesting", .product(name:
  "MongoKitten", package: "MongoKitten")]` with a one-line comment that
  `Logging` is reached through `CumulusTesting` on purpose: `swift-log` is
  not a declared package of this manifest.
- `Sources/CumulusTesting/TestDatabase.swift` — `public static func
  connect(to url: String) async throws -> Database` (builds the
  `.warning`-level `Logger` and calls `Database.connect(to:logger:)`;
  `///`: "the framework's connect path with a quiet logger, for tests that
  need a `Database` outside `withApp` — such as dropping a database a
  generated app wrote"); `isReachable()` is rewritten on top of it (same
  behaviour: connect, close, `true`/`false`).
- `Tests/CumulusCLITests/NewCommandTests.swift` — drop `import Logging`;
  `dropDatabase` becomes `guard let database = try? await TestDatabase.
  connect(to: url) else { return }` + the existing `drop()`/`close()`.
  `import CumulusData` (for `Database`) and `import MongoKitten` (for
  `.drop()` on `MongoDatabase`) stay, now declared.
- `Sources/cumulus/AppTemplate/README.md:26-30` — split into two fenced
  blocks with the line `or, with the app's own binary:` between them; the
  first block keeps the `cumulus` invocation, the second `swift run App db
  prepare`. (Still no flag spelled — the tree-wide scan stays
  exemption-free.)
- `Sources/CumulusData/Index.swift:34-38` — "a computed property, a path
  into an array element or through an optional — a KeyPath *to* an
  optional field, like the `\.publishedAt` above, is fine" (the trap is
  Predicate's; the wording is the only change).

### Tests
- `Tests/CumulusDataTests/IndexPlanTests.swift` — `live(…)` builder gains
  `options: [String] = []`; new cases below; two new report cases.
- `Tests/CumulusDataTests/LiveIndexTests.swift` (new, no Mongo) — the
  `Document` → `LiveIndex` decoding table.
- `Tests/CumulusDataTests/IndexIntegrationTests.swift` — four new private
  models / three new `index_*` collections and three new cases (below).
- `Tests/CumulusTestingTests/…` — none exists for `TestDatabase` today and
  none is added: `connect(to:)` is exercised by every Mongo-gated suite's
  `isReachable()` trait and by `NewCommandTests`' drop.

## Order of Operations (delta — steps D1–D9 are new; 0–13 are done in `9ca11fe`)

D1. **Red first, Should Fix 1.** Add the two integration cases
    `anOptionTheDeclarationCannotExpressIsAConflict` (partial) and
    `aTTLIndexOfTheDeclaredNameIsAConflict` to `IndexIntegrationTests`
    (shapes in Test Strategy) and run `swift test --filter
    IndexIntegrationTests` with Mongo up: both must **fail** on the
    `exitStatus(check: true) == 1` / `conflict` line expectations against
    `9ca11fe` (they currently print `nothing to do`). Record the failing
    output in the PR body — this is the false green.
D2. **Red first, Should Fix 2.** Add `twoModelsDeclaringOneNameDifferently
    WriteNothing` and `aDuplicateDeclarationIsCreatedOnce`; run; the first
    must fail on `listed(…) == nil` (a `slug_1` was created) and the second
    on `created 1 index` (today: `created 2 indexes`).
D3. **`LiveIndex.options` + `neutralKeys` + `matches` + `definition`**
    (`IndexPlan.swift`), the `Conflict` doc-comment fix; `IndexPlanTests`
    new cases `anOptionTheDeclarationCannotExpressIsAConflict` and the
    `definition` pin. Pure; run `swift test --filter IndexPlanTests`.
D4. **Raw `listIndexes` + `LiveIndex(listed:collection:)` +
    `UnreadableIndexError`** (`IndexPreparer.swift`); `LiveIndexTests`.
    `swift build` must stay warning-free (`Document` is `Sendable`; nothing
    non-`Sendable` crosses an `await` now that `MongoIndex` is gone from
    the preparer — keep the test helper `listed(_:on:)` on `MongoIndex`, it
    is the independent oracle). D1's cases go green.
D5. **`IndexDeclaration` / `IndexPlan.merge` / `DeclarationConflict`**
    (`IndexPlan.swift`) with `IndexPlanTests` `identicalDeclarations
    MergeOnce` and `conflictingDeclarationsNameBothModels`.
D6. **Preparer pre-check + report lines/exit** (`IndexPreparer.swift`),
    the `prepare` doc comment, the two new report cases in
    `IndexPlanTests.reportCases`. D2's cases go green.
D7. **Nits**: `TestDatabase.connect(to:)`, `NewCommandTests` import drop,
    `Package.swift` dependencies, README split, `Index.swift` clause.
    `swift build --build-tests --explicit-target-dependency-import-check
    error` must pass for `CumulusCLITests`.
D8. **Docs**: `docs/cli/db-prepare-output.md` (both Should Fix sections
    above). `git diff` the file against the pins in `IndexPlanTests`
    `reportCases` and the integration lines — every quoted line in the doc
    must appear verbatim in a test.
D9. `swift format --in-place --recursive Sources Tests`, `/preflight`,
    `bin/check`, `CUMULUS_GENERATOR_BUILD=1 swift test --filter
    CumulusCLITests` (the generated-app run still prints `create     notes.
    title_1` and `nothing to do` — the contract for the plain case is
    unchanged), the ≥10-run `--skip-build --filter IndexIntegrationTests`
    loop (three new collections, each sole-writer), and the `swift:6.2-
    noble` container build + `swift test --filter 'CumulusDataTests|
    CumulusCLITests'` on the skip path (nothing platform-sensitive is
    added, but `Document` subscripting under `-warnings-as-errors` is
    proven there, not assumed). Push; state all results in the PR body.

## Test Strategy (delta)

No golden changes (no template-compiler behaviour). No driver mocks. Every
new Mongo case owns a fresh `index_*` collection, is its sole writer, and
uses the file's `withCollection`/`listed` helpers; `listed` keeps reading
`MongoIndex` so the oracle is independent of the code under test. Where a
case needs to see an option, it asserts through `IndexPreparer.liveIndexes(
of:on:)` (`.options`) *and* through `listed` (name/keys/`unique`) — the
former is under test, the latter is the ground truth for what was dropped
or created.

**`@Suite("Index plan")` — plus**
- `anOptionTheDeclarationCannotExpressIsAConflict`: live `slug_1 { slug: 1 }
  unique` with `options: ["partialFilterExpression"]` vs `slugUnique` →
  one `Conflict`, no create, `!isEmpty`; `force: true` → that live index
  in `drops`, `slugUnique` in `creates`, no conflict. Second arm: live
  `createdAt_1` with `["expireAfterSeconds"]` vs declared plain
  `createdAt_1` → conflict. Negative control: live with `options: []` and
  same flags → `isEmpty` (the existing `nothingToDoWhenLiveMatches`
  already pins it; keep both).
- `definitionNamesTheOptions`: `live(…, unique: true, options:
  ["partialFilterExpression"]).definition == "{ slug: 1 } unique with
  partialFilterExpression"`; two options join with `, `; `[]` adds nothing.
- `identicalDeclarationsMergeOnce`: `merge([DupC slug_1, DupD slug_1])` →
  `specifications == [slug_1]`, no conflicts.
- `conflictingDeclarationsNameBothModels`: `merge([DupA slug_1, DupB slug_1
  unique])` → `specifications == []`, `conflicts == [DeclarationConflict(
  first: DupA…, second: DupB…)]`; three models (`A`, `B unique`, `C sparse`)
  → two conflicts, both with `first == A`; a declaration on *another*
  collection with the same name is untouched.
- `reportCases` additions: **"declaration conflict"** (`check: false` and
  `check: true`): `IndexReport(collections: [], declarationConflicts:
  [DupA/DupB])` → contains `conflict   posts.slug_1  declared { slug: 1 }
  by DupA, declared { slug: 1 } unique by DupB` and `1 declaration conflict;
  two models declare the same index differently — fix the models (no flag
  resolves it); nothing was written`; excludes `nothing to do`, `no models
  registered`, `created`, `would`; exit 1. **"conflict on an option"**
  (`check: true`): plan from `slugUnique` vs live with
  `["partialFilterExpression"]` → contains `conflict   posts.slug_1
  declared { slug: 1 } unique, live { slug: 1 } unique with
  partialFilterExpression` and the existing `1 conflict; rerun with
  --force…` summary; excludes `nothing to do`; exit 1.

**`@Suite("Live index decoding")` — `LiveIndexTests.swift`** (no Mongo;
`import MongoKitten` for `Document`; `@testable import CumulusData`).
Table-driven over `Document` literals copied from the probe:
- `{ v: 2, key: { _id: 1 }, name: "_id_" }` → `name _id_`, keys `[_id: 1]`,
  flags false, `options == []`.
- `{ v: 2, key: { slug: 1 }, name: "slug_1", unique: true,
  partialFilterExpression: { status: "live" } }` → `unique`, `options ==
  ["partialFilterExpression"]`.
- `{ …, expireAfterSeconds: 3600 }` → `["expireAfterSeconds"]` (value as
  `Int32` *and* as `Int` — both arms).
- `{ …, hidden: true }` → `["hidden"]`; `{ …, collation: { locale: "en",
  … } }` → `["collation"]` (the sub-keys do not leak).
- Text: `{ key: { _fts: "text", _ftsx: 1 }, name: "body_text", weights: {
  body: 1 }, default_language: "english", language_override: "language",
  textIndexVersion: 3 }` → keys `[_fts: 0, _ftsx: 1]`, options sorted
  `["default_language", "language_override", "textIndexVersion",
  "weights"]`.
- `{ …, "2dsphereIndexVersion": 3, key: { loc: "2dsphere" } }` →
  `["2dsphereIndexVersion"]`, key order `0`.
- `{ …, background: true }` → `options == []` (neutral, as the server
  treats it); `{ …, sparse: false }` → `sparse == false`, `options == []`;
  an `ns` key → ignored.
- Key `order` as `Int32`/`Int`/`Double` `1` all read `1`; `-1` reads `-1`.
- Unreadable: `{ key: { slug: 1 } }` (no name) and `{ name: "x" }` (no key)
  → `#expect(throws: UnreadableIndexError.self)`.

**`@Suite("Index integration")` — plus** (new models: `@Model(
"index_partial") Partial { slug; Index(\.slug, unique: true) }`,
`@Model("index_ttl") Expiring { createdAt: Date; Index(\.createdAt) }`,
`@Model("index_shared") SharedA { slug; Index(\.slug) }` and `@Model(
"index_shared") SharedB { slug; Index(\.slug, unique: true) }` — two
`private struct`s on one collection string is legal, the macro only
records it — and `@Model("index_shared_same") SharedC/SharedD { slug;
Index(\.slug) }`)
- `anOptionTheDeclarationCannotExpressIsAConflict`: hand-create via
  `db.mongo[C].createIndexes([…])` with `CreateIndexes.Index(named:
  "slug_1", keys: ["slug": 1])`, `unique = true`, `partialFilterExpression
  = ["status": "live"]` (MongoKittenCore exposes both fields); `before =
  listed(…)`. `prepare(check: true)` → `exitStatus(check: true) == 1`,
  lines contain `conflict   index_partial.slug_1  declared { slug: 1 }
  unique, live { slug: 1 } unique with partialFilterExpression` and `1
  conflict; rerun with --force…`, exclude `nothing to do`; `listed == before`.
  Plain `prepare()` → exit 1, `listed == before` (never dropped). `prepare(
  force: true)` → `drop` + `create` lines, exit 0; `IndexPreparer.
  liveIndexes(of:on:)` shows `slug_1` with `options == []` and `unique`;
  `listed` still has exactly `_id_` and `slug_1`.
- `aTTLIndexOfTheDeclaredNameIsAConflict`: `expireAfterSeconds = 3600` on
  `createdAt_1`; `prepare(check: true)` → exit 1 with `live { createdAt: 1 }
  with expireAfterSeconds`; nothing written. (The `--force` arm is covered
  once above; this case pins the second option shape and the `--check`
  false-green specifically.)
- `twoModelsDeclaringOneNameDifferentlyWriteNothing`: `prepare(models:
  [SharedA.self, SharedB.self])` on the dropped collection → exit 1, lines
  contain `conflict   index_shared.slug_1  declared { slug: 1 } by SharedA,
  declared { slug: 1 } unique by SharedB` and the `1 declaration conflict;
  …nothing was written` summary; `listed(…) == nil` (the collection was
  not even created); same with `force: true` and with `check: true`.
- `aDuplicateDeclarationIsCreatedOnce`: `prepare(models: [SharedC.self,
  SharedD.self])` → exactly one `create     index_shared_same.slug_1  { slug:
  1 }` line, `created 1 index`, exit 0; `listed` names `["_id_", "slug_1"]`;
  a second run → `nothing to do`.

**`@Suite("cumulus new")` — `generatedAppBuildsAndServesThePage`** is
unchanged in assertions; its `dropDatabase` helper now goes through
`TestDatabase.connect(to:)`. Run under `CUMULUS_GENERATOR_BUILD=1` once.

**Existing tests that change and why it is not a regression:** none of the
existing cases change expectation. `IndexPlanTests`' `live(…)` builder and
`LiveIndex.init` gain a defaulted `options` parameter, so every existing
call compiles unchanged. `IndexIntegrationTests`' `listed` helper is
untouched. `DriverBoundaryTests` must pass unmodified — `MongoCursorResponse`
and `Document` appear only in `package`/`private` declarations; if the
public-surface scan reports a hit, lower the declaration, never widen the
allowlist. `NewCommandTests` loses an import and gains nothing.

## Non-Goals (delta)

- **No TTL, partial, collation, hidden, text or geo *declaration*** —
  `Index(_:unique:sparse:)` is unchanged; ADR 0013 §8 stands. The planner
  reports what it cannot express; it does not learn to express it. (#108
  owns text; M3's cache owns TTL.)
- **No per-option diff.** `options` is a list of key names, not values: a
  live `expireAfterSeconds: 3600` vs a hypothetical declared `7200` is a
  question for the day a declaration can say `expireAfterSeconds`. Do not
  store the values, do not print them.
- **No widening of `IndexKey.order`** for `"text"`/`"2dsphere"` keys — they
  still read as `0` (never matched); #108 changes the key representation.
  The `with …` suffix now names the text/geo settings on such an index,
  which is enough for a reader.
- **No relaxation of the same-keys-other-name conflict.** Probed: the
  server *accepts* a declared `by_slug { slug: 1 }` beside a live `slug_1
  { slug: 1 } partialFilterExpression` (the code-85 refusal only fires when
  the options are equivalent too). The planner still reports it as a
  conflict — the declared index does not exist and a partial one does not
  serve the declared semantics — which is the conservative reading and
  needs no change.
- **No `--force` for declaration conflicts, no "last model wins", no
  automatic merge of differing options.** The conflict is in source; the
  command says so and exits.
- **No `MongoIndex` usage anywhere in `Sources/`** after D4 — but do not
  rewrite the integration tests' `listed` helper; an oracle that shares the
  decoder under test proves less.
- **No `getMore` loop** for `listIndexes` — the 64-index cap makes
  `firstBatch` complete; a comment records the probe, no code.
- **No new `swift-log` package dependency** to make `Logging` declarable
  (needs an ADR; nothing pulls it). No `Logging` import stays in
  `CumulusCLITests`.
- **Do not move `dropDatabase` into `CumulusTesting`** — it needs
  `MongoKitten` for `MongoDatabase.drop()`, and `DriverBoundaryTests`
  forbids the import there.
- **Do not edit ADR 0013 or 0015**; do not add an ADR for `options` — it
  is `package` plumbing.
- **Do not post the #119 hand-off comment** from this amendment (the
  orchestrator does).

## Risks (delta)

- **`executeCodable`'s error shape.** The current `isNamespaceNotFound`
  comment says MongoKitten's `listIndexes` surfaces code 26 as
  `MongoServerError` (the typed throw inside `executeCodable` is replaced
  by its own `catch`). The raw call goes through the same function, so the
  same two shapes are read; the existing `createsEveryDeclaredIndexOnAnEmpty
  Collection` (unchanged) and `checkWritesNothing` (unchanged) are the pins
  — if either regresses, the shape changed, and the fix is in
  `isNamespaceNotFound`, not in the tests.
- **`Document` key order and the `options` sort.** `options` is sorted so
  the conflict line is stable across servers; the `key` document is walked
  in listing order, which Mongo guarantees is spec order. Do not sort keys.
- **`String(describing: M.self)` for model names** prints the bare type
  name (`Note`, `SharedA`), which is what a reader wants; a nested or
  generic model would print its qualified form — fine for a diagnostic,
  and nothing pins the exact form beyond the two test models.
- **Report with `collections: []` and declaration conflicts** must not
  print `no models registered…` or `nothing to do` — both guards gain a
  clause; the report cases pin both exclusions.
- **`CreateIndexes.Index.partialFilterExpression`/`expireAfterSeconds`**
  exist on MongoKittenCore 7.16.3 (`Commands/CreateIndexes.swift:21-23`)
  — the integration cases create the live indexes through them. If a
  future driver bump removes either, the test, not the preparer, breaks.
- **Linux**: `Document` subscript returns `Primitive?`; the `as? Bool`/`as?
  String`/`as? Document` casts are the same on both platforms. The
  container run in D9 is the proof.

## Complexity Assessment (delta)

**medium.** Two pure additions (`options` on `LiveIndex`, `merge` over
declarations) and one driver-call swap, each with a hand-built unit table
and a red-first Mongo case; no API surface, no migration, no new
dependency. What keeps it above `low` is the three-oracle discipline in
the integration cases (`listed`, `liveIndexes`, the server's own refusal)
and the doc contract that has to move in lock-step with the report pins.
