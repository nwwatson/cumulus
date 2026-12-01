# Issue #203: ODM: save, update and delete with timestamp maintenance

## Understanding

CumulusData can only `insert`. M2's admin edits and deletes posts, so the
ODM needs writes that change and remove an existing document, and ADR 0013
§7 hands `createdAt`/`updatedAt` maintenance to those writes.

The issue was written before its design ADR. **ADR 0026
(`docs/adr/0026-odm-writes.md`, accepted 2026-12-01) is the authority**;
where the issue body and the ADR disagree, this plan follows the ADR. The
disagreements are listed under ADR Coverage so the issue can be amended.

What #203 ships, per ADR 0026 "Consequences":

- `mutating func create(on:)`: stamps both timestamps, inserts.
- `mutating func save(on:)`: stamps `updatedAt`, replaces the whole
  document by `_id`, throws `ModelNotFound<M>` when nothing matched, never
  upserts.
- `func delete(on:)`: removes by `_id`, silent when the document is gone.
- `WriteContext` (`db`, `operation`, `now`), and the clock on `Database`
  that supplies `now`.
- `Model.stampTimestamps(at:creating:)`: a requirement with a no-op
  default, and the `@Model` emission of the real one.
- `insert` stays raw and unchanged in behaviour.

### Decisions this plan settles (asked for by the pipeline)

1. **Hooks and validations are not introduced here.** #203 adds exactly
   one `Model` requirement, `stampTimestamps`. `validations`,
   `beforeValidation`, `beforeSave`, `beforeCreate`, `Validation`,
   `ValidationErrors` and `ValidationFailed` stay with #204 and #205.
   Reason: a requirement added here would be public API shipped without
   the tests its own issue owns, and #205's criteria ("a hook's mutation
   is persisted", order) could not be reviewed against a diff. `create`
   and `save` therefore run ADR 0026 §1's steps 5 (stamp) and 6 (write)
   only. Each method keeps those two steps adjacent at the end of its
   body so #204/#205 add steps 1 to 4 above them without restructuring.
   `WriteContext` is still built in both methods (its `now` feeds the
   stamp), so #205 passes the same value to the hooks.
2. **Duplicate key on update throws a new sibling, `UpdateFailed<M>`.**
   `create` throws the existing `InsertFailed<M>` (it is an insert, and
   ADR 0026 §6 names it). `save` cannot reuse it: its `description` reads
   "Insert into Post failed" and its `failures[].index` is a batch
   position, both false for an update. Renaming `InsertFailed` is
   source-breaking and is `/design-api` under ADR 0024. ADR 0026 §6
   already anticipates the type as "`InsertFailed`, or the update
   equivalent"; the ADR does not name it, this plan does. #204 later maps
   code 11000 on a single-field unique index from either type to
   `ValidationFailed` and rethrows everything else unchanged.
3. **A failed write leaves the caller's value unstamped.** `create` and
   `save` stamp a local copy, write the copy, and assign it back to
   `self` only after the server accepted it. ADR 0026 does not say what a
   failed write leaves in memory; the issue says `updatedAt` is set "on
   every successful write", and this is the reading that makes the
   sentence true for the in-memory value too.
4. **The clock seam is `package`, on `Database`.** ADR 0026 §8 says
   "`Database` supplies it from a clock that tests replace". No
   app-facing clock API is added: no Prose need names one, and a public
   one would be new surface the ADR does not spell.
5. **A `let` timestamp is not stamped**, the same as `Date?`. An
   assignment to a `let` would not compile, and that would break a model
   that is valid today and never calls `create`.

### Driver facts verified while planning (MongoKitten 7.16.3, `mongo:8` = 8.2.6)

Read from `.build/checkouts/MongoKitten` and probed with `mongosh`
against a throwaway `mongo:8` container.

- **MongoKitten has no `replaceOne`.** `MongoCollection.updateEncoded(
  where:to:)` sends `{ q, u: <encoded model> }` with `multi` and `upsert`
  unset. A `u` without `$` operators is a replacement. That is the call
  `save` uses. Do not use `upsertEncoded`.
- **`UpdateReply`** (`MongoKittenCore/Commands/Update.swift`):
  `updatableCount` is the server's `n` (matched), `updatedCount` is
  `nModified`, `writeErrors: [MongoWriteError]?` (`index`, `code`,
  `message`). The helper returns the reply without looking at it.
