# Review: PR #328 (issue #295): `Query.updateAll`, `batches(of:)`, `each(batchSize:)`

Reviewed commit `5825d13` on `issue-295-odm-update-all-and-batches` against
`origin/master` `aa9925f` (merge base = master tip).

Verification run by the reviewer:
- `swift build --build-tests`, then `swift test --skip-build --filter
  'UpdateAllIntegrationTests|BatchesIntegrationTests|FieldUpdateTests|updateAllWithoutChanges|TextSearchIntegrationTests'`
  three times against the local mongod. All three runs passed: 29 tests in 5 suites, 0 skipped.
  Every gated case shows `✔` by name, so none of them skipped. That covers
  `conditionalUpdateClaimsOnce`, `batchesCoverEveryDocument`,
  `batchesSeeAnInsertPastTheCursor`, the cancellation case and the
  compile-fail fixture.
- I checked the driver facts the code relies on against the vendored
  sources:
  - `UpdateReply.updatableCount` is Mongo's `n`, not `nModified`
    (`MongoKittenCore/Commands/Update.swift:50`).
  - BSON's `ObjectId()` is a seconds timestamp plus 8 random bytes, and its
    `<` is broken for equal timestamps (`BSON/Types/ObjectId.swift:18-21`,
    `107-113`). Both claims in the PR body and in the planner memory hold.

## Per-criterion verdicts

