---
title: "Risk: macro build cost — measure swift-syntax and @Model expansion against the M0 rebuild baseline"
labels: [complexity:low, area:ci, kind:risk]
depends_on: [01-design-odm-surface, 02-model-macro]
---
## Milestone & why now
M1 is where macros arrive: ADR 0013 §1 chose `@Model` as a macro. PRD §6: "Swift
macros + a build plugin add compile time; budget for it in the fixture app
and keep the plugin's dependency tracking correct, or the inner loop dies."
#26 established the M0 baseline (`bin/bench-rebuild`, template-plugin
rebuild times on macOS and Linux) — this issue extends the same bench to
the first macro so the cost is a number next to that baseline, not a
feeling. ADR 0013 §1 records the spike this starts from (Apple M4, Swift
6.4, swift-syntax 602.0.0): clean build ≈ +0–3 s with prebuilt swift-syntax,
≈ +16 s compiled from source; no-change and model-edit rebuilds ≈ +2 s with
prebuilts and ≈ +0 s from source — an unexplained difference this issue
must explain or retire.

## App-developer API
None.

## Rails analogue / deliberate divergence
None — Rails has no compile step to budget.

## Acceptance Criteria
- [ ] `bin/bench-rebuild` gains a scenario that edits one `@Model` field
      in `CumulusFixtures` and measures the incremental rebuild, alongside
      the existing template-edit scenario; output format unchanged so
      #26's numbers remain comparable.
- [ ] Clean-build time of the generated app with and without the macro
      target is recorded (macOS, and Linux in `swift:6.2-noble`) in
      `docs/bench/` next to #26's results, with the toolchain version.
- [ ] A budget is stated in the same file: the incremental cost a model
      edit may add before the design is revisited. The number is chosen by
      the user, not the implementer — the issue proposes one and the PR
      review confirms it.
- [ ] The ≈ +2 s prebuilt-path rebuild overhead seen in the ADR 0013
      spike is reproduced or refuted, with the cause named if reproduced.
- [ ] If the clean-build delta from `swift-syntax` exceeds the budget, an
      issue is filed to evaluate the prebuilt swift-syntax binary
      (`swift-syntax` ≥ 600's `swiftSyntaxPrebuilts`, if the toolchain
      honours it) before M2 opens.

## Tests
None beyond the bench script's own smoke run.

## Out of scope
Optimising the macro. Changing the plugin (#10 owns incrementality).
