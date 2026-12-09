---
name: cumulus-queue-facts
description: Verified facts for planning CumulusQueue work (ADR 0040) — the claim through MongoKitten, @Model on a package struct with a Document field, payload coding through an existential, the stdlib `Job` name, test isolation per database, and the ledger gap around ADR 0040 §9's test helpers
metadata:
  type: project
---

Verified 2026-12-09 while planning #292 (Swift 6.4.2 macOS, MongoKitten
7.16.3, BSON 8.2.2, local mongod 8.3.17), with a scratch consumer package
depending on the worktree by path. Re-check on a driver bump.

**Probe method.** A scratch package with `.package(name: "cumulus", path:
<worktree>)` plus MongoKitten and Vapor, one executable target under
`.treatAllWarnings(as: .error)`: cold build about 4 minutes (run it in the
background), rebuilds 5 s. It sees only `public` API — `package` seams
(`Database.clock`, `TestDatabase`) cannot be probed this way. A local mongod
is usually listening on 27017; use a `cumulus_probe_<issue>_<pid>` database
and drop it.

**Driver and macro**
- `@Model("…")` on a `package struct` with a `payload: Document` field, a
  `String` enum and several optionals compiles clean outside CumulusData. A
  `nil` optional is an absent key.
- `BSONEncoder().encode(value)` returns a `Document`; decoding through a
  generic function called with an `any P.Type` (implicit opening) round
  trips `ObjectID`, `Date` and a `nil` optional.
- `findOneAndUpdate(where:to:returnValue: .modified).sort(doc).decode(T.self)`
  is the findAndModify spelling. `FindAndModifyBuilder` is a non-Sendable
  class but compiles inside a task group under strict concurrency. Twenty
  concurrent claims over ten documents gave ten distinct documents.
- The claim query `{ availableAt: { $lte: now } }` sorted on `availableAt`
  uses a **sparse** `availableAt_1` index (IXSCAN, one key examined) and
  never matches a document without the field.
- `MongoCollection.findOne` takes the filter unlabelled (`findOne(doc)`),
  unlike `deleteOne(where:)` / `updateOne(where:to:)`.
- `Date.snappedToBSONMillisecond` (Model+Write.swift) was internal to
  CumulusData on 2026-12-09; another target needs it widened to `package`.

**Names**
- `Job` is also `_Concurrency.Job` (deprecated, renamed `ExecutorJob`). With
  `import CumulusQueue` Cumulus's protocol wins with no warning (6.4.2 and
  6.2.4-noble). Without the import the error is `'Job' is deprecated:
  renamed to 'ExecutorJob'`, not "cannot find type" — so `Sources/CumulusQueue`
  cannot be added to `PublicTypeNameTests`' cannot-find pin as it stands.
- `String(describing:)` of a nested type drops the parent (`Nested`);
  `String(reflecting:)` gives `Module.Outer.Nested`.

**Tests**
- The claim takes the oldest document in the whole collection, so any test
  that claims needs its **own database** (derive from `TestDatabase.url`
  with `URLComponents`, as `GeneratorTestSupport` does; drop it after).
  `.serialized` does not help: other suites and targets write `cumulus_jobs`.
- `DriverBoundaryTests`' public-surface scan covered only
  `Sources/CumulusData` on 2026-12-09; the import scan already allowed
  `Sources/CumulusQueue`.
- Running the `db` command group in-process (`app.asyncCommands.commands["db"]`
  with `CommandInput(arguments: ["App", "prepare"])`) needs no `@testable`;
  only success paths, because the commands call `exit(_:)`.

**Ledger**
- ADR 0040 §9's `enqueued(_:)` and `performEnqueued(at:)` had no owning
  issue on 2026-12-09 (#294 owns `runRecurring`; #300/#303 consume
  `performEnqueued`). Check whether a follow-up was filed before planning
  #293, #300 or #303.
- ADR 0040 names only `QueueError.unregistered(name:)`; other error
  spellings are undecided. ADR 0042 §6 expects a package-scoped
  framework-job list in CumulusQueue (#300).

Related: [[cumulus-odm-write-facts]], [[cumulus-fixture-and-test-facts]],
[[cumulus-public-type-naming-facts]].
