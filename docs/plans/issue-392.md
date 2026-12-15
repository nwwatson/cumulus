# Issue #392: ODM: atomic counter increments on a query (`.increment`), for `lovesCount`

## Understanding

Add one `FieldUpdate` factory, `increment(_:by:)`, that `Query.updateAll`
sends as Mongo's `$inc`, so the loves port (#400) can move
`posts.lovesCount` atomically. The design is settled in
`docs/adr/0066-field-update-increment.md` (accepted, sitting untracked in
this worktree). This issue implements that ADR exactly and adds its tests.
Nothing is designed here.

The whole source change is in one file. `updateAll`, `Model`, `@Model` and
the macros do not change. The `save` half of the issue (a stale `save` must
not undo an increment) is already implemented by `readonlyFields` (ADR
0061); this issue only adds the test that pins it for an incremented field.

The first acceptance criterion (the ADR) is met by ADR 0066. The remaining
work on it is clerical: commit the ADR file, index it, and add a pointer to
ADR 0046's status line.

Facts checked while planning (the implementer does not need to re-probe):

- **Compiler wording**, identical on Swift 6.4.2 (macOS) and 6.2
  (`swift:6.2-noble`), probed on a stub with the same overload set as
  `FieldUpdate` (two `set`s, `addToSet`, `increment`):
  `.increment(\.title, by: 1)` on a `String` field gives
  `cannot convert value of type 'KeyPath<Post, String>' to expected argument type 'KeyPath<Post, Int>'`.
  `Int?`, `Int32` and `Double` fields give the same message with their
  type; `by: 1.5` gives `cannot convert value of type 'Double' to expected
  argument type 'Int'`.
- **Server replies** on the local mongod 7.0 (`$inc` with an int64 amount,
  `multi: true`). All arrive as `ok: 1`, so the existing `writeErrors`
  check in `Query+Update.swift` already turns the refusals into
  `UpdateAllFailed`:
  - missing field: `n: 1`, field stored as int64 `1`;
  - stored int32 `5`: becomes int64 `6`;
  - `by: 0`: `n: 1`, `nModified: 0`;
  - stored `Int64.max`: `n: 0`, `writeErrors[0].code == 2`, message
    `Failed to apply $inc operations to current value …`, value unchanged;
  - stored string: `n: 0`, `writeErrors[0].code == 14`, message `Cannot
    apply $inc to a value of non-numeric type. …`;
  - `$inc` and `$set` on one path: `writeErrors[0].code == 40` (the trap
    fires first, so Cumulus never sends it).
- **`Int` is the int64 primitive.** In the BSON package
  (`Sources/BSON/Types/Primitives.swift`) `Int` conforms to `Primitive`
  as the 64-bit integer on every 64-bit platform; `Int64` is **not** a
  `Primitive` there. So the amount goes into the update document as a
  plain `Int`, and ADR 0066's phrase "`[path: Int64]`" means "an `Int`,
  which is BSON int64". This was read from source, not run; the
  `$type: "long"` assertion in the integration tests below is what proves
  it on the wire.

## Milestone

M4 (docs/PRD.md §5). Prose need: `app/models/love.rb` declares
`belongs_to :post, counter_cache: true`, so `posts.loves_count` moves on
every love and unlove. #400 (port loves) is blocked on this.

## ADR Coverage

ADR 0066 (`FieldUpdate.increment`, accepted 2026-12-15), which extends ADR
0046 §2. It covers the one new public declaration:

```swift
public static func increment(_ keyPath: KeyPath<M, Int>, by amount: Int) -> FieldUpdate
```

No other API surface is added.

## Files to Touch

- `Sources/CumulusData/FieldUpdate.swift` — add `case increment(Int)` to
  the `package enum Kind`; add the public `increment(_:by:)` factory with
  its `///` comment; add an `$inc` group to `updateDocument`; update the
  type's top comment and the comments on `document` and `updateDocument`
  to name `$inc`.
- `Tests/CumulusDataTests/FieldUpdateTests.swift` — unit cases for the
  `$inc` document; add an `Int` field to the private `Shape` model.
- `Tests/CumulusDataTests/IncrementIntegrationTests.swift` — **new**.
  Real-Mongo suite for the increment behaviour, with its own model and
  collection. A new file follows `ArrayFieldIntegrationTests.swift`, which
  ADR 0054 added beside `UpdateAllIntegrationTests.swift` for its
  factories; it also keeps the one-writer-per-collection rule without
  changing the `Probe` model.