- Server replies, all `ok: 1`:

  | Case | Reply |
  |---|---|
  | replace hits a unique index | `n: 0`, `nModified: 0`, `writeErrors: [{ index: 0, code: 11000, errmsg: "Plan executor error during update :: caused by :: E11000 duplicate key error collection: probe.p index: slug_1 dup key: { slug: \"a\" }" }]` |
  | `_id` not in the collection | `n: 0`, `nModified: 0`, no `writeErrors` |
  | replacement identical to the stored document | `n: 1`, `nModified: 0` |
  | replacement differs | `n: 1`, `nModified: 1`; keys absent from the replacement are removed |
  | collection validator refuses the replacement | `n: 0`, `writeErrors: [{ code: 121, … }]` |
  | `deleteOne` by `_id`, present / missing | `n: 1` / `n: 0`, no error |

  Two consequences the implementation must respect:
  1. **`save` reads `writeErrors` before the matched count.** A duplicate
     key also reports `n: 0`; checking the count first would report a
     duplicate as `ModelNotFound`.
  2. **"Not found" is `updatableCount == 0`, never `updatedCount == 0`.**
     Saving an unchanged document reports `nModified: 0` and must
     succeed.
- The update path's duplicate message is **prefixed** (`Plan executor
  error during update :: caused by :: E11000 …`), unlike insert's, which
  starts with `E11000`. Tests assert `contains("E11000")`, never a
  prefix. #204's index-name parse must search, not anchor.
- **`DeleteReply`**: `deletes` is `n`. A command-level failure (`ok` not
  1) fails to decode as the reply type and `executeCodable` throws the
  driver's error; that holds for update and delete alike.
- No delete refusal could be provoked on mongod 8: a capped collection
  and a validated collection both delete normally.
- BSON stores `Date` as `Int(timeIntervalSince1970 * 1000)`: millisecond
  precision, truncated.

## Milestone

M2 (PRD §5: "write and publish a post through the Swift admin"). The
Prose need: `prose-rails/app/controllers/admin/posts_controller.rb`
`#update` (edit form) and `#destroy` (delete button), and `#create`,
which needs stamped timestamps. Epic #19; ledger line in
`docs/issues/m2/README.md`.

## ADR Coverage

Covered by accepted ADRs; **no `/design-api` run is needed.**

- **ADR 0026** §1 (`create`/`save`/`delete`, `insert` unchanged, write
  order), §5 (`WriteContext`), §7 (full replace), §8 (stamping, the
  clock on `Database`), and "Consequences" (the #203/#204/#205 split and
  the file names).
- **ADR 0013** §7 (timestamps by name), §11 (`insert`), §12 (driver
  types), §2 (`fieldPath`; nothing here resolves a KeyPath).
- **ADR 0015**: the driver-boundary inventory is unchanged.
- **ADR 0024**: two new public top-level names, audited below.

One name is not spelled by any ADR: **`UpdateFailed<M>`**. ADR 0026 §6
covers its existence ("or the update equivalent") and leaves the name
open. The pipeline asked this plan to name it; it is flagged here for
the user's confirmation. If a different name is wanted, it is a rename
in step 5 and nothing else moves.

### Acceptance criteria vs ADR 0026

