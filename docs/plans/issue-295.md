# Issue #295: ODM: conditional atomic updates on a query, and iterating a large result in batches

## Understanding

Implement ADR 0046 (accepted 2026-12-09, `docs/adr/0046-query-update-all-and-batches.md`)
exactly. The ADR is the authority on names, signatures and behaviour. Read it in
full before starting. This plan does not restate its rationale. It pins down
how to build it and how to test it. The issue's first acceptance criterion ("an ADR
is accepted") is already met by ADR 0046.

Four public additions to CumulusData, all on `Query<M>`:

1. `updateAll(_ first: FieldUpdate<M>, _ rest: FieldUpdate<M>..., on: Database) async throws -> Int`,
   marked `@discardableResult`. It sends one `updateMany` and returns the
   server's matched count `n`, not `nModified`. It skips validations, hooks
   and timestamps.
2. `FieldUpdate<M>`, a value holding one KeyPath-typed `$set`/`$unset`, built
   with `.set(\.x, to: v)`. When the value is `nil` it unsets the field.
3. `UpdateAllFailed<M>`, thrown for any `writeErrors` entry in the reply.
4. `batches(of:on:) -> ModelBatches<M>` (an AsyncSequence of `[M]`) and
   `each(batchSize: = 1000, on:) -> ModelEach<M>` (an AsyncSequence of `M`).
   Both are keyset walks on `_id`.

**Facts verified while planning. The ADR does not state them, and the
implementation and tests depend on them:**

- **The ADR overstates "a document inserted mid-walk is normally seen".**
  MongoKitten's `ObjectId()` is a 4-byte seconds timestamp followed by 8
  **random** bytes. There is no counter
  (`.build/checkouts/BSON/Sources/BSON/Types/ObjectId.swift`, `init()`). A
  document inserted in a *later second* than the last yielded `_id` is
  always seen. One inserted in the *same second* is seen or missed at random.
  The `batches` doc comment must say this precisely; that is allowed by
  "documented on `batches`". The test `batchesSeeAnInsertPastTheCursor` must
  not depend on wall-clock seconds. Seed the walk with fixed, old ObjectIDs
  (see Test Strategy).
- **`ObjectId`'s `<` is broken in BSON 8.** When the timestamps are equal it
  returns `lhs._random == rhs._random` (ObjectId.swift, about line 106). So
  `[ObjectID].sorted()` is wrong for ids made in the same second. Mongo
  orders `_id` by bytes. **Tests that compare against the expected `_id`
  order must sort by `.hexString`**, never with `<`/`sorted()`. Production
  code never compares ObjectIDs in Swift. The walk reads the last element
  of the server-sorted batch.
- MongoKitten's `MongoCollection.updateMany(where: Document, to: Document)
  async throws -> UpdateReply` (`.build/checkouts/MongoKitten/Sources/MongoKitten/CollectionHelpers/Collection+Update.swift:84`)
  sends `multi: true`. A `to:` document made of `$` operators is an update,
  not a replacement. `UpdateReply.updatableCount` is `n` (matched),
  `updatedCount` is `nModified`, and `writeErrors: [MongoWriteError]?`
  holds `code` and `message`. The helper does not check `ok`. A refused
  write comes back as `ok: 1` with `writeErrors`, so read `writeErrors`
  **before** the count, as `save` does (`Model+Write.swift`).
- Overload resolution for the two `set` factories was probed with a stub on
  Swift 6.4.2 (macOS) and 6.2 (`swift:6.2-noble`):
  - `.set(\.optionalDate, to: Date())`, `.set(\.optional, to: nil)`, and
    `.set(\.optional, to: someOptionalVar)` all pick the `KeyPath<M, V?>`
    overload.
  - `.set(\.title, to: "t")` on a non-optional field picks the
    `KeyPath<M, V>` overload.
  - Neither toolchain reports an ambiguity.
- A stub `ModelBatches`/`ModelEach` (`AsyncSequence, Sendable`,
  `typealias Failure = any Error`, Sendable struct iterators with
  `mutating func next() async throws`) compiles under `-swift-version 6
  -warnings-as-errors` on both toolchains. It iterates cleanly from
  `@MainActor` and from inside an actor. Gotcha: inside the nested
  `AsyncIterator`, an unqualified `min(…)`/`max(…)` resolves to
  `AsyncSequence`'s instance method and fails to compile. Write `Swift.min`
  if needed.
- `updateAll(on: db)` with zero changes fails with `missing argument for
  parameter #1 in call` on both toolchains (stub probe).
