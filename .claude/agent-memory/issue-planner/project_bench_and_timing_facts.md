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
209.9 s (#26 pass 2); #59 re-measures on a settled host.

**macOS has no `timeout` command** (`(eval):1: command not found:
timeout`) — GNU coreutils only. Anything in `bin/` or a planner probe
that wraps a command in `timeout` silently skips it on macOS; use the
Bash tool's own `timeout` parameter or a `sleep`+`kill` pair instead.
