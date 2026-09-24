---
name: cumulus-bench-script-probes
description: How to verify bin/ shell scripts that edit/restore source and time builds (bin/bench-rebuild, PR #58 / #26, #59 / PR #80 re-measure, #60 / PR #81 tidy, #82 / PR #83 header pointer, the M1 macro-cost revisit, #27 demo script) — stub-swift recipe, SIGINT-ignored trap, $(seq HUGE) closed, the '' starts-a-real-build trap, Docker doc-recipe checks, the "script comments point at § Baseline, never quote figures" rule, and the measurement-doc PR checks (recompute medians, grep stale figures, PR-body vs doc evidence)
metadata:
  type: project
---

PR #58 (issue #26, `bin/bench-rebuild`) passed two review passes clean on
all five criteria; failure and interrupt paths were proven with a stub,
not by reading. Pass two (2026-09-21, at `36a9da1`) confirmed all four
pass-one fixes.

**Stub-swift recipe (seconds, not 10 minutes).** Copy the script and the two
files it edits into a scratch git repo, put a `swift` stub on PATH that
answers `--version`, `build --help`, `package … resolve`, and for `build`
bumps a counter file, fails with a distinct status when the counter equals
`$STUB_FAIL_AT`, and `sleep`s `$STUB_SLEEP` (with `trap 'exit 130' INT`).
Have the stub append every invocation to a log and grep it afterwards —
that is the only proof the stub, not the toolchain, was invoked (an
implementer once burned a real 90 s build this way). Then assert: exit
status equals the stub's failure status, `git status --porcelain` empty,
scratch dir removed. Expected build count at RUNS=n is 3 + 4n.

**Trap that cost three probes:** a background job (`cmd &`) launched from a
non-interactive shell has SIGINT set to SIG_IGN (POSIX), and bash cannot
re-enable a signal ignored at entry — `kill -INT` then does nothing and the
script "completes" with exit 0, which looks like a broken trap. Launch via
`perl -e '$SIG{INT}="DEFAULT"; setpgrp(0,0); exec @ARGV' -- /bin/bash
script &` and signal the group with `kill -INT -- -$pgid`. SIGTERM is not
affected. macOS has no `setsid`; zsh chokes on `echo ======`.

**Second trap (pass two):** never put a "huge RUNS" case in an unattended
probe loop. `[ 9223372036854775808 -lt 1 ]` returns 2 ("integer expression
expected"), `if` treats that as false, and `$(seq 1 HUGE)` then blocks the
script forever — a trapped SIGTERM is deferred until the substitution
returns, so the probe hangs and leaves a `seq` + `bash` pair behind that
must be `kill -9`ed. Cap such probes with a subshell timeout and kill the
group. Closed by #60 / PR #81 (2026-09-23): the `case` glob now carries a
`????*` arm (digit-count bound, 1–999), because an arithmetic `-gt` on an
overflowing value also evaluates false. Huge values now exit 1 in 0 s.

**Third trap (#81 pass):** never put `''` in a rejection loop that runs
the *real* script — `${CUMULUS_BENCH_RUNS:-3}` substitutes the default
for set-but-empty, so `CUMULUS_BENCH_RUNS='' bin/bench-rebuild` starts a
real clean build in `.build/bench`. Recovery: `kill -TERM` the script
*and* its `swift-build` child (bash defers the trap until the child
returns); the EXIT trap restores the files, but the SwiftBuild service
re-creates `.build/bench/out` a few seconds later, so `rm -rf` it
afterwards and re-check `git status`. Rejection values are safe through
the real script only because the check precedes `rm -rf "$SCRATCH"`.

**Portability facts confirmed:** BSD `seq 1 0` prints `1 0` (loop runs
twice), GNU prints nothing; both accept `03`. bash 3.2 errors on
`"${EMPTY[@]}"` under `set -u`, bash ≥ 4.4 does not. Bash defers a trapped
INT until the foreground child returns, then runs it even if the child
exited 0. `${VAR:-x}` treats set-but-empty as unset — a CI `env:` entry
whose expression is empty lands there; the #58 plan's Correction accepted
that as correct, don't re-raise it.

**Why:** #26's contract was "restores files, exits non-zero on failure";
reading the trap wiring is not proof, and the first interrupt probes gave a
false negative that would have produced a wrong Blocking finding.

**How to apply:** on any PR touching `bin/`, `cumulus dev`'s rebuild timing,
or the M1 macro-cost re-measurement, run the stub loop above. State of
#58's items after pass two: no-change is now sampled twice (second is the
headline) and the doc's floor rule holds on both platforms; the baseline
was re-measured idle (macOS 76.5 s clean / 3.557 s template median,
marginal cost ~0.5 s; Linux 209.9 s / 1.625 s / ~0.6 s); CI scratch is at
`${{ runner.temp }}/bench`. The Linux clean-build item was closed by #59 / PR #80
(2026-09-23): settled-host container run 170.328 s, +1.7 % over the
167.5 s first pass, so 209.9 s was the contended outlier; no risk filed.
The six cosmetic items (footer scrape, CI scratch doc, worktree clone
caveat, RUNS overflow, median justification, `("#17")` typo) were closed
by #60 / PR #81 (2026-09-23), reviewed clean on all three ACs. The stale
header pair (`bin/bench-rebuild:10` citing the superseded `Linux 6.045s
-> 1.011s`) that two reviews deferred was filed as #82 and closed by PR
#83 (2026-09-23, clean): the header now names no figure and points at
`docs/perf/inner-loop.md § Baseline`. **Standing rule from #82:** script
comments never quote measured figures — they state the qualitative fact
and point at § Baseline, the single owner of numbers. On any future
bench PR, a fresh inline number in `bin/` is a Should Fix (ask for the
pointer), not a request to refresh the number. Non-measurement estimates
(the `~3 GB` scratch size, line 24) are outside that rule. When grepping
for a superseded pair repo-wide, the legitimate-history hits are
`docs/plans/`, `docs/reviews/`, and agent-memory notes — don't ask for
those to be edited.

**Doc-recipe checks that were cheap on #81 (Docker present, ~1 min):**
run the documented `git clone /src` recipe from the worktree to confirm
the *stated* symptom (`fatal: not a git repository: <gitdir path>`), and
run the `git archive … | docker run -i … tar -x` workaround as written
with `bin/bench-rebuild` swapped for `ls -l bin/bench-rebuild && bash -n
…` — exec bit survives, no `.git`, GNU tar 1.35 defaults to `-f-`. For
help-text scrapes, `grep -c` the anchor on both platforms (must be 1) and
`grep -B1 -A1 'default:$'` in the container to see which options wrap.

**Measurement-doc PR checks (learned on #80).** When a bench row is
replaced: (1) recompute median/min from the six raw samples and the
marginal cell — cheap and the parent asks for it; (2) grep the *whole*
doc and `bin/bench-rebuild`'s header for the old row's numbers — § Method
notes cited the superseded warm-up/steady pair (6.045/1.011) after the
row that sourced them was gone; (3) compare the PR body's settledness
claims to the doc's raw block — PR #80 said "VM load 0.25" while the
in-container `uptime` in the doc read 0.94, above the plan's own ≤ 0.5
threshold. The doc is what merges, so grade the doc; report the PR-body
drift as non-blocking. Also weigh "X was the outlier" claims against
§ History's PR #48 hand-timed 212.5 s before accepting them flatly.

Related: [[cumulus-build-plugin-probes]], [[cumulus-dev-supervisor-probes]],
[[cumulus-review-workflow]].