| # | Issue text | ADR 0026 | What the implementation satisfies |
|---|---|---|---|
| 1 | "`save` on a new model inserts it." Sample: `save(on:)` "insert if new, update if persisted". | §1: `create` inserts; `save` never inserts and never upserts. | `create(on:)` inserts. `save(on:)` on a never-persisted model throws `ModelNotFound<M>` and writes nothing. |
| 2 | Title and Rails analogue name an `update`. | §1 defines no `update` method. | No `update`. Mutate the value, call `save`. |
| 3 | "throws a typed error (for example `DocumentNotFound`)". | §1: "throws the existing `ModelNotFound<M>`". | `ModelNotFound<M>`, which is an `AbortError` with status 404. No new type. |
| 4 | "Deleting a missing one has the outcome the ADR specifies." | §1: does not throw. | `delete` returns normally; a test pins it, including a second delete. |
| 5 | "A unique-index violation on update surfaces as the same typed error insert uses (`InsertFailed`'s 11000 path, or its … replacement)." | §6: "`InsertFailed`, or the update equivalent". | `save` throws `UpdateFailed<M>` with `code == 11000`; `create` throws `InsertFailed<M>`. Two types, not one. |
| 6 | Sample: `Post.where(\.status == .draft).deleteAll(on:)`, "only if the ADR keeps it". | Not kept: §1 lists `delete(on:)` only. | No `deleteAll`. |
| 7 | "`updatedAt` is set on every successful write." | §1, §8: `insert` is a write and never stamps. | Every successful `create` and `save`. `insert` and `firstOrInsert` carry values verbatim. |
| 8 | "`createdAt` is set once on insert and never changed by an update." | §7: `save` replaces the whole document with the in-memory value. | `save` never *stamps* `createdAt`. It writes the value the model carries, so app code that assigns `createdAt` and saves does change it. `create` overwrites a caller-supplied `createdAt`. |
| 9 | "A model without those fields is untouched." | §8: each field on its own; a non-`Date` type is not stamped. | A model with one of the two gets that one stamped. `Date?` and `let` are not stamped. |
| 10 | "Partial `$set` updates (08) — this issue may do a full replace." | §7: full replace is the final design; #206 is closed. | Full replace. A key the model does not encode (a `nil` optional, or a field the struct does not declare) is removed from the stored document. |

Criteria 3, 4, 6 and 10 are resolutions the issue deferred to the ADR,
not contradictions. Criteria 1, 2, 5, 7 and 8 need the issue's wording
amended.

### Public type names (ADR 0024)

- New public top-level types: `WriteContext`, `UpdateFailed`. Probed
  2026-12-01 on Swift 6.4.2 macOS with the `CompileFailTests` flag set:
  a file importing Foundation, Vapor and MongoKitten reports `cannot
  find type` for both, with the controls `Data`, `Request`, `ByteBuffer`
  and `FieldPath` resolving. **Not probed on Linux**; step 9's container
  run of `PublicTypeNameTests` is the proof.
- `PublicTypeNameTests` scans the sources and picks the two names up by
  itself. It needs no edit and must stay green. The MongoKitten test's
  accepted set stays `FieldPath` and `Group`.
- `WriteContext.Operation` is the ADR's spelling. It is a nested type,
  so ADR 0023's rule (top-level names) does not apply, but it shares its
  name with `Foundation.Operation`. Inside `WriteContext` the bare name
  resolves to the nested enum; app code writes `write.operation ==
  .create` and never needs the type name.
- No ADR is edited. ADR 0024's count of 48 is a dated audit.

### Driver boundary (ADR 0013 §12, ADR 0015)

No new public declaration mentions a driver type. `UpdateFailed.id` is
`ObjectID`, the allowed alias (`SeedMismatch.id` is the precedent).
`UpdateFailed` copies `code` and `message` out of `MongoWriteError` as
`Int` and `String`, as `InsertFailed` does. The clock is
`@Sendable () -> Date`. `DriverBoundaryTests` needs no edit and its
allowlist stays at two rows.

## Files to Touch

Source:

- `Sources/CumulusData/Database.swift` — add `import Foundation`; a
  stored `package let clock: @Sendable () -> Date`; a defaulted `clock`
  parameter on the `package init` (`{ Date() }`); `package func
  withClock(_:) -> Database`, a copy sharing the same `mongo`. Why: ADR
  0026 §8's seam.
- `Sources/CumulusData/WriteContext.swift` (new) — `public struct
  WriteContext: Sendable` with `public enum Operation: Sendable { case
  create, update }`, `public let db`, `operation`, `now`, and a
  `package init`. `///` docs; Rails analogue: none (Rails callbacks read
  `self` and `Time.current`).
- `Sources/CumulusData/Model.swift` — add `import Foundation`; add the
  requirement `mutating func stampTimestamps(at now: Date, creating:
  Bool)` and its no-op default in the existing `extension Model`. It
  **must be a requirement**, not only an extension method: `create` and
  `save` are generic over `Self`, and only a requirement dispatches to
  the macro's witness. Update the protocol's doc comment to list it.