- None of the words in the new public declarations is a top-level public
  type name in the driver modules that `DriverBoundaryTests` scans. That
  set has 158 names and was checked for `AsyncIterator`, `Element`,
  `Failure`, `FieldUpdate`, `ModelBatches`, `ModelEach`, `UpdateAllFailed`
  and the parameter names. `grep -w` also finds none of the four new type
  names in MongoKitten, BSON or Vapor.

Interpretation flagged: the ADR says that sequences give "cancellation …
for free". MongoKitten ignores task cancellation mid-command. To make the
claim true, each `next()` calls `try Task.checkCancellation()` before its
`find`. This is one line, and it is tested. It matters because ADR 0040
cancels `perform` at shutdown and the digest and newsletter jobs walk in
batches.

## Milestone

M3, the newsletter, subscriber notifications and digests in Prose. ADR 0046's
"Pulling need" table reads the Prose files: `app/models/post/notifiable.rb`
(claim by conditional `update_all`), `app/jobs/send_digests_job.rb`
(`update_all` plus `in_batches`), and `send_newsletter_job.rb`,
`send_post_notifications_job.rb` and `publish_scheduled_posts_job.rb`
(`find_each`). It unblocks #310, #312 and #313.

## ADR Coverage

ADR 0046 (accepted, extends 0026 and 0013 §3) covers every new public
declaration: `Query.updateAll`, `FieldUpdate`, `UpdateAllFailed`,
`Query.batches(of:on:)`, `Query.each(batchSize:on:)`, `ModelBatches` and
`ModelEach`. ADR 0015 and 0013 §12 are unchanged: no public declaration
names a driver type. ADR 0021 governs the trap behaviour (debug message,
silent in release). ADR 0016 §3 governs the blank-text-search short circuit.
No new ADR is needed.

## Files to Touch

- `Sources/CumulusData/FieldUpdate.swift` (new): `public struct FieldUpdate<M: Model>: Sendable, CustomStringConvertible` with the two `set` factories, a `package` kind enum, and the update-document builder with the repeated-path and `_id` preconditions.
- `Sources/CumulusData/Query+Update.swift` (new): `Query.updateAll(_:_:on:)` and the shared skip/limit precondition helper.
- `Sources/CumulusData/UpdateAllFailed.swift` (new): `public struct UpdateAllFailed<M: Model>: Error, Sendable, CustomStringConvertible` with `query`, `code` and `message`.
- `Sources/CumulusData/Query+Batches.swift` (new): `Query.batches(of:on:)`, `Query.each(batchSize:on:)`, `ModelBatches<M>` and `ModelEach<M>` with their iterators.
- `Tests/CumulusDataTests/FieldUpdateTests.swift` (new, no Mongo): the update-document shape (`$set`/`$unset`, dotted embedded path, merging) and `description`.
- `Tests/CumulusDataTests/UpdateAllIntegrationTests.swift` (new, real Mongo): `conditionalUpdateClaimsOnce`, `settingNilUnsetsTheField`, `bulkUpdateTouchesOnlyMatches`, `updateAllLeavesUpdatedAtAlone`, `refusedUpdateThrowsUpdateAllFailed`.
- `Tests/CumulusDataTests/BatchesIntegrationTests.swift` (new, real Mongo): `batchesCoverEveryDocument`, `batchesHonourConditionsInIDOrder`, `batchesSeeAnInsertPastTheCursor`, `emptyResultYieldsNoBatches`, `cancellingStopsTheWalkBeforeTheNextBatch`.
- `Tests/CumulusDataTests/TextSearchIntegrationTests.swift`: add `updateAll`/`batches`/`each` to the existing closed-handle loop in `blankSearchIssuesNoCommand`.
- `Tests/CumulusDataTests/CompileFail/update-all-without-changes.swift` (new fixture): `updateAll(on:)` with no change does not compile.
- `Tests/CumulusDataTests/CompileFailTests.swift`: one new `@Test` for that fixture, plus a mention in the header comment's list.
- `.claude/skills/cumulus-conventions/SKILL.md`: one "ODM idioms" bullet on `updateAll` and `batches`/`each`, because this file is the app-facing guide.
- `docs/issues/m3/README.md`: tick `#295` (line ~129) and note ADR 0046.

