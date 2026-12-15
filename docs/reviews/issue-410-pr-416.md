# Review — #410, PR #416

Reviewer: issue-reviewer agent. It ran `swift test --filter WriteIntegrationTests` against `mongodb://localhost:27020/cumulus_test`: 16 tests passed.

## Acceptance Criteria
- [x] **The ADR settles the spelling, and existing `delete(on:)` call sites keep compiling without warnings.** Met, as accepted ADR 0067 reads the criterion.
  - `@discardableResult ... -> Bool` is at `Sources/CumulusData/Model+Write.swift:224-233`.
  - The only `try?` sites in `Sources/` and `Tests/` are `Tests/CumulusFixturesTests/ReminderFormRequestTests.swift:40-41`, and both are now `_ =`.
  - Generator templates and scaffold goldens are plain `try await` statements and did not move.
  - prose-swift has one `try?` site, `app/models/Subscriber+Authentication.swift:108`. It is left to #400 by decision.
- [x] **Against real Mongo, the first delete reports a removal; the second reports none and doesn't throw.** `WriteIntegrationTests.swift:200` and `:206-218`.
  - A stored document returns `true`, then `false`.
  - A never-created document returns `false` both times.
  - Both tests fail if the return is forced to `true` or to `false`.
- [x] **Of two concurrent deletes, exactly one reports a removal.** `WriteIntegrationTests.swift:221-241` runs 16 tasks on each of 8 documents. Met, with the caveat in Should Fix 1.
- [x] **ADR 0026's delete section and the doc comment are updated.** ADR 0026 has the status line and a §1 sub-bullet; the doc comment is at `Model+Write.swift:201-223`.

## Blocking
None.

## Should Fix
1. **The concurrent test is not a server-side race** (`WriteIntegrationTests.swift:221-241`).
   - All 16 tasks share one `Database`, so MongoKitten sends them down one pooled connection, which mongod serves in order.
   - The race the ADR is about can't happen in this test, so it can't fail for it.
   - The guarantee itself holds. A scratch probe with 8 separate connections, one delete on each, over 200 documents saw exactly one `true` every time.
   - Fix: open a few `TestDatabase.connect(to: TestDatabase.url)` databases in the test, spread the deletes across them, and close them afterwards.
2. **The deferred prose-swift `_ =` is not recorded on #400.** Add a line or comment there, since prose-swift doesn't treat warnings as errors and nothing will force the fix.

## Nits
- `.claude/skills/cumulus-conventions/SKILL.md:414`: the added line is not re-wrapped.
- `docs/issues/m4/README.md:167`: #400's dependency line omits #410.
