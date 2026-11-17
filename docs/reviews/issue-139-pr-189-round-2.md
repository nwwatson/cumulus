# Review: PR #189 for issue #139, round 2 (commit db064bd)

**No blocking findings.** All three items from round 1 are resolved, and
db064bd introduced no new inaccuracy. There is one new non-blocking item:
ADR 0023 still hands its naming rule to #121, which is closed. That sentence
predates db064bd, and round 1 missed it.

Later commit: 5be4e4b merges `master` (PR #188) into the branch. The only
conflict was the M1 follow-ups list, which now keeps both #190 and #191.
`bin/check` passed on the merged tree. That merge commit was not part of
this review.

## Acceptance Criteria

- [x] **An ADR that amends ADR 0013 §3 records the decision; `/design-api` runs before any code.** Met.
  - `docs/adr/0023-query-type-names-avoid-foundation.md:3` reads "amends 0013 §3 (does not supersede it)", which matches the criterion exactly.
  - It chooses option 1 (`:54-61`), gives the Rails analogue (`:77-87`) and lists the rejected options (`:103-118`).
  - As in round 1, git history can't show that the ADR came before the code, because both are in 9303dcb.
- [~] **If renaming: the types, `///` docs, tests and ADR 0013's spellings are updated, and the `CumulusData.` workarounds are removed.** Met, with the same accepted deviation as round 1.
  - **ADR 0013's spellings: not met as written, and the verdict is unchanged.** ADR 0013 is not edited; ADR 0023's substitution table (`:89-101`) carries the new spellings instead.
    - This is accepted. `docs/adr/README.md:3-4` forbids editing accepted ADRs, and ADR 0013 itself uses the same table form (`:360`).
    - State the deviation in the closing comment on #139.
  - **Types and docs:** unchanged since round 1, at `Sources/CumulusData/Condition.swift:15` and `Sources/CumulusData/Query.swift:159`.
  - **Workarounds:** none left. No `CumulusData.`-qualified query type appears anywhere in `Sources` or `Tests`.
  - **Leftover old names:** none. The grep finds only:
    - the two "not named X" doc lines;
    - the fixture's header and last line;
    - historical issue drafts.
- [x] **A `swiftc -typecheck` fixture in the `CompileFailTests` harness pins the outcome.** Met.
  - The fixture imports `CumulusData`, `Foundation` and `Vapor` (`:9-11`) and writes both new names in signatures (`:24`, `:29`, `:33`).
  - `expectCompiles` checks it (`Tests/CumulusDataTests/CompileFailTests.swift:69`, `:198`).
  - db064bd changes no Swift file, so round 1's mutant probes still apply.
  - Re-run: `swift test --filter 'CompileFailTests|ConditionTrapTests|ConditionDocumentTests|QueryCompositionTests'` passed, 35 tests in 4 suites.

## Blocking

None.

## Non-blocking (Should Fix)

1. **ADR 0023 says #121 inherits the naming rule, but #121 is closed** (`docs/adr/0023-query-type-names-avoid-foundation.md:137-138`).
   - #121 closed on 2026-10-27, three weeks before the ADR's date. This is the same fault as round 1's #109 item.
   - Nothing is lost in practice: `prose-swift/app` writes none of `Predicate`, `SortOrder`, `Condition<` or `SortDirection`.
   - Suggested fix: drop #121, so the sentence reads "#190 (the public-type-name audit) inherits the naming rule in Decision 4 and takes the `FieldPath`/MongoKitten clash observation."
   - The ADR can't be edited after merge, so this has to be fixed first.

## Nits

- **Substitution table** (`:97-101`): the `SortOrder` row sits under the "ADR 0013" column heading, but the row itself says "#104, not ADR 0013". That is clear enough; no change is needed.

## Round 1 items

1. **`SortOrder` attribution: resolved.**
   - ADR 0023 `:5-6` now credits `Predicate<M>` to ADR 0013 and `SortOrder` to #104's implementation. Both are true:
     - `docs/adr/0013-odm-surface.md:214` writes `Predicate<M>`, and that file never mentions `SortOrder`.
     - `git log -S'enum SortOrder'` finds d855f72, the commit PR #138 merged for #104.
   - The status line and the table lead-in no longer cite §4.
2. **Audit handed to the closed #109: resolved.**
   - Decision 4 (`:69`) and Consequences (`:137-139`) now name #190, and #109 is gone from the ADR.
   - #190 is open. Its three acceptance criteria cover what the ADR hands it:
     - auditing the public type names in CumulusData, CumulusCore and CumulusView against Foundation and Vapor;
     - a test that makes `bin/check` fail on a new clash;
     - deciding the `FieldPath`/MongoKitten clash.
   - #190 is listed unticked in `docs/issues/m1/README.md`.
   - #190 has no GitHub milestone set; its body says M1.
3. **"Every Prose model file" nit: resolved.**
   - ADR 0023 `:12-13` now says "every Prose model declaration file".
   - The six declaration files in `prose-swift/app/models` each write `import Foundation`; the extension files and `Current.swift` do not.

## Other ADR 0023 statements checked against the sources, all true

- The #104 harness: `CompileFailTests.swift` was added in d855f72.
- The cited lines in earlier ADRs (ADR 0015:21, ADR 0016:114, ADR 0021:13) each write `Predicate`.
- `prose-swift/app/models/Post+Discoverable.swift:52` and `:60` exist, as cited.
- `prose-swift/app/filters/` exists.
- There were four workarounds on master, as stated.