`Package.swift` does not change: `exclude: ["CompileFail"]` already covers the
new fixture. `Model`, `@Model`, the macros, `Query.swift`, `Condition.swift`
and `Model+Write.swift` do not change.

## Order of Operations

1. **`FieldUpdate.swift`.**
   ```swift
   public struct FieldUpdate<M: Model>: Sendable, CustomStringConvertible {
       package enum Kind: Sendable { case set(Primitive), unset }
       package let path: String          // dotted, from Condition<M>.path
       package let kind: Kind
       public static func set<V: Encodable>(_ keyPath: KeyPath<M, V>, to value: V) -> FieldUpdate
       public static func set<V: Encodable>(_ keyPath: KeyPath<M, V?>, to value: V?) -> FieldUpdate
       package var document: Document    // ["$set": [path: v]] or ["$unset": [path: ""]]
       public var description: String { document.debugDescription }
       package static func updateDocument(_ changes: [FieldUpdate]) -> Document
   }
   ```
   - **Path:** `Condition<M>.path(keyPath)`. This reuses the `M.fieldPath`
     resolution and its ADR 0013 §2 trap. Embedded KeyPaths come back dotted
     (`"seo.title"`).
   - **Value:** `Condition<M>.bson(value, at: path)`, encoded at
     construction. Both overloads funnel into one private helper,
     `make(path:value:)`:
     - If the encoded primitive `is Null`, the kind is `.unset`. Otherwise
       it is `.set(primitive)`.
     - The optional overload does `guard let value else { unset }` first,
       then encodes the unwrapped value.
     - So even a generic call that lands on the non-optional overload with
       `V == T?` unsets rather than writing `null`. This matches ADR 0013:
       an absent optional is a missing key.
   - **`updateDocument(_:)`:**
     1. Walk the changes in order.
     2. For each one, `precondition(path != "_id", …)` with a message naming
        `M` and saying `_id` cannot be changed (ADR 0046 §2). Comparing the
        resolved path, not the KeyPath, is deliberate. It is what
        `Query+FirstOrInsert.swift` notes: nothing resolves a KeyPath
        through the `Model.id` requirement, but `\.id` on a concrete
        `@Model` resolves to `"_id"`.
     3. For every earlier path `q`, check that `p` and `q` do not overlap:
        `p == q || p.hasPrefix(q + ".") || q.hasPrefix(p + ".")`. The
        `precondition` message names `M` and both paths, for example
        ``"Post: updateAll changes `seo` and `seo.title` in one call; Mongo refuses overlapping paths (ADR 0046)"``.
        The `+ "."` keeps `seo` and `seoTitle` from conflicting.
     4. Collect `.set` entries into a `$set` sub-document and `.unset`
        entries into `$unset` (value `""`). Omit an empty operator.
        Precondition (debug-friendly) that the result is non-empty. The
        signature already guarantees at least one change.

   *Verify:* `swift build`.

2. **`UpdateAllFailed.swift`.** Model it on `UpdateFailed.swift`:
   - Fields: `public let query: Query<M>`, `public let code: Int`,
     `public let message: String`.
   - `package init(query:code:message:)`.
   - `description`: ``"updateAll on \(M.self) failed for \(query): \(message) (code \(code))"``.
   - The doc comment covers four points:
     - The Rails analogue is `ActiveRecord::RecordNotUnique` and friends
       from `update_all`.
     - Every refusal arrives here, including 11000 on a declared
       single-field unique index. It is not `ValidationFailed`, because no
       validation ran.
     - The message is prefixed on updates, so search it, never anchor it.
     - `updateMany` is not atomic across documents: documents before the
       failing one may already be updated.

   *Verify:* `swift build`.