| # | Acceptance criterion | Verdict | Where |
|---|---|---|---|
| 1 | ADR accepted that answers the four points | **Met** | `docs/adr/0046-query-update-all-and-batches.md`: §1 says validations, hooks and timestamps are skipped; §2 sets several fields through KeyPath-typed `FieldUpdate`; §3 uses `_id` keyset pages and describes mid-walk inserts and deletes; §4 keeps the queue claim inside CumulusQueue. Status is accepted (commit `5fc0275`). |
| 2 | A conditional update returns the matched count; concurrent claimers get 1 and 0; test `conditionalUpdateClaimsOnce` | **Met** | `Query+Update.swift:51-57` returns `n`. `UpdateAllIntegrationTests.swift:66-84` runs 20 rounds of two task-group claimers and expects `[0, 1]`. |
| 3 | `nil` unsets or nulls as ADR 0013 requires; the test name says which | **Met** (unsets) | `FieldUpdate.swift:50-63`. `settingNilUnsetsTheField` (`UpdateAllIntegrationTests.swift:87-101`) asserts the raw document has no `note` key. `FieldUpdateTests.swift:33-37` checks the `$unset` shape. |
| 4 | A bulk update over N matches changes exactly those and returns N; test `bulkUpdateTouchesOnlyMatches` | **Met** | `UpdateAllIntegrationTests.swift:105-127`. One match already holds the new values, so the test tells `n` (5) apart from `nModified` (4). The non-matching group is compared whole. |
| 5 | The doc comment states the skips, and a test pins the timestamp behaviour | **Met** | `Query+Update.swift:22-26`. `updateAllLeavesUpdatedAtAlone` (`:130-145`) injects a `withClock { t2 }` clock and asserts `updatedAt` is unchanged, then sets it explicitly. |
| 6 | 1,250 documents in batches of 500 give 500, 500, 250, with none twice or missed; test `batchesCoverEveryDocument` | **Met** | `BatchesIntegrationTests.swift:55-77` checks the sizes, the count, set equality and the exact `_id` order (sorted by hexString), and repeats the walk through `each`. |
| 7 | Batching honours conditions and a stated order; mid-walk insert behaviour is documented and tested | **Met** | The order (`_id` ascending, replacing the query's sort) is stated at `Query+Batches.swift:14-15`. `batchesHonourConditionsInIDOrder` (`:80-101`) uses a filtered query with a descending sort. Mid-walk behaviour is documented at `:30-39`, and `batchesSeeAnInsertPastTheCursor` (`:104-129`) inserts one document before the cursor and one past it, and deletes one the walk has not reached. Fixed 2023 ids make it deterministic. |
| 8 | An empty result yields no batches and no error | **Met** | `emptyResultYieldsNoBatches` (`:132-147`) covers an empty collection and a filter that matches nothing, for both `batches` and `each`. A blank text search is also covered (`TextSearchIntegrationTests.swift:265-272`). |

CLAUDE.md conventions:
- Swift 6 strict concurrency: all new types are plain `Sendable` structs, with no `@unchecked`.
- `///` docs with a Rails analogue on every public entry point.
- Typed error: `UpdateAllFailed<M>`.
- No new dependency.
- No driver type on the public surface (ADR 0015): `Kind`, `path` and `document` are `package`, and `lastID` is internal. `DriverBoundaryTests` and the auto-discovering `PublicTypeNameTests` pass.
- Tests use Swift Testing, and the Mongo suites carry `.enabled(...isReachable)`.
- The M3 checklist box is ticked.

Correctness areas I probed by reading the code:
- **Keyset termination.** A short batch sets `finished`, and so does an empty one, because `0 < size`. Because of that, an exact multiple of `size` costs one extra query and never yields an empty array. `next()` after the end returns `nil`.
- **Duplication.** The keyset uses `$gt` on the server-sorted last `_id`, and no Swift-side ObjectId comparison is involved.
- **`$and` composition.** The keyset condition is appended to `conditions`, so `filter` always puts it under `$and`. A user condition on `_id` is never overwritten, and `$text` stays a top-level sibling.
- **Overlap detection.** It uses the `"." `-suffixed prefix in both directions, so `seo.title` and `seo.description` correctly do not trap.
- **Nil encoding.** Both overloads route through `make`, and the `Null` check catches a `V == T?` that reaches the non-optional overload. An embedded value is encoded with the same `BSONEncoder` and macro-generated `encodeIfPresent` that `save` uses, so the two write the same shape.
- **Errors.** `writeErrors` is read before the count, as in `save`.

## Blocking

None.

## Non-blocking

1. **The traps that keep `updateAll` from silently becoming a mass update are not pinned, though the repo has the tool to pin them.**
   - Where: `Query+Update.swift:46` and `:62-66` (`preconditionNoSkipOrLimit`), `Query+Batches.swift:46-47`, and `FieldUpdate.swift:89-98`.
   - Failure scenario: someone removes or loosens the `preconditionNoSkipOrLimit("updateAll")` call. Then `Post.where(\.status == .draft).limit(1).updateAll(...)` updates every draft, and no test fails. The same goes for the `_id` trap, the overlap trap (in either direction) and `size > 0`.
   - ADR 0046 (consequences, lines 325-326) says these are "documented, not tested, as ADR 0021's traps are". That premise is wrong. ADR 0021's KeyPath trap is pinned by an exit test, `Tests/CumulusDataTests/ConditionTrapTests.swift:22-32` (`#expect(processExitsWith: .failure)`). `IndexTests` and `QueueRegistryTests` use the same tool.
   - Suggested: an `UpdateAllTrapTests` suite in the same shape, with no Mongo needed. It would hold `limit(1).updateAll`, `skip(0).updateAll`, `batches(of: 0)`, `.set(\.id, ...)`, and `\.seo` + `\.seo.title` in both orders.
   - Since the ADR records the decision, this is a follow-up or a deliberate decline, not a blocker. Do not edit the accepted ADR; note it in the closing comment.

2. **Two statements in the accepted ADR are contradicted by the code, and the corrections live only in the PR body.**
   - Where: ADR 0046:282-284 ("cancellation … for free") and :234-236 ("normally seen").
   - The code doc comments are correct (`Query+Batches.swift:27-34`), and the PR body explains both corrections.
   - Risk: after merge, a reader of the ADR, such as the planner for #310, #312 or #313, sees "for free" and may assume a custom loop gets cancellation without `Task.checkCancellation()`.
   - Per `docs/adr/README.md`, do not edit the ADR. Repeat the two corrections in the merge or closing comment on #295 so they outlive the PR description. Optionally add a one-line pointer in whichever ADR #310 creates.

3. **The Linux `swift:6.2-noble` build was not run** (the PR body says so).
   - Risk is low. The new code uses nothing that varies by platform, and `withUnsafeCurrentTask` and `processExitsWith` already build on Linux elsewhere.
   - CLAUDE.md asks for Linux probing only for Linux-only faults, so this is advisory.

## Nits

- `ModelBatches` and `ModelEach` (`Query+Batches.swift:64-66`, `117-119`) have no Rails-analogue line of their own. The `batches` and `each` methods carry them, so this is fine; mention it only if the docs pass is strict.
- A non-blank text search through `batches` (`$text` beside `$and` with `_id $gt`, sorted by `_id`) is not exercised against the server. Mongo allows it and the code path is the same as `all`, but one row in `TextSearchIntegrationTests` would pin it cheaply.
