---
description: Run the verification gate (bin/check) before committing — format, build, test
---
Run the repo's verification gate from the root:

1. `bin/check` — the single source of truth for the gate. It runs, in
   order: a guard that refuses to proceed if `CUMULUS_UPDATE_GOLDENS` is
   set, `swift format lint --strict --recursive Sources Tests Plugins`,
   `swift build --build-tests`, `swift test --skip-build`.
   A docs-only diff (only `docs/` outside `docs/cli/`, `.claude/`, root
   `CLAUDE.md` or `README.md`) takes the fast path: the guard only, then
   "Gate passed (docs-only fast path…)". Say so in the report and name the
   paths it listed. `CUMULUS_FULL_GATE=1 bin/check` forces the full gate.
2. If the lint step fails: run
   `swift format --in-place --recursive Sources Tests Plugins`, review
   the resulting diff, and run `bin/check` again.
3. Report: pass/fail per step, test counts (passed/skipped — the gate
   fails when MongoDB is unreachable; report a `CUMULUS_TEST_REQUIRE_MONGO=0`
   run as such),
   confirm the goldens ran in check mode, and any warnings introduced by
   the change. Compiler warnings in the package's own targets are build
   errors (`treatAllWarnings(as: .error)`, #62), so what is left to list is
   SwiftPM's own output (unhandled files, manifest warnings) and template-
   compiler stderr — warnings are debt, list them, don't hide them.

Only after the gate passes, stage and propose the commit (imperative
subject; body names the milestone served). Never commit generated build
products or weaken the gate to get to green.