3. **`Query+Update.swift`.**
   - The internal helper
     `func preconditionNoSkipOrLimit(_ terminal: StaticString/String)`
     checks `skipCount == nil && limitCount == nil`. The message names `M`
     and the terminal and says to remove `skip`/`limit` (ADR 0046). Any
     non-nil value traps, `skip(0)` included. That is the ADR's rule: "a
     query carrying skip or limit".
   - `@discardableResult public func updateAll(_ first: FieldUpdate<M>, _ rest: FieldUpdate<M>..., on db: Database) async throws -> Int`
     runs in this order:
     1. `preconditionNoSkipOrLimit("updateAll")`.
     2. `let update = FieldUpdate<M>.updateDocument([first] + rest)`. The
        traps fire before the blank-search short circuit, so a programmer
        error fails on its first run whatever the search is.
     3. `guard !isKnownEmpty else { return 0 }`. Nothing is sent.
     4. `let reply = try await db.mongo[M.collection].updateMany(where: filter, to: update)`.
        The sort is ignored: only `filter` is sent.
     5. `if let refusal = reply.writeErrors?.first { throw UpdateAllFailed(query: self, code: refusal.code, message: refusal.message) }`.
     6. `return reply.updatableCount`.
   - The `///` doc comment must state:
     - The Rails analogue: `update_all`.
     - The return value is the **matched** count, so a document already
       holding the value counts.
     - **Validations, hooks and timestamps are all skipped**, and
       `updatedAt` is not stamped. The remedy is `.set(\.updatedAt, to: now)`.
     - The sort is ignored, and skip/limit trap.
     - `nil` unsets.
     - A blank text search returns 0 and sends nothing.
     - The throws are as in step 2.
     - Include the claim example from the ADR (`if claimed == 1`).

   *Verify:* `swift build`, then the `FieldUpdateTests` from step 6.

4. **`Query+Batches.swift`.**
   ```swift
   extension Query {
       public func batches(of size: Int, on db: Database) -> ModelBatches<M>
       public func each(batchSize: Int = 1000, on db: Database) -> ModelEach<M>
   }
   public struct ModelBatches<M: Model>: AsyncSequence, Sendable {
       public typealias Element = [M]
       public typealias Failure = any Error
       public func makeAsyncIterator() -> AsyncIterator
       public struct AsyncIterator: AsyncIteratorProtocol, Sendable {
           public mutating func next() async throws -> [M]?
       }
   }
   public struct ModelEach<M: Model>: AsyncSequence, Sendable {
       public typealias Element = M
       public typealias Failure = any Error
       public func makeAsyncIterator() -> AsyncIterator
       public struct AsyncIterator: AsyncIteratorProtocol, Sendable {
           public mutating func next() async throws -> M?
       }
   }
   ```
   - **`batches(of:on:)`:** `precondition(size > 0, …)` naming `M`, then
     `preconditionNoSkipOrLimit("batches")`. Both trap at the call, not on
     first iteration. Then it returns the value. Stored properties (`query`,
     `size`, `db`) are `let` and non-public. Nothing is sent until
     `next()`.
   - **`each(batchSize:on:)`:** `ModelEach(batches: batches(of: batchSize, on: db))`.
     It is a flattening, not a second walk, and it inherits the
     preconditions.
   - **`ModelBatches.AsyncIterator` state:** `query`, `db`, `size`,
     `lastID: ObjectID?` and `finished: Bool`.
   - **`next()`:**
     1. `if finished { return nil }`.
     2. `try Task.checkCancellation()`.
     3. Build the page query:
        - `var page = query`.
        - `page.sortDocument = ["_id": Int32(1)]` replaces the query's own
          sort.
        - `page.limitCount = size`.
        - `if let lastID { page.conditions.append(["_id": ["$gt": lastID] as Document]) }`.
          Appending to `conditions` makes `Query.filter` wrap everything in
          `$and`, so a condition that is itself on `_id` (`\.id == x`,
          `.in(\.id, ids)`) is never overwritten. A `$text` search stays a
          top-level key beside the `$and`, which Mongo accepts with an
          `_id` sort.
     4. `let batch = try await page.all(on: db)`. `all` already returns
        `[]` without a round trip for a blank text search.
     5. `if batch.count < size { finished = true }`. A short batch ends the
        walk without another query.
     6. `guard let last = batch.last else { return nil }`. An empty batch is
        never yielded.
     7. `lastID = last.id`, then `return batch`.
   - **`ModelEach.AsyncIterator`:** holds a `ModelBatches<M>.AsyncIterator`,
     `pending: [M]` and `index: Int`. `next()` refills from the batch
     iterator while `index == pending.count`, returns `nil` when the batches
     end, and otherwise returns `pending[index]` and advances.
   - **Doc comments** (on `batches`, with `each` pointing to it):
     - The Rails analogues are `in_batches(of:)`, which here yields loaded
       arrays, and `find_each(batch_size:)` with a default of 1000.
     - The order is always `_id` ascending, and the query's sort is
       replaced.
     - skip/limit and `size <= 0` trap.
     - One fresh `find` per batch, with no server cursor held between
       batches. Give the reason (cursor idle timeout → duplicate mail on
       retry).
     - Termination rules. An empty result yields nothing and does not
       throw.
     - A blank text search sends nothing.
     - Cancellation is checked before each batch's query.
     - **Mid-walk changes:**
       - An inserted document is yielded only if its `_id` sorts after the
         last yielded one. A fresh `ObjectID` from a later second always
         does. One from the same second may sort either side, because its
         low bytes are random.
       - A deleted, unreached document is not yielded.
       - A document changed so it no longer matches is not yielded, if it
         is unreached.
       - No document is ever yielded twice, so updating the yielded batch
         while walking (the digest job) is safe.

   *Verify:* `swift build` with warnings as errors (the root package
   enforces them). Then run `swift test --filter DriverBoundaryTests` and
   `swift test --filter PublicTypeNameTests`; both must pass unchanged.

