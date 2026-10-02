---
name: cumulus-bench-and-timing-facts
description: Verified portable-shell facts for any bin/ script that times builds or edits/restores source on macOS + Linux (bash 3.2 TIMEFORMAT, no date %N, --scratch-path placement), plus where the hand-measured build-time data points live (PR #48, PR #55, issue #57)
metadata:
  type: project
---

Verified 2026-09-21 on macOS 27 (`/bin/bash` 3.2.57, Swift 6.4 / Xcode 26);
Docker 28 with `swift:6.2-noble` present on the dev Mac.

**Portable timing in `bin/` scripts:**
- macOS ships **bash 3.2** at `/bin/bash` and `env bash` resolves to the
  same — no bash 5 features (`$EPOCHREALTIME`, associative arrays).
- The `time` keyword with `TIMEFORMAT=%R` prints elapsed real seconds to
  3 decimals on bash 3.2 and 5; capture with
  `{ time cmd >log 2>&1; } 2>tfile || status=$?` — the command's exit
  status propagates and `set -e` is honoured. This is the timing
  primitive; do not plan `date +%s.%N` (BSD `date` historically has no
  `%N` — it happened to print nanoseconds on macOS 27 but is not
  portable), `gdate`, `perl`, or `python`.
- `sed -i` differs BSD/GNU; one-byte edits are `printf ' ' >> file`,
  restores are `cp` from a `mktemp -d` backup under `trap … EXIT` (plus
  `trap 'exit 130' INT TERM` so EXIT fires on Ctrl-C).
- `swift build --scratch-path X --target T` isolates a build from the
  developer's `.build/`; for resolve the flag is a **global** option:
  `swift package --scratch-path X resolve` (not after the subcommand).
  SwiftPM's shared repository cache makes a fresh-scratch resolve fast
  locally; a runner re-clones. Bind-mounted Docker builds are not a valid
  Linux baseline — clone onto the container fs (`git config --global
  --add safe.directory /src` first, or clone fails on uid mismatch).

**Where the hand-measured build numbers live (fixture app / generated
app):** PR #48 body (#10, 2026-09-17: macOS clean 80.5 s, template-edit
rebuild 3.4–4.3 s swiftbuild vs 0.86 s native, no-op Linux 7.6 s, Linux
clean 212.5 s in arm64 container); PR #55 body + issue #57 (#13,
2026-09-18: `cumulus new` app macOS `built in 138.0s` / `rebuilt in
4.5s`, Linux container 5.8 s / 2.3 s). Build-system choice (swiftbuild
default on Swift 6.4 macOS vs native on CI's 6.2) moves the warm
template-edit number ~4×, so any comparison must name the build system.
After #26 lands, `docs/perf/inner-loop.md` is the canonical home.

**Why:** #26 planning had to establish these; the M1 `@Model` macro
expansion is required to re-run the bench, and #27's demo script and the
M3 worker host will want the same edit/restore/time shape.

**How to apply:** Cite when planning any `bin/` script, any benchmark,
the M1 macro-cost revisit, or a plan that needs a Linux number while CI
is disabled. Related: [[cumulus-build-plugin-facts]],
[[cumulus-swiftpm-consumer-facts]], [[cumulus-process-and-watch-facts]].

**Container bench from a git worktree (probed 2026-09-23):** the doc's
`docker run -v "$PWD":/src … git clone -q /src cumulus` recipe **fails
from a worktree** — the worktree's `.git` is a file whose `gitdir:` is a
host-absolute path (`fatal: not a git repository: /Users/…/.git/worktrees/…`).
Working alternative: `git archive --format=tar HEAD | docker run --rm -i
-w /tmp swift:6.2-noble bash -c 'mkdir cumulus && tar -x -C cumulus && cd
cumulus && bin/bench-rebuild'` — exec bit preserved, no `.git` so the
script's dirty pre-flight is skipped (archive of HEAD is clean anyway).
`uptime` *inside* a container reports the **Docker VM's** load average,
distinct from the host's (VM 0.02 while host read ~4) — record both when
a plan needs "settled host" evidence; `docker stats --no-stream` shows
whether other containers are eating CPU. Three data points for the
Linux clean build of CumulusFixtures all come from Docker on the same
M4 (10 NCPU, 11.4 GiB): 212.5 s (PR #48), 167.5 s (#26 pass 1),
209.9 s (#26 pass 2); #59's settled run gave 170.3 s — two pairs
(~168–170 vs ~210–212) with no isolated cause, so plans must call the
settled figure *evidence* for the lower pair, not proof the higher pair
was noise (PR #80 review finding 3).

**Two clocks, two VM readings (PR #80 review):** a container's `uptime`
timestamp is **UTC**; host-side probe timestamps are local — state the
zone on each or a 12-second gap reads as four hours. A `docker run --rm
… uptime` pre-flight and the in-container `uptime` just before the bench
can differ a lot (0.25 vs 0.94 1-min, seconds apart, image start + tar
extract in between); a settledness plan must say which reading the row
records and put both in the doc, plus whether the plan's own threshold
was met. Also: when a plan replaces a measurement row, grep the **whole**
doc and any script header comments for every superseded number — "§ X
unchanged" in a plan is a trap when § X cites the old figures
(`docs/perf/inner-loop.md` Method notes and `bin/bench-rebuild:10` both
did). Standing decision (planned for #82): script comments do **not**
quote measured figures — they say the qualitative fact and point at
`docs/perf/inner-loop.md § Baseline`, which is the single owner of
numbers. When a re-measure plan finds an inline figure in a script, the
fix is the pointer, not a refreshed number. Non-benchmark estimates
(e.g. the `~3 GB` scratch size on `bin/bench-rebuild:24`) are outside
that rule and have no doc counterpart to disagree with.

**macOS has no `timeout` command** (`(eval):1: command not found:
timeout`) — GNU coreutils only. Anything in `bin/` or a planner probe
that wraps a command in `timeout` silently skips it on macOS; use the
Bash tool's own `timeout` parameter or a `sleep`+`kill` pair instead.

**Env-var range checks in `bin/` (probed 2026-09-23, bash 3.2.57):**
`[ "$N" -lt 1 ]` / `[ "$N" -gt 999 ]` on an all-digit value that overflows
a 64-bit int print `integer expression expected` and **evaluate false**
under `if` — so an arithmetic upper bound is not a fix for a hang on huge
input; bound by digit count in the `case` glob (`????*` rejects 4+
digits) *before* any `[` sees the value. `$((10#$N))` silently wraps on
overflow — never use it to normalise. `swift build --help` shapes for
`--build-system`: macOS 6.4 `Specify the build system to use. (default:
swiftbuild)`, Linux 6.2.4 `(values: native, swiftbuild, xcode; default:
native)`; the Linux help wraps long descriptions and can split
`default:` from its value across lines, so join `grep -A2` with
`tr '\n' ' '` before a `default:[[:space:]]*\([[:alnum:]]*\)` sed.
Planner-probe gotcha: in the Bash tool's zsh, `echo =====` fails
(`==== not found`, equals-expansion) — quote it.

**Macro-cost bench facts (probed 2026-09-29, #110 planning):**
`--enable-experimental-prebuilts/--disable-experimental-prebuilts` is a
`swift build` flag (default enable) with identical spelling on Apple
Swift 6.4 and 6.2.4-noble; `swift package resolve` ALSO accepts it (and
`--build-system`), and SwiftPM decides prebuilt use at resolve time, so a
"from-source swift-syntax" bench needs the flag on resolve AND build
(corrected in #110's PR review) plus a separate scratch path. Proof prebuilts were honoured
is `grep -c 'Compiling SwiftSyntax'` = 0 on a `-v` clean log. The Linux
prebuilt tarball downloads during resolve, so it never enters a timed
clean build. "With vs without a target" that today's master cannot
toggle is measured on the two adjacent first-parent master commits
around the merge that added it (`git log --first-parent`, then
`git archive <sha> | tar -x` into a scratch dir per commit) — each
commit's own `bin/bench-rebuild` and own CLI, so the only diff is that
PR. Issue bodies that say `docs/bench/` mean `docs/perf/inner-loop.md`
(the directory never existed). `swiftc -help-hidden` on 6.4 still lists
`-driver-time-compilation` and `-stats-output-dir` for per-job timing.