- `Sources/CumulusData/Model+Write.swift` (new) — `create(on:)`,
  `save(on:)`, `delete(on:)` in an `extension Model`, with `///` docs
  and Rails analogues.
- `Sources/CumulusData/UpdateFailed.swift` (new) — `public struct
  UpdateFailed<M: Model>: Error, Sendable, CustomStringConvertible` with
  `public let id: ObjectID`, `code: Int`, `message: String`, a `package
  init`, and a description of the form `Update of Post _id <hex>
  failed: <message> (code <n>)`. Rails analogue:
  `ActiveRecord::RecordNotUnique` from `save!`.
- `Sources/CumulusData/ModelNotFound.swift` — add `package init(id:
  ObjectID)`, which builds a `Query<M>` with the raw `["_id": id]`
  fragment appended to `conditions` (the `firstOrInsert` idiom; nothing
  resolves `\.id` generically) and delegates to `init(query:)`. Update
  the doc comment: also thrown by `save(on:)`.
- `Sources/CumulusData/Model+Insert.swift` — widen `throwIfRefused` from
  `private` to internal so `create` reuses it. Reword the `insert(on:)`
  and `insert(_:on:)` doc comments: they say validations and callbacks
  are "(M2)"; say instead that `insert` is the verbatim path and
  `create(on:)` is the stamping one. No behaviour change.
- `Sources/CumulusData/Macros.swift` — add `named(stampTimestamps)` to
  `@Model`'s `names:`; add one sentence to the macro's doc comment on
  what is stamped and when the method is emitted.
- `Sources/CumulusDataMacros/StoredProperties.swift` — record `isLet` on
  `StoredProperty` (the scan already reads `bindingSpecifier`); add an
  emitter returning `String?` for `stampTimestamps`.
- `Sources/CumulusDataMacros/ModelMacro.swift` — append the emitter's
  result to `members` when it is non-nil. `EmbeddedMacro.swift` is not
  touched.

Tests:

- `Tests/CumulusDataMacrosTests/ModelMacroTests.swift` — new expansion
  pins (see Test Strategy). No existing pin changes: no pinned struct
  declares `createdAt` or `updatedAt`.
- `Tests/CumulusDataTests/TimestampStampingTests.swift` (new) — the
  stamping rules against compiled models, no database.
- `Tests/CumulusDataTests/WriteIntegrationTests.swift` (new) — the Mongo
  suite.

Docs and ledger:

- `.claude/skills/cumulus-conventions/SKILL.md` — the ODM idioms bullet
  "M1 writes are `insert(on:)` only" (line 369) becomes a short writes
  bullet: `create`/`save`/`delete`, what each throws, `insert` verbatim.
- `docs/issues/m2/README.md` — tick the `#203` line under "Progress".
- `.claude/agent-memory/issue-planner/` — the planner's memory files
  changed while planning; stage them by explicit path (see step 10).

Not touched: `Package.swift` (no new target or dependency), any ADR,
`DriverBoundaryTests.swift`, `PublicTypeNameTests.swift`,
`InsertFailed.swift`, `IndexPlan.swift`, `Query*.swift`.

## Order of Operations

0. **Branch.** The checkout is on `design-199-odm-writes`, already
   merged. `git fetch origin`, then cut `issue-203-odm-writes` from
   `origin/master`. The worktree carries unrelated uncommitted files
   (`.claude/agent-memory/issue-reviewer/*`, `prose-screenshots/`);
   leave them alone and stage explicit paths throughout.
1. **Clock on `Database`.** Add `clock`, the defaulted init parameter and
   `withClock(_:)`. `Database.connect` keeps calling the init without a
   clock. Verify: `swift build`.
2. **`WriteContext.swift`.** Verify: `swift build`.
3. **The requirement.** Add `stampTimestamps(at:creating:)` and its
   default to `Model`. Verify: `swift build --build-tests`; every
   existing model still compiles, which is the proof of "all defaulted,
   so every existing model compiles unchanged".