5. **CompileFail fixture and test.**
   - Copy `validation-wrong-root-keypath.swift`'s header and hand-written
     `Post: Model`, with fields `id` and `title`.
   - Add a function body with two calls on separate lines:
     1. A valid call that stays in the control:
        `try await Post.where(\.title == "a").updateAll(.set(\.title, to: "b"), on: db)`.
     2. The negative: `try await Post.where(\.title == "a").updateAll(on: db)  // COMPILE-FAIL`.

     The harness removes the marked line for the control, which must
     typecheck warning-free. The discarded `Int` is fine because of
     `@discardableResult`.
   - In `CompileFailTests`, add `updateAllWithoutChangesDoesNotCompile`
     calling `expectCompileFailure(fixture: "update-all-without-changes.swift", naming: ["missing argument for parameter #1"])`.
     Re-probe the exact wording against the real module first. The stub
     wording is above.

   *Verify:* `swift test --filter CompileFailTests`.

6. **`FieldUpdateTests.swift`** (no Mongo). See Test Strategy. *Verify:*
   `swift test --filter FieldUpdateTests`.

7. **`UpdateAllIntegrationTests.swift`** and **`BatchesIntegrationTests.swift`**,
   then the `TextSearchIntegrationTests` extension. See Test Strategy.
   - Run them against a real mongod. No mongod listens on localhost in
     agent sessions, so start a throwaway one:
     `docker run -d --rm --name cumulus-295 -p 127.0.0.1:27295:27017 mongo:8`,
     then
     `CUMULUS_TEST_MONGO_URL=mongodb://127.0.0.1:27295/cumulus_test swift test --filter 'UpdateAllIntegrationTests|BatchesIntegrationTests|TextSearchIntegrationTests'`,
     then `docker rm -f cumulus-295`.
   - Also run once with no mongod to see the suites skip cleanly.

8. **Docs.**
   - Add a SKILL.md bullet after the "Writes (ADR 0026)" bullet:
     - `Query.updateAll(.set(\.x, to: v), …, on:)` returns the matched
       count, which makes it the claim idiom (`== 1`).
     - It skips validations, hooks and timestamps. `nil` unsets, and
       skip/limit trap.
     - `batches(of:on:)` and `each(on:)` walk by `_id` ascending.
     - Use them in jobs instead of `all(on:)` over an audience.
     - Change the "There are no after-save hooks" bullet's parenthetical to
       name `updateAll`, keeping the bullet otherwise unchanged.
   - Tick `#295` in `docs/issues/m3/README.md`:
     `- [x] #295 — ODM: conditional atomic updates and batches — `/design-api` (ADR 0046, 2026-12-09)`.

