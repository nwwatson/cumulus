---
name: cumulus-bench-script-probes
description: How to verify bin/ shell scripts that edit/restore source and time builds (bin/bench-rebuild, PR #58 / #26, the M1 macro-cost revisit, #27 demo script) — stub-swift recipe, the SIGINT-ignored-in-background-jobs trap that invalidates naive Ctrl-C probes, BSD vs GNU seq, and the inflated no-change "floor" left open on #58
metadata:
  type: project
---

PR #58 (issue #26, `bin/bench-rebuild`) was clean on all five criteria; the
failure and interrupt paths were proven with a stub, not by reading.

**Stub-swift recipe (seconds, not 10 minutes).** Copy the script and the two
files it edits into a scratch git repo, put a `swift` stub on PATH that
answers `--version`, `build --help`, `package … resolve`, and for `build`
bumps a counter file, fails with a distinct status when the counter equals
`$STUB_FAIL_AT`, and `sleep`s `$STUB_SLEEP` (with `trap 'exit 130' INT`) so
a build can be interrupted. Then assert: exit status equals the stub's
failure status, `git status --porcelain` empty, scratch dir removed.

**Trap that cost three probes:** a background job (`cmd &`) launched from a
non-interactive shell has SIGINT set to SIG_IGN (POSIX), and bash cannot
re-enable a signal ignored at entry — `kill -INT` then does nothing and the
script "completes" with exit 0, which looks like a broken trap. Launch via
`perl -e '$SIG{INT}="DEFAULT"; setpgrp(0,0); exec @ARGV' -- /bin/bash
script &` and signal the group with `kill -INT -- -$pgid`. SIGTERM is not
affected. macOS has no `setsid`; zsh chokes on `echo ======`.

**Portability facts confirmed:** BSD `seq 1 0` prints `1 0` (loop runs
twice), GNU prints nothing; bash 3.2 errors on `"${EMPTY[@]}"` under
`set -u`, bash ≥ 4.4 does not — so a `RUNS=0` knob diverges silently
rather than failing. Bash defers a trapped INT until the foreground child
returns, then runs it even if the child exited 0.

**Why:** #26's contract was "restores files, exits non-zero on failure";
reading the trap wiring is not proof, and the first interrupt probes gave a
false negative that would have produced a wrong Blocking finding.

**How to apply:** on any PR touching `bin/`, `cumulus dev`'s rebuild timing,
or the M1 macro-cost re-measurement, run the stub loop above. Also re-check
the open items from #58: the no-change rebuild is sampled once, right
after the clean build, so it carries the first-warm-rebuild penalty
(Linux row: no-change 5.2 s vs template-edit 1.3 s) while the doc calls it
"the floor"; on macOS/swiftbuild all warm numbers sit at ~5 s so the
template plugin's marginal cost is ≈ 0 and the ≤ 10 s budget is mostly
SwiftPM overhead; the macOS row was measured at load average 12–15 and the
idle numbers (~67 s / ~3.4 s) live only in the PR body. If any of these
resurface in the M0 exit ritual or M1 revisit, they were known at #58.

Related: [[cumulus-build-plugin-probes]], [[cumulus-dev-supervisor-probes]],
[[cumulus-review-workflow]].