- `Tests/CumulusDataTests/ReadonlyFieldsIntegrationTests.swift` — add
  `saveAfterIncrementKeepsCount`. The suite's `Claimable` model already
  has `var count: Int = 0` in `readonlyFields`; no model change.
- `Tests/CumulusDataTests/UpdateAllTrapTests.swift` — add one exit test,
  `.increment` and `.set` on one path. `Vase.height` is already an `Int`.
- `Tests/CumulusDataTests/CompileFail/increment-non-numeric-field.swift` —
  **new** fixture. The whole `CompileFail` directory is already excluded
  from the test target (`exclude: ["CompileFail"]` in `Package.swift`), so
  **`Package.swift` does not change**.
- `Tests/CumulusDataTests/CompileFailTests.swift` — one new `@Test` for
  the fixture, and one clause in the suite's header comment naming it.
- `docs/adr/0066-field-update-increment.md` — already written; add it to
  the commit unchanged.
- `docs/adr/README.md` — index line for 0066, after the 0065 line.
- `docs/adr/0046-query-update-all-and-batches.md` — status line only:
  append `, 0066 (`increment`)` to the existing "extended by 0054 …"
  pointer. The 0054 PR set this precedent; the body is not edited.
- `.claude/skills/cumulus-conventions/SKILL.md` — one sentence in the
  "Bulk writes and walks (ADR 0046)" bullet: `.increment(\.lovesCount, by:
  1)` is an atomic `$inc` on an `Int` field (ADR 0066), a negative `by:`
  decrements, and the counter belongs in `readonlyFields`.
- `docs/issues/m4/README.md` — tick the `#392 (04-odm-counter-increment)`
  box. The `#410` line is already added in the working tree, uncommitted;
  stage it with the tick.

## Order of Operations

1. **`FieldUpdate.swift`.**
   - `Kind`: add `/// `$inc` the path by an amount (ADR 0066).` `case
     increment(Int)`.
   - Factory, placed after `pull`:
     `FieldUpdate(path: Condition<M>.path(keyPath), kind: .increment(amount))`.
     No BSON encoding step: the `Int` is stored as is.
   - Doc comment on the factory must say, in plain sentences:
     - what it does (adds `amount` to the field atomically, `$inc`; a
       negative `amount` decrements; there is no `decrement`);
     - Rails analogue: `Post.update_counters(id, loves_count: 1)`,
       `increment_counter` / `decrement_counter`, what `counter_cache:
       true` calls;
     - no floor: the counter can go below zero, as Rails' does;
     - a document without the field counts from 0;
     - declare the field in `readonlyFields`, or a `save` of a copy loaded
       earlier writes the old count back (ADR 0061); this is not enforced;
     - like every `updateAll`, it skips validations, hooks and
       `updatedAt`; add `.set(\.updatedAt, to: now)` to move it;
     - `updateAll` throws `UpdateAllFailed` when the result would pass
       `Int.max` (server code 2, value unchanged) or when the stored value
       is not a number (code 14).
   - `updateDocument`: add `var incs: Document = [:]`, the switch arm
     `case .increment(let amount): incs[path] = amount`, and
     `if !incs.isEmpty { update["$inc"] = incs }` after the `$pull` line.
     The `_id` and overlap preconditions run before the switch and need no
     change; they already cover the new kind.
   - Update the three existing comments (type, `document`,
     `updateDocument`) so each lists `$inc`.
   - Verify: `swift build --target CumulusData`.
2. **Unit tests** in `FieldUpdateTests.swift`. Add `var views: Int` to
   `Shape` (it is only reached through KeyPaths; nothing constructs it)
   and `var hits = 0` to `ShapeSEO`. Verify:
   `swift test --filter CumulusDataTests.FieldUpdateTests`.
3. **Integration suite** `IncrementIntegrationTests.swift` (shape below).
   Verify: `swift test --filter CumulusDataTests.IncrementIntegrationTests`.
4. **`saveAfterIncrementKeepsCount`** in
   `ReadonlyFieldsIntegrationTests.swift`. Verify with
   `--filter CumulusDataTests.ReadonlyFieldsIntegrationTests`.
5. **Trap test** in `UpdateAllTrapTests.swift`. Verify with
   `--filter CumulusDataTests.UpdateAllTrapTests`.
6. **Compile-fail fixture and test.** Verify with
   `--filter CumulusDataTests.CompileFailTests` (the harness typechecks
   against the module `swift test` just built, so step 1 must be in).