9. **Gate.** Run `swift format --in-place --recursive Sources Tests`, then
   `bin/check` with Mongo reachable (step 7's container), and state the
   result in the PR body. The CLI generator is untouched, so
   `CUMULUS_GENERATOR_BUILD=1` is not needed.
   - Optional Linux proof: build the test tree in `swift:6.2-noble` (native
     filesystem, with a timeout). The new code is plain Swift plus one
     AsyncSequence shape already probed on 6.2.
   - Commit message: imperative subject; the body names M3 and ADR 0046.

## Test Strategy

Swift Testing throughout. The Mongo suites copy `WriteIntegrationTests`'
shape:
- `@Suite(..., .serialized, .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() })`.
- A private `with…(_ body: (Database) async throws -> Void)` helper:
  `withApp`, then `app.cumulus.database.connect(to: TestDatabase.url)`,
  dropping the suite's collections before, after and on error.
- Each suite is the **sole writer** of its own collection names
  (`update_all_probe`, `batches_probe`). Neither name exists in Tests today.
- Trailing closures containing `#expect(try await …)` spell
  `{ db async throws in`.

**`FieldUpdateTests`** (`@Suite("FieldUpdate")`, no Mongo). Use a private
`@Model("field_update_shape")` with an `@Embedded` `seo`, an optional `note`
and a non-optional `title`. Compare `Document` values, not strings:
- `.set(\.title, to: "a").document == ["$set": ["title": "a"]]`.
- `.set(\.note, to: nil).document == ["$unset": ["note": ""]]`, and the same
  through an optional variable holding `nil`.
- `.set(\.note, to: "x")` is a `$set` of `"x"`, not wrapped.
- `.set(\.seo.title, to: "t")` uses the path `"seo.title"`.
- `updateDocument([set title, unset note, set seo.title])` merges into one
  `$set` with two keys plus one `$unset`, and with no `$unset` key when
  nothing unsets.
- Two sibling embedded leaves (`seo.title` and `seo.description`) in one
  `updateDocument` call do not trap. This is a positive control for the
  prefix rule: siblings share the `seo.` prefix but neither is a prefix of
  the other plus `.`.
- `description` equals `document.debugDescription`.

The `_id`, repeated-path, skip/limit and `size <= 0` traps are
preconditions. ADR 0046 says they are documented, not tested, as ADR 0021's
traps are.

**`UpdateAllIntegrationTests`** (`@Suite("updateAll integration")`). Fixture:
`@Model("update_all_probe") private struct Probe: Equatable { id; slug: String; group: String; note: String?; claimedAt: Date?; seo: SEO; createdAt: Date; updatedAt: Date }`
with `Index(\.slug, unique: true)`, prepared through
`IndexPreparer.prepare(models:on:options:)`. Insert documents with
`insert(on:)` or `Probe.insert(_:on:)`, which write verbatim with no
stamping. Use whole-second dates (`given`, `t1`, `t2`) as `WriteIntegrationTests`
does.
- **`conditionalUpdateClaimsOnce`:** 20 rounds. Each round inserts one
  document with `claimedAt == nil`. A `withThrowingTaskGroup` runs two
  children, each doing
  `Probe.where(\.id == doc.id, \.claimedAt == nil).updateAll(.set(\.claimedAt, to: t1), on: db)`.
  Expect the collected results to be `[0, 1]` (sorted ints) and the reload's
  `claimedAt == t1`. This meets acceptance criterion 2.
- **`settingNilUnsetsTheField`** (names the behaviour: **unset**). This
  meets criterion 3.
  1. Insert with `note: "x"`, then call `.set(\.note, to: nil)`. It returns 1.
  2. Read the raw document with `db.mongo[Probe.collection].findOne(["_id": id])`.
     It has **no `note` key** (`!keys.contains("note")`): unset, not `null`.
  3. `Probe.where(\.note == nil).count == 1`.
  4. The reload equals the value with `note = nil`. Its stored shape is
     the same as `save` writes.
  5. Then `.set(\.note, to: "y")` stores `"y"`. This is the optional
     overload with a value.
- **`bulkUpdateTouchesOnlyMatches`** meets criterion 4.
  - Insert 5 documents in group `"a"` and 3 in group `"b"`. One `"a"`
    document already holds `note: "done"` and `seo.title: "T"`.
  - Call
    `Probe.where(\.group == "a").sort(\.slug, .descending).updateAll(.set(\.note, to: "done"), .set(\.seo.title, to: "T"), on: db)`.
  - It returns **5**. This pins the matched count rather than `nModified`,
    which would be 4. The sort is accepted and ignored.
  - Reloads: every `"a"` document has the new note and `seo.title`. Every
    `"b"` document is `==` its inserted value.
  - This also proves multi-field and embedded dotted paths.
- **`updateAllLeavesUpdatedAtAlone`** pins the timestamp behaviour for
  criterion 5.
  - Insert with `createdAt == updatedAt == given`. Call
    `updateAll(.set(\.group, to: "z"), on: db.withClock { t2 })`. The
    reload has `updatedAt == given` and `createdAt == given`.
  - Then `.set(\.updatedAt, to: t2)` gives `updatedAt == t2`, the
    documented remedy.
- **`refusedUpdateThrowsUpdateAllFailed`** (an addition: it proves the
  `writeErrors`-before-count order and the error's fields).
  - Insert two documents with slugs `"a"` and `"b"`. Call
    `Probe.where(.in(\.slug, ["a", "b"])).updateAll(.set(\.slug, to: "same"), on: db)`.
  - It throws `UpdateAllFailed<Probe>` with `code == 11000` and
    `message.contains("E11000")`.
  - The error's `query.description` contains `slug`.
  - Exactly one document now has slug `"same"`. This pins the "not atomic
    across documents" sentence.
  - It is not a `ValidationFailed`, even though `slug` has a declared
    unique index.

**`BatchesIntegrationTests`** (`@Suite("Batches integration")`). Fixture:
`@Model("batches_probe") private struct Item: Equatable { id: ObjectID; position: Int; kept: Bool }`.
**Expected `_id` order is computed by sorting on `.hexString`, never with
ObjectID `<`. BSON's `<` is broken for same-second ids.**
- **`batchesCoverEveryDocument`** meets criterion 6.
  - Insert 1,250 items with `Item.insert(_:on:)`, which is one
    `insertMany`.
  - `for try await batch in Item.where().batches(of: 500, on: db)`, or
    `Query<Item>()`: collect the sizes and expect `[500, 500, 250]`.
  - The flattened ids have count 1,250, a `Set` of them has count 1,250,
    and they equal the inserted id set.
  - Also `Query<Item>().each(batchSize: 500, on: db)` yields 1,250
    distinct ids.
- **`batchesHonourConditionsInIDOrder`** meets criterion 7.
  - Insert 8 items with positions 0 to 7, `kept = position.isMultiple(of: 2)`.
  - `Item.where(\.kept == true).sort(\.position, .descending).batches(of: 2, on: db)`
    gives sizes `[2, 2]`. There is no third, empty batch, so an exact
    multiple ends after one empty query.
  - The flattened ids equal the kept ids sorted by `hexString`. That
    proves `_id` ascending and that the query's sort is replaced.
  - `each(batchSize: 3)` yields the same sequence.
- **`batchesSeeAnInsertPastTheCursor`** meets the rest of criterion 7.
  - Seed 4 kept items with fixed old ids:
    `ObjectID("650000000000000000000001")!` through `…04`, all in 2023.
  - Make the iterator by hand
    (`var it = Item.where(\.kept == true).batches(of: 2, on: db).makeAsyncIterator()`).
    The first `next()` returns `…01` and `…02`.
  - Then:
    1. Insert a kept item with a fresh `ObjectID()`. It is from the
       current second, so it sorts after every 2023 id: past the cursor.
    2. Insert a kept item with `ObjectID("640000000000000000000001")!`,
       which is before the cursor.
    3. Delete `…04`, which is unreached.
  - Drain the rest. The yielded ids are exactly `…03` followed by the fresh
    id. The before-cursor insert and the deleted document are absent, and
    no id appears twice.
  - This is deterministic: it does not depend on two `ObjectID()` calls
    landing in different seconds.
- **`emptyResultYieldsNoBatches`** meets criterion 8.
  - On an empty collection, `batches(of: 500)` runs its loop body zero
    times and does not throw. `each()` is the same.
  - With documents present but none matching (`\.kept == true` when all
    are `false`), the result is also no batches.
- **`cancellingStopsTheWalkBeforeTheNextBatch`** (an addition backing the
  ADR's cancellation claim).
  - Insert 5 items. In a `Task`, iterate `batches(of: 2)`. After the first
    batch, call `withUnsafeCurrentTask { $0?.cancel() }` and continue.
  - Expect `CancellationError` to be thrown from the loop, and exactly one
    batch to have been seen.

**`TextSearchIntegrationTests.blankSearchIssuesNoCommand`** (existing case,
extended, not changed). Inside the closed-handle loop, for each blank
string:
- `#expect(try await query.updateAll(.set(\.title, to: "x"), on: db) == 0)`.
  `query` carries a sort, which `updateAll` accepts.
- A `batches(of: 2, on: db)` loop yields nothing.
- An `each(on: db)` loop yields nothing.

The closed handle throws on any command, and the case's positive control
already proves that. A clean return therefore proves nothing was sent. The
existing expectations stay as they are, so this is additive, not a
regression.

**Unchanged and must stay green:**
- `DriverBoundaryTests`: no allowlist edit.
- `PublicTypeNameTests`: it picks up the four new names automatically and
  probes them against Foundation, Vapor and MongoKitten. Grep shows none
  clash.
- Every existing Mongo suite.

No goldens are involved.

## Non-Goals

- No `$inc`/`$push`/`.increment`. Leave the `package` `Kind` enum with two
  cases; M4 adds more.
- No bulk delete (`deleteAll`), no transactions, no `findOneAndUpdate` on
  `Query`. `JobStore.claim(at:)` in CumulusQueue stays exactly as it is
  (ADR 0046 §4).
- No `(matched:, modified:)` return, and no `nModified` anywhere.
- No static shortcuts on `Model` (`Post.updateAll(…)`, `Post.batches(…)`,
  `Post.each(…)`). The ADR puts them on `Query` only; `Query<M>()` or a
  scope is the entry point. Do not edit `Model+Query.swift`.
- No mapping of 11000 to `ValidationFailed` in `updateAll`. The ADR forbids
  it.
- No tests of the preconditions: no exit tests for the `_id`,
  repeated-path, skip/limit or size traps.
- No server-cursor `batchSize` variant, no `in_batches` relation-per-batch,
  no `start:`/`finish:`/`order:` options.
- Do not change the shared `Condition.bson` trap text (it says "the query
  value") to suit `FieldUpdate`. That would edit an existing message for no
  pull. Any rewording is a follow-up.
- Do not edit ADR 0046 to correct the same-second ObjectID nuance. Accepted
  ADRs are not edited (docs/adr/README.md). The doc comment carries the
  precise rule; mention it in the PR body.
- Do not touch the Prose port. #310, #312 and #313 consume these APIs.

## Risks

- **ObjectID ordering in tests.** Both BSON facts above (random low bytes,
  broken `<`) would make naive tests flaky or wrong. Follow the
  fixed-old-id and `hexString`-sort recipes exactly.
- **Concurrency test strength.** Two `updateAll`s in a task group may
  serialize on a fast local server, so the test proves the contract (one 1,
  one 0) more than it provokes a race. That is still the acceptance
  criterion. The 20 rounds raise the chance of real overlap. Do not add
  sleeps.
- **`FieldUpdate.set` overload picks** were probed on a stub generic struct,
  not on the real `Model`-constrained type. The integration tests exercise
  every pick: optional with nil, optional with a value, an optional `Date`,
  and non-optional. A compile failure there is the signal.
- **`$text` plus `_id` keyset.** Not exercised beyond the blank path. Mongo
  accepts `$text` with a non-score sort, and the keyset condition sits in
  `$and` beside the top-level `$text`. If a reviewer asks, add a one-line
  non-blank `text("swift").batches(of: 1)` expectation in
  `TextSearchIntegrationTests`.
- **1,250-document insert.** It is one `insertMany` of small documents, far
  below the 16 MB and 100k-op limits. Inserting them one by one would make
  the suite slow.
- **Shared-machine Mongo.** Use a unique container name and port, and always
  `docker rm -f` it.

## Complexity Assessment

medium. The design is settled. The code is four small files on existing
seams (`Condition.path`/`bson`, `Query.filter`/`all`, `updateMany`) with no
macro, `Model` or driver-boundary change. The real difficulty is
deterministic Mongo tests, given ObjectID's random tail and BSON's broken
`<`, and that is already worked out above.
