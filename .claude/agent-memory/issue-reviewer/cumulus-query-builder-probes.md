---
name: cumulus-query-builder-probes
description: How PR #138 (issue #104, Query/Predicate/terminals/ModelNotFound/compile-fail harness) was verified — the shared-collection flake loop that found the one Blocking, the swiftc typecheck recipe against the built CumulusData module, the Foundation Predicate/SortOrder clash, BSON Document subscript re-append fact, detached Docker recipe
metadata:
  type: project
---

PR #138 (issue #104, 2026-09-25): r1 one Blocking (test flake); r2 clean —
fix landed in 97eb54f (`FixtureModelTests` deletes by `_id` after the
assertions), verified 12/12 filtered + 3/3 full unfiltered runs with the
Mongo suites executing.

**Why:** the ODM query surface is now the base for #106/#108/#121/#124, and
the review recipes below are what caught / cleared things.

- **Shared-collection flake loop is mandatory for any PR that adds a
  fixture-route test touching `notes`.** `FixtureModelTests` still calls
  `deleteAll(where: [:])` on `notes`; Swift Testing runs suites in parallel,
  so an insert-then-GET case in another suite fails ~1 in 6:
  `for i in 1 2 3 4 5 6; do swift test --skip-build --filter
  CumulusFixturesTests 2>&1 | grep -E '✘|Test run'; done`. A PR body that
  lists this as a "follow-up" is not enough — it flakes `bin/check` on
  merge. Fixed in #138 r2 by delete-by-id; the accepted rule is now "sole
  writer or id-scoped" per shared collection (`notes` shared, `articles`
  and `database_probe` sole-writer with a wipe). Re-audit with
  `grep -rn 'deleteAll\|db\[\|mongo\[' Tests` whenever a PR adds a Mongo
  case.
- **Loop-result trap:** a 12-test fixture run finishes in ~0.01 s whether
  the gated cases ran or skipped, and the summary line looks identical.
  After any N/N loop, grep one log for the gated case names with `✔`
  (and `grep -ci skip` == 0) before reporting; Swift Testing's skip glyph
  is `➜`, not `↩`, so grep for the word "skipped".
- Also loop the *unfiltered* `swift test --skip-build` at least 3× — that
  is what `bin/check:39` runs, and it is the only run where the fixture
  suites share a process with `Query against MongoDB`.
- **swiftc typecheck against the real module (macOS, swiftbuild):** script
  in the #138 scratchpad shape — `-typecheck -I <realpath .build/debug> -I
  <debug>/Modules` plus `-Xcc -fmodule-map-file=` for every
  `.build/out/Intermediates.noindex/GeneratedModuleMaps/*.modulemap`,
  `<debug>/*.build/module.modulemap`, and
  `.build/checkouts/*/Sources/*/include/module.modulemap`. ~0.5 s per
  probe; use it to (a) read the negative fixture's real stderr and (b) run
  DX probes (an `import Vapor` file using the API). Linking a runnable
  probe with `-lCumulusData` does not work (static objects); use a scratch
  test in the target for runtime behaviour.
- **Foundation clash, verified:** `Predicate<Post>` and `SortOrder` spelled
  explicitly in any file that imports Vapor (`@_exported import
  Foundation`) fail with "ambiguous for type lookup". Implicit-member use
  (`.in(...)`, `.descending`, operators, `find(... on: req.db)`) is fine.
  Filed as Should Fix on #138 (rename needs an ADR); tests dodge it with
  `CumulusData.Predicate<…>`.
- **BSON `Document` subscript set on an existing key removes the old bytes
  and appends** (`Document+Subscripts.swift:71-83`) — so `Query.sort` on a
  repeated key moves it to *last* priority, not in place. Sort-order
  claims that assume in-place replacement are wrong.
- **Detached Docker recipe (no 600 s tool timeout):** `git archive HEAD -o
  $S/src.tar`, `docker run -d --name X -v $S/src.tar:/src.tar:ro
  swift:6.2-noble bash -c 'tar -xf /src.tar && swift build --build-tests
  && CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/x swift test --skip-build
  --filter … ; echo PROBE-DONE'`, then `until docker logs X | grep -q
  PROBE-DONE; do sleep 15; done`. Cold build 313 s. The compile-fail
  harness found the native-build-system module maps on 6.2-noble.
- Refused-port recipe from [[cumulus-database-boot-probes]] still holds:
  every `Query against MongoDB` and `/notes/:title` case skips in <10 ms,
  no `req.db` trap.

**How to apply:** on #106/#108/#121, re-run the flake loop and the
refused-port run; for any new compile-fail fixture, read the negative's
stderr by hand and confirm the error line is the marked one (not an import
line). Related: [[cumulus-review-workflow]], [[cumulus-codegen-probes]].

## PR #189 (#139, ADR 0023 rename, 2026-11-17) — clean, no Blocking

`Predicate<M>` → `Condition<M>`, `SortOrder` → `SortDirection`; the Foundation
clash bullet above is now history (the names it cites no longer exist).

- **Must-compile fixture review recipe** (`CompileFail/query-type-names-beside-vapor.swift`,
  `expectCompiles`): a ~10-line zsh script replicating
  `typecheckArguments` + `-warnings-as-errors` runs any scratch copy in
  ~1 s. Three scratch mutants settle non-vacuity without touching Sources:
  (a) drop `import Vapor` → must fail (`Request` not in scope: proves the
  import is load-bearing); (b) old names in the signatures → conversion
  errors; (c) "re-added alias": build two one-line shim modules in the
  scratchpad (`public enum SortOrder`, `public struct Predicate<M>`),
  `-I` them, add `import ShimX` → the fixture's last line fails with
  "ambiguous for type lookup". The shim is a proxy for a CumulusData alias
  (lookup ambiguity is module-agnostic) and avoids a 5-minute patched build.
- **"Update ADR N's spellings" AC vs never-edit rule:** graded "not met as
  written, accepted deviation" — the superseding ADR's "Spellings in
  earlier ADRs" table is the house form (ADR 0013 itself has one for
  0006/0010/0012). Verify each cited `file (line N)` with grep.
- **Issue-body provenance leaks into the ADR:** #139 said "ADR 0013 names
  `SortOrder`"; ADR 0013 never writes it (only `sort(_:_:)` / `.descending`;
  #104's code chose the name). ADR 0023 repeated it. `grep -n` the old ADR
  for every name a new ADR attributes to it. Non-blocking here (decision
  unaffected) but only fixable pre-merge.
- "ADR decision N: issue #M inherits this rule" recurs with no AC box on
  #M (here #109, plus an unfiled `FieldPath`/MongoKitten observation).

**#189 round 2 (db064bd, 2026-11-17) — clean, no Blocking.** Docs-only fix
round (0 Swift files; `git diff --name-only <r1> <r2> | grep -c '\.swift$'`).
- **Run `gh issue view N --json state,closedAt` on *every* issue an ADR
  hands something to, not only the one the finding names.** Round 1 caught
  the closed #109 but missed that #121, in the same sentence, had also been
  closed three weeks earlier; it surfaced only in round 2.
- Name-provenance check for "issue #N's implementation named X":
  `git log --oneline -S'enum X' master -- Sources` then match the commit to
  the PR merge (`--merges --grep='#138'`).
- **The worktree can change under a review.** Mid-review another session
  started `git merge origin/master` here (MERGE_HEAD present, `UU` on
  `docs/issues/m1/README.md`). `git status` was clean at the start and
  dirty later; HEAD had not moved. Re-check `git status` + `git rev-parse
  HEAD` before the report, say which commit was reviewed, and touch nothing.
