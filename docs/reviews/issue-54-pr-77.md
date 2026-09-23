# Review: PR #77 — cumulus new: typed errors for bad --path and file destinations (issue #54)

Branch `issue-54-cumulus-new-typed-errors` against `master`, reviewed at
`1a99ccd` (one commit on `0c027d1`).

## Verdict

**Approve.** Both typed-error paths work end to end through the real CLI,
the two-way tree test demonstrably fails when a template file is added,
and the fast tests are ungated. The one criterion not met as written is
the ADR 0006 sample-comment nit, which the plan declined on purpose under
`docs/adr/README.md`; that is the right call, and the closing comment on
#54 should say so (Should Fix, not blocking).

Probes run (all from this worktree; tree restored, `git status` clean):

- Added `Sources/cumulus/AppTemplate/app/models/ZZProbe.swift`, ran
  `swift test --filter NewCommandTests/generatesTheTree` → fails with
  `symmetric difference: ["app/models/ZZProbe.swift"]`. Removed the file.
- Built the CLI and ran: `new hello --path /nowhere/x` → `Error: no
  Cumulus checkout at /nowhere/x (Package.swift not found)`, exit 1, no
  `hello/` created; `--path Package.swift` (a file) → same error naming
  the typed path; `--path ../nope` → error echoes the relative path as
  typed; destination an existing file → `Error: <abs path> exists and is
  not a directory`, exit 1; `--path .` → generates and writes a
  `.package(name: "cumulus", path: ...)` line.

## Acceptance Criteria

- [x] `--path` at a directory without `Package.swift` fails before anything
  is generated with a typed `GeneratorError` —
  `Sources/cumulus/AppGenerator.swift:171-181` (`validate(cumulusPath:)`,
  throws `cumulusCheckoutMissing`), called from
  `Sources/cumulus/New.swift:27` ahead of `generate()`. Regular-file check
  (`!isDirectory`) rejects a `Package.swift/` directory too. CLI probe
  confirms no destination is created.
- [x] Existing regular-file destination fails with a typed `GeneratorError`
  — `AppGenerator.swift:191-193` guards `isDirectory` before
  `contentsOfDirectory`, throwing the new `destinationNotDirectory`.
  Separate case from `destinationNotEmpty`, which is correct: "not empty"
  would be false for an empty file.
- [x] `generatesTheTree` asserts equality in both directions —
  `Tests/CumulusCLITests/NewCommandTests.swift:49-56` compares
  `Set(files) == Set(generatedTree)` and prints the symmetric difference.
  Negative probe above confirms an added template file fails it; a stale
  list entry fails it symmetrically.
- [ ] Nits — **two of three met, one deliberately not met**:
  - `bin/check` header now reads "is covered by the tests in" (`bin/check:11`) — met.
  - Generated README mentions the MongoDB check
    (`Sources/cumulus/AppTemplate/README.md:11-13`); wording matches what
    `bin/setup` actually does (`mongosh` ping, warn-and-continue) — met.
  - ADR 0006 sample comment still reads `config/routes.swift`
    (`docs/adr/0006-controller-and-render-bridge.md:22`) — **not met as
    written, and correctly so.** `docs/adr/README.md:3-4` says ADRs are
    "never edited after acceptance — superseding decisions get new
    records"; CLAUDE.md says decisions in `docs/adr/` are settled. The
    #74 plan (`docs/plans/issue-74.md:63-66`) declined an ADR 0007 scrub
    on the same rule, so this is established convention, not a one-off
    dodge. The issue's nit asked for something the repo's own rules
    forbid; the codebase convention (authority 2) governs over a nit
    written without it in mind. Verdict: accepted deviation. The PR body
    records the decision; the #54 closing comment should too, so the
    unticked box has a visible reason.
- [x] Fast, ungated unit tests for both error paths —
  `NewCommandTests.swift:163-232`: `refusesAMissingCumulusCheckout`
  (nonexistent + empty dir), `acceptsACumulusCheckout`,
  `refusesACumulusCheckoutWithADirectoryManifest`,
  `refusesAFileDestination`, and `failsBeforeGeneratingOnABadPath`, which
  drives `New.run()` and asserts the destination does not exist
  afterwards — the only test that actually proves "before anything is
  generated". None carry the `CUMULUS_GENERATOR_BUILD` trait.

## Blocking

None.

## Should Fix

- **State the ADR 0006 decision on #54 when closing.** The AC box stays
  unticked as written; without a closing comment the next reader sees an
  unmet criterion and re-opens the question. The plan
  (`docs/plans/issue-54.md:52-55`) already commits to this; make sure it
  happens. The planner memory added in this PR
  (`.claude/agent-memory/issue-planner/project_adr_nits_declined.md`) is
  accurate against the code and the #74 plan and should stop the nit
  from being filed a third time.

## Nits

- `refusesAMissingCumulusCheckout` bundles two inputs (nonexistent path,
  empty directory) in one test body; the file's own
  `refusesABadName` shows the `arguments:` form, which would name each
  case in the test report.
- Validation of `--path` lives only in `New.run()`; a programmatic
  `AppGenerator(cumulusDependency: .path(...))` still writes whatever it
  is given. That matches the AC's file list (`New.swift`) and the tests
  rely on it (`.path("../cumulus")` with no checkout), so it is fine as
  is — just noting the boundary for the M1 generators, which should keep
  path validation in the command layer for the same reason.
