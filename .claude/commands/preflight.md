---
description: Format, build, and test before committing — the merge gate, run locally
---
Run the full local gate from the repo root, in order, stopping at the first
failure:

1. `swift format lint --strict --recursive Sources Tests Plugins` — on
   failure, run `swift format --in-place --recursive Sources Tests Plugins`,
   review the diff, and re-lint.
2. `swift build --build-tests`
3. `swift test` — note which Mongo-dependent suites skipped if MongoDB isn't
   running locally, and say so in the summary.
4. Report: pass/fail per step, test counts (passed/skipped), and any
   warnings introduced by the change (warnings are debt — list them, don't
   hide them).

Only after all steps pass, stage and propose the commit (imperative subject;
body names the milestone served). Never commit generated build products or
weaken the gate to get to green.