4. **The macro.**
   - `StoredProperty.isLet`.
   - The emitter. A property is stamped when its key (backticks
     stripped) is `createdAt` or `updatedAt`, it is a `var`, it is not
     optional, and its type text without whitespace is `Date` or
     `Foundation.Date` (the same comparison `hasObjectID` makes). The
     emitter returns `nil` when neither qualifies.
   - The emitted method mirrors `access` and takes `(at now: <type>,
     creating: Bool)`, where `<type>` is the first qualifying property's
     type text as written. It assigns `self.<name> = now` under `if
     creating` for `createdAt` and unconditionally for `updatedAt`, each
     only when that property qualifies. Mirroring the written type means
     the expansion introduces no name the struct's own file does not
     already resolve.
   - `named(stampTimestamps)` in `Macros.swift`.
   - Write the expansion pins from the tool's formatted output, and
     `TimestampStampingTests`.
   Verify: `swift test --filter CumulusDataMacrosTests` and `swift test
   --filter TimestampStampingTests`.
5. **`UpdateFailed.swift`** and **`ModelNotFound.init(id:)`**. Verify:
   `swift build`.
6. **`Model+Write.swift`.** Widen `throwIfRefused` first.
   - `create`: build the `WriteContext` (`.create`, `now: db.clock()`);
     copy `self`; stamp the copy with `creating: true`; `insertEncoded`
     the copy; `throwIfRefused`; assign the copy to `self`.
   - `save`: build the context (`.update`); copy; stamp with `creating:
     false`; `updateEncoded(where: ["_id": id], to: copy)`; **if
     `writeErrors` is non-empty throw `UpdateFailed` from its first
     entry; then if `updatableCount == 0` throw `ModelNotFound(id:)`**;
     assign the copy to `self`.
   - `delete`: `deleteOne(where: ["_id": id])`; the count is not read.
     Add a code comment, in the style of `throwIfRefused`'s note on
     `writeConcernError`, that the reply's `writeErrors` is deliberately
     not read: no refusal of a delete by `_id` could be provoked on
     mongod 8, and command-level failures are thrown by the driver.
   - One comment in `create` and one in `save` naming the two steps as
     ADR 0026 §1's steps 5 and 6.
   - Doc comments state only what this code does. They must not say
     validations or hooks run. They do say: `save` replaces the whole
     document, so a `nil` optional's key is removed; `save` never
     inserts; the stamped instant is stored at millisecond precision, so
     a value read back can differ from the in-memory one below 1 ms.
7. **`WriteIntegrationTests.swift`.** Start a MongoDB first (`docker
   compose up -d`, or `docker run -d -p 27017:27017 mongo:8`); none was
   listening on `localhost:27017` when this plan was written. A run in
   which the suite is skipped proves nothing about this issue.
8. **Docs.** The SKILL.md bullet and the doc-comment rewordings listed
   under Files to Touch.