7. **Docs:** ADR README index, ADR 0046 status pointer, SKILL.md sentence,
   m4 ledger tick.
8. **Gate:** `swift format lint` is part of `bin/check`; run `bin/check`
   and state the result in the PR body. The generator did not change, so
   the `CUMULUS_GENERATOR_BUILD=1` run is not needed.

## Test Strategy

Swift Testing only. Mongo suites use the existing gate
(`.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await
TestDatabase.isReachable() }`) and never mock the driver.

**`FieldUpdateTests` (no database)**

- `incrementIsAnInc`: `FieldUpdate<Shape>.increment(\.views, by: 1).document
  == ["$inc": ["views": 1] as Document]`; `by: -2` gives `-2`; the stored
  amount `is Int` (BSON's int64 primitive; do not write `Int64`, it is not
  a `Primitive` here).
- `embeddedIncrementIsDotted`: `.increment(\.seo.hits, by: 1)` has path
  `seo.hits`.
- `incrementsMergeBesideSet`: `updateDocument([.set(\.title, to: "a"),
  .increment(\.views, by: 1), .increment(\.seo.hits, by: 2)])` equals
  `["$set": ["title": "a"], "$inc": ["views": 1, "seo.hits": 2]]`, one
  `$inc` key.
- The existing cases are untouched and must pass unchanged. In
  particular `noEmptyOperator`-style expectations prove no empty `$inc`
  key appears when nothing increments; add `!update.keys.contains("$inc")`
  to `noEmptyOperator`.

**`IncrementIntegrationTests` (new, `.serialized`, real Mongo)**

Model, private to the file, collection `increment_probe`:

```swift
@Model("increment_probe")
private struct Counter: Equatable {
    var id: ObjectID
    var name: String
    var count: Int = 0
    var updatedAt: Date
}
```

A `withCounters` helper copied from `withProbes` in
`UpdateAllIntegrationTests.swift` (drop before, drop after, drop on
throw; no index to prepare). Write the closure as `{ db async throws in`.
Documents are written with `insert(on:)` so nothing is stamped.

- `concurrentIncrementsAreAtomic`: insert with `count: 5`. In a
  `withThrowingTaskGroup`, 200 tasks each run
  `Counter.where(\.id == id).updateAll(.increment(\.count, by: 1), on: db)`.
  Expect the returned counts to sum to 200 and the stored `count` to be
  exactly 205.
- `incrementByNegativeDecrements`: from 5, `by: -2` gives 3; then `by: -5`
  gives -2 (pins "no floor"); `by: 0` returns 1 and leaves -2.
- `incrementOfAMissingFieldStartsFromZero`: raw-insert
  `["_id": id, "name": "bare", "updatedAt": date]` through
  `db.mongo[Counter.collection].insert(_:)` (the idiom in
  `ArrayFieldIntegrationTests.swift`); `by: 3` returns 1;
  `Counter.find(\.id, id, on: db).count == 3`. Then the int64 pin:
  `db.mongo[Counter.collection].count(["_id": id, "count": ["$type":
  "long"] as Document]) == 1`.
- `incrementCombinesWithSet`: one call
  `.updateAll(.increment(\.count, by: 1), .set(\.updatedAt, to: t2), on:
  db)` moves both; a second document not matched by the query is equal to
  what was inserted. Also expect an increment alone leaves `updatedAt` as
  inserted.
- `refusedIncrementThrowsUpdateAllFailed`: two raw documents, one with
  `count` = `Int.max`, one with `count` = `"x"`. Incrementing each by 1
  throws `UpdateAllFailed<Counter>` with `code == 2` and `code == 14`
  respectively (pattern: `refusedUpdateThrowsUpdateAllFailed`), and the
  `Int.max` document still reads `Int.max`. This pins the two refusals
  the doc comment promises. Assert on `code`, not on message text.
- A query that matches nothing returns 0 (one `#expect` inside
  `incrementByNegativeDecrements` with a fresh `ObjectID()` is enough).

**`ReadonlyFieldsIntegrationTests.saveAfterIncrementKeepsCount`**

`create` a `Claimable`; load `stale` with `find`; increment `\.count` by 1
three times (or once by 3) through `updateAll`; set `stale.title =
"Edited"` and `save`. Expect: stored `count == 3`, stored `title ==
"Edited"`, `stale.count == 0` (the value keeps what it carried). Then one
more increment gives 4. Modelled on `staleSaveKeepsTheClaim` in the same
file.

**`UpdateAllTrapTests.incrementAndSetOnOnePathTrap`**

