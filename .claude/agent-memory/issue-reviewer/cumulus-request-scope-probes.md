---
name: cumulus-request-scope-probes
description: How PR #153 (issue #113, RequestLocal/RequestScope, ADR 0010 §4) was reviewed — the scratch-copy mutant recipe after the classifier blocked in-place source edits, the two mutants that prove scope placement and interleaving, the Linux container recipe timing, and the AC-vs-ADR reading of "names the property and the filter"
metadata:
  type: project
---

PR #153 (issue #113, 2026-10-06) was clean: no Blocking, three Should-fix
(scope-by-construction note on `RouteHandler.action`, error responses render
outside the scope — M2 flash/error pages will trap, stale `needs-adr`).

**In-place source mutation in the worktree is now denied by the permission
classifier** ("Irreversible Local Destruction" on a patch + `git checkout --`
restore), even though the #152 round used it. Working recipe instead:
`git archive HEAD > scratch/src.tar`, extract to `scratch/mut`, `swift build
--build-tests` there (cold ~156 s on 6.4), then mutate the copy and
`swift test --filter …` incrementally (~15 s). The worktree never changes,
so no `git status` check is needed. Use this for every future mutant loop.

**Why:** two mutants are what make #113's tests credible, and both need a
Source edit:

- Scope wraps filters only, `action(req)` outside → the filter→template
  test traps the test process (`swift test` exit 1, SIGTRAP). Caught, but as
  a crash — that is the ADR's trap-not-throw trade-off, not a test gap.
- `@TaskLocal` replaced by one process-global `Box` → the 50-request test
  fails 44–49/50 per run; with the test's `await Task.yield()` also removed
  it still fails 3–16/50. Interleaving is real on the in-memory
  `TestingApplicationTester`; the yield widens the window but is not
  load-bearing.

`Rendered.encodeResponse` is inside the scope only because the erased
`action` closure calls it (`Get.swift:60/93`, `Root.swift:24`,
`Resources.swift:48/52`); nothing in the types enforces it. Any new route
kind (M2 `Namespace`, redirects) must keep encoding inside `action`, or the
render silently leaves the scope — re-run mutant 1 on it.

**AC wording vs ADR:** issue #113 says the diagnostic names "the property
and the filter that should have set it"; ADR 0010 §4 settled on "names the
declaration site" (`#fileID:#line`) plus a generic "set .value in a
BeforeFilter on the route's Group". Grade met-per-ADR and say so.

**Linux container recipe (plan step 7) works and takes ~12 min on arm64:**
`git archive HEAD | docker run -i --rm --platform linux/arm64 -w /src
swift:6.2-noble sh -c 'mkdir -p /src && tar -x -C /src && swift test
--filter "A|B|C"'`, run in the background, `tail` the log. The three
`#expect(processExitsWith:observing:)` exit tests pass on 6.2.4 Linux, so
the "exit tests are a first in this repo" worry is closed — later PRs can
cite this instead of re-probing. zsh: never `echo =====` as a separator
(parsed as an option); use `echo "-----X"`.

**How to apply:** on M2 identity/flash/error-page PRs, check whether the
scope moved to a middleware (it must, for templated error pages to read
`Current`) and run both mutants again from the scratch copy.
Related: [[cumulus-routes-dsl-probes]], [[cumulus-controller-bridge-review]],
[[cumulus-review-workflow]].
