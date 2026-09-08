---
title: "Risk: build-plugin cost — record an inner-loop rebuild-time baseline"
labels: [complexity:low, area:ci, kind:risk]
depends_on: ["#10", "#11"]
---
## Milestone & why now
M0. PRD §6 names "macro build cost" as a risk: "Swift macros + a build
plugin add compile time; budget for it in the fixture app and keep the
plugin's dependency tracking correct, or the inner loop dies." PLAN.md
says the remaining §6 risks get issues when their milestone is expanded,
and the M0 epic itself says "measure rebuild time in the fixture app from
the start." The plugin half of the risk is M0 (#10 attaches the plugin to
#11's fixture app); the macro half arrives with `@Model` in M1. #10 asks
for "a timing note in the PR" and #13 prints the rebuild duration per
cycle — neither produces a number anyone can compare against later. This
issue makes the risk a tracked measurement rather than prose.

## App-developer API
None. The artifact is a number and a budget:

```
$ bin/bench-rebuild
clean build (CumulusFixtures):        84.2s
one-char template edit → rebuilt:      3.1s
one-char Swift edit   → rebuilt:       6.8s
toolchain: Swift 6.2 (Xcode 26) · macOS 15.6 · M2
```

## Rails analogue / deliberate divergence
None — ERB has no build step, which is precisely the cost ADR 0002 accepts
in exchange for compile-time checking. The budget is the honest price tag
on that bet.

## Acceptance Criteria
- [ ] `bin/bench-rebuild` exists, runs on macOS and Linux, and reports wall
      time for: a clean build of `CumulusFixtures`; a rebuild after a
      one-character edit to one `.html` template; a rebuild after a
      one-character edit to one Swift file. It restores the edited files
      afterwards and exits non-zero if any build fails.
- [ ] Baseline numbers with toolchain, OS and hardware are recorded in
      `docs/perf/inner-loop.md`, dated, for both platforms (Linux numbers
      may come from the CI log).
- [ ] The same document states a budget for the template-edit case with a
      one-paragraph rationale (proposal to argue with: ≤ 10 s on the
      development Mac before `cumulus dev` has the page serving again), and
      a note that the budget is revisited when `@Model` macros land in M1.
- [ ] `test-linux` and `test-macos` run `bin/bench-rebuild` as a
      non-gating step so the number appears in every CI log; it must not
      fail the build on its own.
- [ ] The M0 epic's "Exit ritual" gains a line: compare the numbers against
      the budget before closing.

## Tests
None beyond the script itself running green in CI — this is measurement,
not behaviour.

## Out of scope
Optimising anything the measurement reveals (file a `kind:risk` or
`kind:chore` with the number attached). Macro build cost (M1).
State-preserving hot reload (PRD §8 open question 1).
