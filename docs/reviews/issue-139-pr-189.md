# Review: PR #189 for issue #139 (commit 9303dcb)

**No blocking findings.** The PR can merge as it stands. Two non-blocking
items are worth fixing before merge, because ADR 0023 can't be edited
afterwards.

## Acceptance Criteria

- [x] **An ADR records the chosen option and amends ADR 0013 §3; `/design-api` runs before any code.** Met.
  - `docs/adr/0023-query-type-names-avoid-foundation.md` chooses option 1. Its status line says "amends 0013 §3 and §4", and it gives the Rails analogue and the rejected options.
  - Git history can't show which came first, because the ADR and the code are in one commit. The plan (`docs/plans/issue-139.md`, "Understanding") treats the ADR as already accepted input.
- [~] **If renaming: the types, `///` docs, tests and ADR 0013's spellings are updated, and the `CumulusData.` workarounds are removed.** Met, with one accepted deviation: ADR 0013's spellings are not updated as written.
  - **ADR 0013's spellings:** the substitution table meets the criterion's intent. `docs/adr/README.md:3-4` forbids editing accepted ADRs, so ADR 0023:89-101 carries the table instead. That is the house form: ADR 0013:360 does the same for ADRs 0006, 0010 and 0012. The line numbers it cites are correct (ADR 0015:21, 0016:114, 0021:13). The deviation should be stated when #139 closes.
  - **Types and docs:** the types are renamed at `Sources/CumulusData/Condition.swift:22` and `Sources/CumulusData/Query.swift:160`. Each has a Rails analogue and a note on why the name was chosen.
  - **Workarounds:** all four `CumulusData.Predicate<Article>` spellings are gone from `Tests/CumulusDataTests/QueryTests.swift`.
  - **Leftover spellings:** none. Outside `docs/plans`, `docs/reviews`, `docs/adr` and agent memory, `git grep -nE 'Predicate|SortOrder'` finds only these intended spellings:
    - the two "not named X" doc lines;
    - the fixture's deliberate last line and its header comment;
    - historical issue drafts and the #139 checklist title.
  - Nothing remains in the `cumulus new` templates, `.claude/skills` or `prose-swift`. The lowercase word "predicate" is also gone from `Sources/CumulusData` and `Tests/CumulusDataTests`.
- [x] **A `swiftc -typecheck` fixture in the `CompileFailTests` harness pins the outcome.** Met.
  - The fixture is `Tests/CumulusDataTests/CompileFail/query-type-names-beside-vapor.swift`, checked by `expectCompiles` at `Tests/CumulusDataTests/CompileFailTests.swift:198`.
  - The test can't pass trivially. Scratch copies were typechecked with the harness's own arguments plus `-warnings-as-errors`:

| Probe | Result |
|---|---|
| Fixture as written | exit 0 |
| `import Vapor` removed | fails: `cannot find type 'Request' in scope` |
| Old names in the signatures | fails: `cannot convert value of type 'Predicate<Post>' to expected argument type 'Condition<Post>'`; `type 'SortOrder' has no member 'descending'` |
| A second module declaring `SortOrder` | last line fails: `'SortOrder' is ambiguous for type lookup in this context` |
| A second module declaring `Predicate<M>` | last line fails: `'Predicate' is ambiguous for type lookup in this context` |

  - The last two rows use stand-in modules, not a rebuilt CumulusData with an alias added back. The implementer's direct test of that case, described in the PR body, covers it.
  - A missing module or a moved `.build` layout makes the test fail, not pass. The suite ran rather than skipping.

## Blocking

None.

## Non-blocking (Should Fix)

1. **ADR 0023 says ADR 0013 named `SortOrder`, but ADR 0013 never uses that name** (`docs/adr/0023-query-type-names-avoid-foundation.md:5-6` and `:101`).
   - `grep -n SortOrder docs/adr/0013-odm-surface.md` finds nothing. ADR 0013 only writes `sort(_:_:)` and `.descending` (lines 57, 239). The name came from #104's implementation.
   - A reader who follows the table row to ADR 0013 §4 finds nothing to substitute.
   - Suggested rewording: "ADR 0013 named `Predicate<M>`; #104 named the direction enum `SortOrder`".
2. **ADR 0023 hands two items to #109, but #109 doesn't list them** (Decision 4 at `:65-69` and Consequences at `:137`).
   - `gh issue view 109` doesn't mention ADR 0023, the Foundation/Vapor naming rule, or the `FieldPath`/MongoKitten clash.
   - Add acceptance-criteria boxes to #109 for both. If a new issue is filed instead, it needs a box in `docs/issues/m1/README.md`.

## Nits

- **Which Prose files import Foundation** (`docs/adr/0023-query-type-names-avoid-foundation.md:12-13`): "every Prose model file already writes `import Foundation`" is true of the six files that declare models, not of the six extension files. `Post+Discoverable.swift`, which the ADR's example is modelled on, imports only `CumulusData`. "Every Prose model declaration file" would be exact.
- **Lowercase "predicates" in earlier ADRs:** the substitution table also covers ADR 0016:102 and ADR 0013:384 under "the same substitutions apply". No change needed.

## Conventions

- **Testing:** Swift Testing throughout.
- **Formatting:** `swift format lint --strict` is clean.
- **Warnings:** the fixture is typechecked with `-warnings-as-errors`.
- **Package manifest:** the fixture is excluded from the test target (`Package.swift:175`).
- **Milestone checklist:** ticked at `docs/issues/m1/README.md:128`.
- **Targeted re-run:** `swift test --filter 'CompileFailTests|ConditionTrapTests|ConditionDocumentTests|QueryCompositionTests'` passed, 35 tests in 4 suites.