`Query<Vase>().updateAll(.increment(\.height, by: 1), .set(\.height, to:
0), on: db)` inside `#expect(processExitsWith: .failure, observing:
[\.standardErrorContent])`, then `expectMessage(result, "Vase: updateAll
changes `height` and `height` in one call")`. The helper already gates the
message on `#if DEBUG`.

**`CompileFailTests.incrementOfANonNumericFieldDoesNotCompile`**

Fixture `increment-non-numeric-field.swift`, copied from
`update-all-without-changes.swift`: hand-written `struct Post: Model` with
`id`, `title: String`, `lovesCount: Int`, a `fieldPath` that knows all
three, and `readonlyFields { [] }`. Header comment in the house form
(issue, ADR 0066 §1, what the marked line is, "Excluded from the
CumulusDataTests target in Package.swift"). Body:

```swift
func count(on db: Database) async throws {
    try await Post.where(\.title == "a").updateAll(.increment(\.lovesCount, by: 1), on: db)
    try await Post.where(\.title == "a").updateAll(.increment(\.title, by: 1), on: db)  // COMPILE-FAIL
}
```

Test: `expectCompileFailure(fixture: "increment-non-numeric-field.swift",
naming: ["KeyPath<Post, String>", "KeyPath<Post, Int>"])`, with the same
`.enabled("swiftc is not available")` trait as its neighbours. The
harness's positive control (the file minus the marked line, warnings as
errors) proves the valid `.increment` line compiles against the real
module. The fixture is under `Tests/`, so `swift format lint` reads it;
keep it formatted.

No existing test or golden changes meaning. No template-compiler or
generator behaviour is touched, so no goldens and no generate-then-build
run.

## Non-Goals

- No `counterCache:` declaration, no association callbacks, no
  `Post.incrementCounter` class method, no `.decrement` (ADR 0066
  alternatives rejected).
- No generic or `FixedWidthInteger`/`Double`/`Int?` overload. Exactly one
  overload, `KeyPath<M, Int>`.
- No floor or clamp at zero, and no enforcement that an incremented field
  is in `readonlyFields`.
- No `$mul`, `$min`, `$max`, `$push`, no `reset_counters`.
- No change to `Query+Update.swift`, `UpdateAllFailed`, `Model`, the
  macros or `Package.swift`.
- No change to `Model.delete(on:)`. Reporting whether a delete removed a
  document is #410.
- No prose-swift change. Declaring `readonlyFields { [\.lovesCount] }` on
  `Post` and the `LovesController` calls belong to #400.
- No second trap test for two increments on one path, and no compile-fail
  fixtures for `Int?`/`Int32`/`Double`. The path check does not look at
  the kind, and the one `String` fixture is what ADR 0066 lists.
- No edit to the body of ADR 0046 or ADR 0066, and no edit to the stale
  line in the `FieldUpdateTests.swift` header ("traps … documented rather
  than tested") beyond adding the #392/ADR 0066 reference.
- Do not rewrite `docs/issues/m4/04-odm-counter-increment.md` (the issue
  draft).

## Risks

- **200 concurrent commands on one connection pool.** Existing suites
  race 2 to 4 tasks; 200 is new. MongoKitten pipelines on its connection,
  so this is expected to work, but it was not run during planning (the
  worktree has no build). If it fails for a driver reason rather than a
  counting one, stop and report; do not lower the number, because the
  issue's criterion names 200.
- **`Int` versus `Int64` in assertions.** `Int64` is not a BSON
  `Primitive` on 64-bit platforms. A test or implementation that writes
  `Int64(amount)` will not compile or will not compare equal.
- **Server version.** The refusal codes (2 and 14) were probed on mongod
  7.0.50, the server on `localhost:27017` here. Other machines have used
  `mongo:8`. Both codes are long-standing; assert the code only.
- **Exit tests and compile-fail tests block the cooperative pool**
  (#358/#365). Adding one of each is within what the suites already do;
  do not add wall-clock bounds.
- **Uncommitted companions.** `docs/adr/0066-…md` is untracked and
  `docs/issues/m4/README.md` is modified in the worktree. Stage both by
  explicit path with the implementation.
- **Linux.** Nothing here is platform-specific, and the compile-fail
  wording was checked on 6.2. No container run is required beyond what
  `bin/check` does locally; say so in the PR body.

## Complexity Assessment

low — one new enum case, one factory and three lines in `updateDocument`,
with the design fixed by an accepted ADR; most of the work is the tests.
(The issue label says medium; that covered the design, which is done.)