9. **Gates.**
   - `swift format --in-place --recursive Sources Tests Plugins`, then
     `bin/check` with Mongo up.
   - The skip path: `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/x
     swift test --skip-build --filter "Write integration"` reports the
     suite skipped, not failed.
   - Ten consecutive `swift test --skip-build --filter "Write
     integration"` runs, all green (the sole-writer rule's check).
   - The mutant probes under Test Strategy, each reverted afterwards.
   - Linux: pipe `git archive "$(git write-tree)"` into a
     `swift:6.2-noble` container on its native filesystem, with a
     `mongo:8` container reachable, and run `swift test --filter
     CumulusDataTests`. This covers the Glibc/Foundation `Date` spelling
     in the real macro expansion, `PublicTypeNameTests` on Linux, and
     the suite. `CumulusDataMacrosTests` does not run on Linux; the
     compiled models in `TimestampStampingTests` are the Linux proof of
     the expansion. The `Internal Error: dataCorrupted` line is
     harmless (ADR 0017).
   - The CLI generator is not changed, so the
     `CUMULUS_GENERATOR_BUILD=1` run is not required.
10. **Ledger, memory, PR.** Tick `#203` in `docs/issues/m2/README.md` in
    the same PR. Stage `.claude/agent-memory/issue-planner/` changes by
    explicit path. The PR body states the `bin/check` result, the Linux
    run, the mutant results, and the criteria-vs-ADR table above so the
    issue can be amended. Commit message body: "Serves M2".

## Test Strategy

All Swift Testing. No mocked driver.

### `@Model expansion` (existing suite, `Tests/CumulusDataMacrosTests/ModelMacroTests.swift`, macOS only)

New cases, pinned from the tool's BasicFormat output:

- both fields: the method, with `createdAt` under `if creating` and
  `updatedAt` unconditional;
- `createdAt` only; `updatedAt` only;
- a `public struct`: `public mutating func`;
- `Foundation.Date` spelled: stamped, and the parameter type is spelled
  the same way;
- not stamped, and no method emitted: `createdAt: Date?`, `let
  createdAt: Date`, `createdAt: String`.

The existing `Category` pin has neither field and must stay byte-for-
byte unchanged; that is the pin for "a model without those fields is
untouched".

### `Timestamp stamping` (new suite, `Tests/CumulusDataTests/TimestampStampingTests.swift`, no database, runs on Linux)

Private `@Model` structs, `stampTimestamps` called directly with fixed
whole-second dates:

- both fields, `creating: true` sets both; `creating: false` sets
  `updatedAt` and leaves `createdAt`;
- one-field models, each direction;
- a model with neither: the call compiles and changes nothing (the
  default);
- `Date?` and `let` fields keep their values;
- **through a generic**: a `func stamp<M: Model>(_ model: inout M, …)`
  helper reaches the macro's method. This pins "requirement, not
  extension method".

### `Write integration` (new suite, `Tests/CumulusDataTests/WriteIntegrationTests.swift`)

`@Suite("Write integration", .serialized, .enabled("MongoDB unreachable
at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() })`,
following `InsertIntegrationTests`: `withApp`, `app.cumulus.database
.connect(to: TestDatabase.url)`, private models in collections only
this suite writes (`write_probe`: `id`, `title`, `slug`, `note:
String?`, `createdAt`, `updatedAt`, `indexes` = one unique index on
`slug`; `write_bare_probe`: no timestamps), dropped before and after
each case. The unique index is created with `IndexPreparer.prepare(
models:on:options:)`. Time is pinned with `db.withClock { fixed }`,
using whole-second dates; there are no sleeps.

| Case | Asserts |
|---|---|
| create inserts and stamps | both fields equal the pinned instant, overwriting the values the initializer was given; `find` by id equals the in-memory value; count is 1 |
| insert then save then reload | clock moved from t1 to t2: `updatedAt == t2`, `createdAt == t1`, edited field stored, in-memory equals reloaded, count still 1 |
| save replaces the whole document | `note` set to `nil` then saved: the raw stored document (read through `db.mongo`) has no `note` key |
| saving an unchanged model succeeds | two saves at the same pinned instant, no throw (`nModified` is 0) |
| save of a missing `_id` | throws `ModelNotFound<Probe>`; `filter` contains the id's hex string; `status == .notFound`; count stays 0 (no upsert); the in-memory value is unstamped |
| duplicate key on save | throws `UpdateFailed<Probe>` with `code == 11000`, `id` the model's, `message` containing `E11000` and `slug_1`; the stored document is unchanged; in-memory `updatedAt` is unchanged |
| duplicate key on create | throws `InsertFailed<Probe>` with code 11000; in-memory timestamps unchanged; count unchanged |
| delete removes exactly one | two documents, one deleted: count 1, the other still found |
| delete of a missing document | returns normally, twice in a row |
| a model without timestamps | create, edit, save, reload: equal; nothing but the edited field changed |
| `withClock` shares the connection | `db.withClock { … }.mongo === db.mongo` |

`insert` not stamping is already pinned by `InsertIntegrationTests`
("createdAt carried as given"); that suite is not changed and must stay
green.

### Mutant probes (run by hand, results in the PR body, each reverted)

| Mutant | Must turn red |
|---|---|
| `save` checks the matched count before `writeErrors` | "duplicate key on save" (throws `ModelNotFound` instead) |
| `save` tests `updatedCount == 0` | "saving an unchanged model succeeds" |
| `save` calls `upsertEncoded` | "save of a missing `_id`" |
| `create`/`save` stamp `self` instead of a copy | the two duplicate-key cases and the missing-`_id` case |
| `stampTimestamps` removed from the protocol (kept in the extension) | "through a generic", and every stamping integration case |
| `save` stamps with `creating: true` | "insert then save then reload" |

### Suites that must stay green without edits

`DriverBoundaryTests`, `PublicTypeNameTests`, `CompileFailTests`,
`InsertIntegrationTests`, `SeedIntegrationTests`. No golden file is
involved; no existing test or pin changes.

## Non-Goals

- **Validations and hooks:** `validations`, `Validation`,
  `ValidationErrors`, `ValidationFailed`, `beforeValidation`,
  `beforeSave`, `beforeCreate`, and the 11000 → field-error mapping.
  #204 and #205. Do not add the requirements as no-op defaults "to save
  a later diff".
- **`deleteAll`, `update`, `upsert`, a `save` that inserts.** ADR 0026
  §1 has none of them.
- **Partial updates, snapshots, `$set`, optimistic locking.** ADR 0026
  §7; #206 is closed.
- **A public clock API** (`Database.withClock` as `public`, a
  `CumulusTesting` helper, a public `WriteContext` initializer). No
  Prose need names one yet. If #205 or #212's tests need to build a
  `WriteContext` from an app's test target, that issue raises it.
- **Rounding `now` to milliseconds** so the in-memory stamp equals the
  stored one. Documented instead; a follow-up if the port trips on it.
- **Renaming or reshaping `InsertFailed`**, or merging it with
  `UpdateFailed`. A rename is `/design-api` (ADR 0024).
- **A typed error for a refused delete.** None could be provoked.
- **Macro diagnostics** for `Date?`, `let`, or one-field timestamp
  shapes. ADR 0026 §8 leaves them alone.
- **Stamping inside `@Embedded` structs**, and stamping in `insert`,
  `insert(_:on:)` or `firstOrInsert`.
- **Cascading deletes, after-callbacks, transactions.**
- **Editing any ADR**, the `DriverBoundaryTests` allowlist or the
  `PublicTypeNameTests` accepted set.
- **Using `create`/`save` in `CumulusFixtures`, the `cumulus new`
  template or prose-swift.** The port's use is #218.

## Risks

- **Check order in `save`.** Covered above; it is the one place a
  plausible implementation is silently wrong, and only the duplicate-
  key test catches it.
- **Full replace drops what the model does not encode.** A stored field
  the struct does not declare (for example one the Rails export wrote
  and the port has not modelled) is removed by the first `save`. This is
  ADR 0026 §7's design, not a bug, but it is new behaviour for imported
  data. The `save` doc comment says so; the PR body should repeat it for
  #218.
- **Millisecond truncation.** With the real clock, `post.createdAt`
  after `create` can differ from the reloaded value by under 1 ms, so an
  app test comparing the two with `==` can fail. Framework tests avoid
  it with whole-second pinned dates.
- **A model that hand-writes `stampTimestamps` and also declares a
  conventional field** gets a redeclaration error from the expansion.
  No such model exists; a custom stamper belongs on a model without the
  conventional names. Not handled.
- **A struct whose module declares its own `Date` type** would get a
  method whose parameter is that type, which does not satisfy the
  requirement, so nothing is stamped. Not handled; no such model exists.
- **`ModelNotFound` is a 404.** An unhandled `save` on a concurrently
  deleted document answers 404 through Vapor's `ErrorMiddleware`. That
  matches Rails' `RecordNotFound`, and it is what ADR 0026 §1 chose, but
  it is new for a write path.
- **Interim behaviour.** Between this PR and #204/#205, `create` and
  `save` are public and run no validations or hooks. Doc comments must
  be true for the code as merged.
- **Mongo availability.** Without a reachable MongoDB the integration
  suite skips and `bin/check` is green with none of the acceptance
  criteria exercised. Step 7 and step 9 require a live server.
- **Linux.** The name probe and the macro's `Date` handling were checked
  on macOS only while planning. Step 9's container run is required, not
  optional.
- **`unused` warnings as errors.** In the `updatedAt`-only expansion the
  `creating` parameter is unused; an unused parameter is not a warning,
  but the compiled one-field models in `TimestampStampingTests` are the
  check under the repo's `-warnings-as-errors`.

## Complexity Assessment

medium — the design is fully settled by ADR 0026 and the driver's reply
shapes were probed, leaving three small methods, two small types, one
macro emitter and two new suites; the label says high, which reflected
the open design the ADR has since closed.

## Amendment 1 — review of PR #222 (2026-12-01)

The review of #222 approved the PR with two non-blocking findings. The user
chose to fold both into this PR. The two nits stay out of scope.

1. **Round the write timestamp to BSON precision.** This replaces the
   "Millisecond truncation" risk above.
   - **Problem:** with the real clock, a value returned by `create` or
     `save` is not `==` to its reloaded copy. The in-memory `Date` keeps
     sub-millisecond precision, while BSON stores whole milliseconds.
   - **Fix:** in the write path (`Model+Write.swift`), reduce the
     clock's `now` to whole milliseconds before it goes into
     `WriteContext` and `stampTimestamps`. Doing it there covers any
     clock, including a pinned one. Leave `Database.clock` unchanged.
   - **Probe the arithmetic first.** Using MongoKitten's real encoder
     and decoder, find the reduction whose result reloads as an `==`
     `Date`. Watch for floating-point values that encode one
     millisecond low (for example `x.xxx999…`). If no simple expression
     round-trips exactly, stop and report rather than improvise.
   - **Test:** add a `WriteIntegrationTests` case that runs with the
     **real clock**, with no `withClock`. After `create` and then after
     `save`, the in-memory model must be `==` to the value
     `find(id:on:)` returns. Repeat it over enough iterations (for
     example 50) that a one-in-many rounding miss would show.
   - **Docs:** update any doc comment that still warns about the
     sub-millisecond difference.
2. **Pin "`insert` and `firstOrInsert` stamp nothing" directly.** Add a
   `WriteIntegrationTests` case:
   - **Model:** one with both `createdAt` and `updatedAt`.
   - **Clock:** pinned to t2.
   - **Calls:** `insert` with caller-supplied t0/t1, then
     `firstOrInsert` of a second model with its own values.
   - **Check:** the stored and in-memory timestamps are exactly the
     caller's values, not t2.

## Amendment 2: snap to a millisecond that round-trips (2026-12-01)

This replaces Amendment 1, item 1. Item 2 stands unchanged.

**Probe result.** The build's probe found that BSON encodes a `Date` as
`Int(t * 1000)`, which truncates, and decodes it as
`Double(k) / 1000`. For some whole milliseconds `k`, the decoded `Date`
encodes back as `k - 1`. These fall in bands just above powers of two in
seconds: about 8% of milliseconds between 2038-01-19 and 2039-09-08,
similar bands in 1987, 2004 and 2106, and worse before 1985. So no
plain rounding can make every stamp equal its reload. The user chose to
snap.

1. **Snap the write timestamp to a fixed point of the BSON round trip.**
   - In `Model+Write.swift`, set
     `s = Date(timeIntervalSince1970: Double(Int(t * 1000)) / 1000)`,
     using the encoder's own conversion.
   - Then repeat `s = Date(timeIntervalSince1970: Double(Int(s.timeIntervalSince1970 * 1000)) / 1000)`
     until it stops changing. Bound the loop, for example to 4
     iterations, and prove the bound in the probe.
   - Put this in one small internal helper with a `///` comment that
     says why it exists: BSON truncates on encode.
   - The result moves the stamp back by at most a millisecond or two.
     Apply it to whatever the clock returns, pinned or real. Leave
     `Database.clock` unchanged.
2. **Probe first.** Use a throwaway test and delete it afterwards. Over
   the sparse 1970–2200 sweep and the 2038 band, the snapped value must
   round-trip exactly through the real `BSONEncoder`/`BSONDecoder`
   every time. Record how many iterations the loop needed at most. If a
   case doesn't converge, or doesn't round-trip within the bound, stop
   and report.
3. **Tests.**
   - A `WriteIntegrationTests` case using the real clock (no
     `withClock`), run for 50 iterations: after `create` and then after
     `save`, the in-memory model `==` the value `find(id:on:)` returns.
   - A `WriteIntegrationTests` case with the clock pinned to an instant
     in the 2038 band that the probe showed fails under plain
     truncation. After `create`, the in-memory model `==` its reload.
   - A unit test of the helper: idempotent, never later than its input,
     and within 2 ms of it.
4. **Docs.** Update the doc comments that warn about the sub-millisecond
   difference: a written value now equals its reload. Also note that
   the stamp can be up to a millisecond or two earlier than the clock
   reading.
