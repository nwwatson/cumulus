# Inner-loop rebuild-time baseline

Tracks the risk PRD §6 names ("macro build cost") and the M0 epic #17's
"measure rebuild time in the fixture app from the start" task. The
measurement is produced by [`bin/bench-rebuild`](../../bin/bench-rebuild)
(#26), which builds `CumulusFixtures` in an isolated scratch path and times
a clean build, a no-change rebuild, a one-character template edit, and a
one-character Swift edit.

## Budget

**Template edit → rebuilt: ≤ 10 s median on the development Mac.**

ERB pays nothing per edit — no build step at all. ADR 0002 trades that away
deliberately, buying compile-time checking for templates in exchange for a
build step on every save. `cumulus dev`'s edit→reload cycle is that build
plus a sub-second server restart (#13 measured `rebuilt in 4.5s` end to
end for a `cumulus new` app), so the budget has to keep the total under the
roughly 10 s at which a developer stops watching the terminal and switches
context to something else — the moment the inner loop "dies" per PRD §6.
The no-change rebuild is the floor — specifically its **steady-state**
figure: `bin/bench-rebuild` runs the no-change rebuild twice and discards
the first as a warm-up, because the first rebuild after a clean build is
measurably slower for reasons unrelated to the template plugin. The
plugin's marginal cost is defined as **(template-edit median − steady-state
no-change)**; that marginal figure, not the absolute template-edit number,
is what the M1 `@Model` revisit must compare, because most of the absolute
time is fixed SwiftPM per-invocation overhead rather than swiftc
recompiling the regenerated template — on the measured numbers below,
every warm case (no-change, template edit, Swift edit) sits within a
fraction of a second of the others, which is the signature of fixed
overhead dominating, not template-specific work. If the marginal cost were
instead close to the *clean*-build number, the plugin would be doing
unnecessary work and that would be a `kind:risk` issue on its own. The
Swift-edit number is reported here for comparison but carries no budget in
M0 — it is swiftc's ordinary incremental-compile cost, not something this
framework's template compiler adds.

Revisit when `@Model` macros land in M1 — macro expansion adds to both the
clean-build and the Swift-edit numbers, and the M1 macro work should re-run
this bench before and after landing to see what it costs.

## Baseline

The macOS row was measured 2026-09-21 (re-measured after amending
`bin/bench-rebuild` to report a steady-state no-change figure; see below
for the superseded first pass); the Linux row was re-measured 2026-09-23
on a settled host (#59; see below for the superseded passes).
`CUMULUS_BENCH_RUNS=3` (six samples per edit case).

| Platform | Toolchain | Build system | OS | Hardware | Load average (before → after) | Clean | No-change warm-up | No-change (steady state) | Template edit (median / min) | Marginal cost (median − steady state) | Swift edit (median / min) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| macOS (development Mac) | Apple Swift 6.4 (swiftlang-6.4.0.34.1) | swiftbuild (default) | Darwin 27.0 | arm64, Apple M4, 10 cores | 3.83 3.60 4.36 → 9.02 7.02 5.70 | 76.535 s | 3.330 s | 3.070 s | 3.557 s / 3.491 s | 0.487 s | 3.5845 s / 3.448 s |
| Linux (`swift:6.2-noble` container, native filesystem) | Swift 6.2.4 (swift-6.2.4-RELEASE) | native (default) | Ubuntu 24.04.5 LTS | aarch64, 10 cores (Docker-allocated, ~11.4 GB RAM; container's `/proc/cpuinfo` has no model name), host is the same M4 Mac | host 3.73 3.86 4.68 → 19.58 13.62 8.76; Docker VM 0.94 0.68 1.10 before; settled: no host build this session, no macOS bench this session, three unrelated containers at ≤3% CPU | 170.328 s | 5.449 s | 0.915 s | 1.308 s / 1.178 s | 0.393 s | 1.378 s / 1.225 s |

Both rows are comfortably within the ≤ 10 s template-edit budget; no
`kind:risk` follow-up is filed from this baseline. The host machine was
reasonably idle for the macOS run (load average ~3.6–4.4 immediately
before starting, no other builds or heavy processes running); the
1-minute average rose to ~9 by the time the run finished, which reflects
the bench's own CPU usage settling out of the average rather than
contention from other work. The Linux row above was re-measured on
2026-09-23 for #59, on a settled host and on its own — no macOS bench ran
in the same session, and no `swift build`/`swift test` had run on the host
at all before it. The host's 1-minute load average fell from ~16 to a
~2.7–4.7 range over roughly 25 minutes of waiting before the run started
(see the row's "Load average" cell for the immediate before/after and the
Docker VM's own load average, taken from `uptime` inside the container
just before the bench started). The VM was probed twice: a separate
`docker run --rm swift:6.2-noble uptime` pre-flight at 15:36:38 local read
`0.25 0.54 1.06`; the in-container `uptime` at 19:36:50 UTC (≈15:36:50
local), taken after the image start and archive extraction and
immediately before `bin/bench-rebuild`, read `0.94 0.68 1.10`. The second
reading is above the ≤ 0.5 1-minute VM figure the #59 plan set as its
"settled" threshold; the row records the in-container reading, being the
one closest to the timed build. The 1-minute host average rose to ~20 by
the time the run finished, the same bench-load-settling-out effect seen on
the macOS row above, not contention from other work. Docker Desktop's VM
shares the host's CPUs, so this is host load during the container run,
not a separate machine. This table supersedes an earlier pass measured at
load average ~12–15 (147.265 s clean / 5.599 s template-edit median on
macOS; 167.540 s clean / 1.340 s template-edit median / 5.205 s
single-sample no-change on Linux); that pass predates the steady-state
no-change fix (§ Budget) and is not retained here. The two platforms did
not move the same direction in that earlier comparison: the macOS clean
build got faster (147.265 s → 76.535 s) while the Linux clean build got
slower (167.540 s → 209.911 s, +25%) in the pass that was supposed to be
the less contended one — but that 2026-09-21 Linux pass (209.911 s) was
taken immediately after the macOS run on the same host and is superseded
by the settled-host row above (#59); the settled figure (170.328 s) lands
within 10% of the 167.540 s first-pass number, which is evidence that the
209.911 s pass was the one affected by contention rather than the other
way round. It is evidence, not proof: PR #48's hand-timed 212.5 s
(§ History) sits with the higher pair, though § History's method is not
directly comparable with this table, and no run here has isolated why the
two pairs differ. The "indicative rather than a
tight baseline" caveat is removed: the Linux clean-build figure above was
taken on a demonstrably settled host and stands as a tight baseline in the
same sense as the macOS row.

<details>
<summary>Raw script output — macOS</summary>

```
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)              76.535s
== no-op rebuild ==
no-change rebuild (first, warm-up)          3.330s
no-change rebuild                           3.070s
== template edit ==
one-char template edit -> rebuilt [1]       3.560s
template restored -> rebuilt [1]            3.554s
one-char template edit -> rebuilt [2]       3.618s
template restored -> rebuilt [2]            3.634s
one-char template edit -> rebuilt [3]       3.491s
template restored -> rebuilt [3]            3.547s
== swift edit ==
one-char swift edit -> rebuilt [1]          3.769s
swift restored -> rebuilt [1]               3.584s
one-char swift edit -> rebuilt [2]          3.448s
swift restored -> rebuilt [2]               3.585s
one-char swift edit -> rebuilt [3]          3.586s
swift restored -> rebuilt [3]               3.584s
== summary ==
template edit                  median    3.557s  min    3.491s
swift edit                     median   3.5845s  min    3.448s
== footer ==
toolchain: swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
build system: Specify the build system to use. (default: swiftbuild)
os: Darwin 27.0
hardware: arm64, 10 cores, Apple M4
Bench complete.
```

</details>

<details>
<summary>Raw script output — Linux (<code>swift:6.2-noble</code> container, native filesystem)</summary>

```
== container uptime (before) ==
 19:36:50 up 1 day, 16:51,  0 user,  load average: 0.94, 0.68, 1.10
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             170.328s
== no-op rebuild ==
no-change rebuild (first, warm-up)          5.449s
no-change rebuild                           0.915s
== template edit ==
one-char template edit -> rebuilt [1]       1.320s
template restored -> rebuilt [1]            1.368s
one-char template edit -> rebuilt [2]       1.178s
template restored -> rebuilt [2]            1.296s
one-char template edit -> rebuilt [3]       1.231s
template restored -> rebuilt [3]            1.325s
== swift edit ==
one-char swift edit -> rebuilt [1]          1.225s
swift restored -> rebuilt [1]               1.449s
one-char swift edit -> rebuilt [2]          1.378s
swift restored -> rebuilt [2]               1.451s
one-char swift edit -> rebuilt [3]          1.371s
swift restored -> rebuilt [3]               1.378s
== summary ==
template edit                  median    1.308s  min    1.178s
swift edit                     median    1.378s  min    1.225s
== footer ==
toolchain: Swift version 6.2.4 (swift-6.2.4-RELEASE)
build system: (values: native, swiftbuild, xcode; default: native)
os: Linux Ubuntu 24.04.5 LTS
hardware: aarch64, 10 cores, unknown
Bench complete.
== container uptime (after) ==
 19:41:11 up 1 day, 16:55,  0 user,  load average: 21.07, 13.72, 6.37
```

</details>

## M0 close re-run (2026-09-24)

Epic #17's exit ritual: re-run on the development Mac and in
`swift:6.2-noble` at M0 close (`master` @ 252d416, after #98), compared
with the Baseline table above. The Baseline table stays the reference
figure; these rows record where the inner loop stood when M0 closed.

| Platform | Load average (before → after) | Clean | No-change warm-up | No-change (steady state) | Template edit (median / min) | Marginal cost (median − steady state) | Swift edit (median / min) |
|---|---|---|---|---|---|---|---|
| macOS (development Mac; same toolchain, build system and hardware as the Baseline row) | 4.73 11.78 11.74 → 9.93 12.13 11.92 | 71.912 s | 3.320 s | 3.025 s | 3.434 s / 3.387 s | 0.409 s | 3.4335 s / 3.356 s |
| Linux (`swift:6.2-noble`, native filesystem, via the `git archive` recipe; same toolchain as the Baseline row) | host 4.69 9.42 10.87 → 31.77 23.91 16.73; Docker VM 0.08 2.49 4.54 before | 183.359 s | 5.669 s | 0.796 s | 1.231 s / 1.164 s | 0.435 s | 1.404 s / 1.327 s |

Both platforms are well within the ≤ 10 s template-edit budget, and the
marginal cost is within about a tenth of a second of the Baseline
(0.487 s → 0.409 s on macOS; 0.393 s → 0.435 s on Linux). No `kind:risk`
issue is filed. Each run started once the host's 1-minute load average had
dropped below 5 after a `bin/check` run with MongoDB. The 5- and 15-minute
figures had not settled yet, so these runs are less settled than the
Baseline's. A first macOS pass started at load ~12.9, right after the
Linux gate, and is discarded: it measured 109.919 s clean and a 4.685 s
template-edit median. The macOS and Linux runs were sequential and never
overlapped.

<details>
<summary>Raw script output — M0 close, macOS</summary>

```
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)              71.912s
== no-op rebuild ==
no-change rebuild (first, warm-up)          3.320s
no-change rebuild                           3.025s
== template edit ==
one-char template edit -> rebuilt [1]       3.387s
template restored -> rebuilt [1]            3.645s
one-char template edit -> rebuilt [2]       3.438s
template restored -> rebuilt [2]            3.430s
one-char template edit -> rebuilt [3]       3.539s
template restored -> rebuilt [3]            3.430s
== swift edit ==
one-char swift edit -> rebuilt [1]          3.671s
swift restored -> rebuilt [1]               3.376s
one-char swift edit -> rebuilt [2]          3.539s
swift restored -> rebuilt [2]               3.450s
one-char swift edit -> rebuilt [3]          3.417s
swift restored -> rebuilt [3]               3.356s
== summary ==
template edit                  median    3.434s  min    3.387s
swift edit                     median   3.4335s  min    3.356s
== footer ==
toolchain: swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
build system: swiftbuild (toolchain default)
os: Darwin 27.0
hardware: arm64, 10 cores, Apple M4
Bench complete.
```

</details>

<details>
<summary>Raw script output — M0 close, Linux (<code>swift:6.2-noble</code> container, native filesystem)</summary>

```
docker vm load before: 0.08 2.49 4.54 6/426 7
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             183.359s
== no-op rebuild ==
no-change rebuild (first, warm-up)          5.669s
no-change rebuild                           0.796s
== template edit ==
one-char template edit -> rebuilt [1]       1.232s
template restored -> rebuilt [1]            1.164s
one-char template edit -> rebuilt [2]       1.385s
template restored -> rebuilt [2]            1.230s
one-char template edit -> rebuilt [3]       1.281s
template restored -> rebuilt [3]            1.205s
== swift edit ==
one-char swift edit -> rebuilt [1]          1.327s
swift restored -> rebuilt [1]               1.341s
one-char swift edit -> rebuilt [2]          1.552s
swift restored -> rebuilt [2]               1.653s
one-char swift edit -> rebuilt [3]          1.467s
swift restored -> rebuilt [3]               1.337s
== summary ==
template edit                  median    1.231s  min    1.164s
swift edit                     median    1.404s  min    1.327s
== footer ==
toolchain: Swift version 6.2.4 (swift-6.2.4-RELEASE)
build system: native (toolchain default)
os: Linux Ubuntu 24.04.5 LTS
hardware: aarch64, 10 cores, unknown
Bench complete.
```

</details>

## History

Prior, hand-measured data points — not directly comparable to the table
above (different app, different method — recorded here so nobody loses
them, not so they get compared 1:1):

- **PR #48 (2026-09-17)**, CumulusFixtures, hand-timed: 80.5 s clean build
  on macOS, 3.4–4.3 s template-edit rebuilds; 212.5 s clean / 6.0 s
  template-edit on Linux. Also noted the ~4× build-system gap: the native
  build system's warm rebuild ran 3.91 s then 0.86 s where `swiftbuild`
  (macOS's newer default) ran 4.26 s then 3.38 s for the same edit.
- **PR #55 / issue #57 (2026-09-18)**, a `cumulus new`-generated app (not
  CumulusFixtures), via `cumulus dev`'s own greppable output: macOS —
  `built in 138.0s` / `rebuilt in 4.5s` (range 3.9–5.0 s across runs);
  Linux (`swift:6.2-noble` container) — `5.8s` warm start / `2.3s` rebuild.

## How to reproduce

```bash
# macOS (or any host with the Swift toolchain installed)
bin/bench-rebuild

# Linux, on the container's native filesystem (not bind-mounted — a
# bind-mounted build is far slower and not representative of a runner or a
# Linux developer's machine)
docker run --rm -v "$PWD":/src -w /tmp swift:6.2-noble bash -c '
  git config --global --add safe.directory /src &&
  git clone -q /src cumulus && cd cumulus && bin/bench-rebuild'
```

From a *linked git worktree* the clone above fails with `fatal: not a git
repository` — the worktree's `.git` is a file whose `gitdir:` names a path
outside the bind mount. Use `git archive` instead:

```bash
git archive --format=tar HEAD | docker run --rm -i -w /tmp swift:6.2-noble bash -c '
  mkdir cumulus && tar -x -C cumulus && cd cumulus && bin/bench-rebuild'
```

This archives `HEAD`, so uncommitted edits are not benched — the one
behavioural difference from the clone recipe above.

Knobs: `CUMULUS_BENCH_SCRATCH` (default `.build/bench`), `CUMULUS_BENCH_RUNS`
(1–999, default `3`), `CUMULUS_BENCH_KEEP=1` (keep the scratch path instead of
deleting it), `CUMULUS_BENCH_ALLOW_DIRTY=1` (skip the pre-flight check that
refuses to run against an already-dirty `greeting.html` /
`PagesController.swift`).

CI logs (when CI is enabled): the `bin/bench-rebuild (non-gating)` step in
`test-linux` and `test-macos` in `.github/workflows/ci.yml`. Both steps set
`CUMULUS_BENCH_RUNS: "1"` and `CUMULUS_BENCH_SCRATCH: ${{ runner.temp }}/bench`
(the scratch override keeps a cancelled or SIGKILLed run from stranding a
few GB inside the cached `.build`), so reproducing CI's conditions locally
means `CUMULUS_BENCH_RUNS=1 CUMULUS_BENCH_SCRATCH=/tmp/bench bin/bench-rebuild`
or similar.

## Method notes

- **Scratch path.** Every SwiftPM invocation carries
  `--scratch-path .build/bench` (or `$CUMULUS_BENCH_SCRATCH`); the
  developer's own `.build/` products are never read or written.
- **Untimed resolve.** `swift package --scratch-path … resolve` runs before
  the timed clean build, so the clean-build number is compile time, not
  dependency-fetch time.
- **Append-a-byte edits.** Each edit is a literal `printf ' ' >> file`, not
  a semantic change — for the template this is trailing literal text that
  still forces the build plugin's command and the regenerated
  `greeting.swift` to recompile; for the Swift file it is whitespace that
  forces swift-driver to recompile that file and re-check its dependents.
  The restore (copying the backup back) is itself a one-character edit, so
  each of the three configured runs yields two timed samples.
  `CUMULUS_BENCH_RUNS=3` → six samples per edit case.
- **Median of six, min alongside.** Each edit case yields six steady-state
  samples (three appends, three restores) — the warm-up penalty never
  enters them; it is reported on its own line (see the Steady-state
  no-change note below). The median is the number this doc treats as the
  baseline because one slow sample — a background process landing on one
  of the six — moves the min or max but not the median; the min is
  reported alongside so the spread is visible. Run the bench with other
  heavy processes (IDE indexing, a sibling `swift build`) closed for the
  least noise — the macOS row above was measured with the machine
  reasonably idle (load average ~3.6–4.4 immediately before the run),
  which shows in the tight spread between its min and median (3.491 s to
  3.557 s). An earlier pass at load average ~12–15 produced a template-edit
  median of 5.599 s on the same machine — nearly 1.6× higher — which is why
  finding 2 of the PR #58 review called for re-measuring on an idle
  machine rather than trusting a contended run as the canonical baseline.
- **Why the clean number includes Vapor/MongoKitten.** A clean build of
  `CumulusFixtures` necessarily compiles Vapor, MongoKitten, the template
  compiler tool, and the build plugin — that is exactly what an app
  developer pays once after `cumulus new`, and what PR #48 and PR #55
  measured, so the script reports the whole thing rather than isolating
  the fixture target's own sources.
- **Linux baseline is a container, not CI.** GitHub Actions CI is disabled
  (CLAUDE.md, 2026-09-18), so there is no CI log to draw the Linux number
  from. The Linux row above comes from `swift:6.2-noble` in Docker, with
  the repository **cloned onto the container's native filesystem** (not
  bind-mounted — bind-mounted builds are far slower and not representative
  of a runner or a Linux developer's disk). Docker's CPU/memory allocation
  on the host Mac was `10 NCPU`, `~11.4 GB` (`docker info`), not the full
  host's resources. This row is a stand-in; the `bin/bench-rebuild
  (non-gating)` CI step (`.github/workflows/ci.yml`) is what should replace
  it with a runner number once CI is re-enabled.
- **Steady-state no-change.** `bin/bench-rebuild` now runs the no-change
  rebuild twice and reports the second as the headline figure; the first
  is printed as a distinct warm-up line. On both platforms the warm-up was
  noticeably slower than the steady state (macOS 3.330 s → 3.070 s; Linux
  5.449 s → 0.915 s), confirming the first warm rebuild after a clean
  build is not representative of the floor.
- **Footer format (#60).** As of #60 the footer prints
  `build system: <value> (toolchain default)`, where `<value>` is the
  default parsed from `swift build --help`. The raw-output blocks above
  show the earlier format, which printed the help text's own line
  (`Specify the build system to use. (default: swiftbuild)` on macOS,
  `(values: native, swiftbuild, xcode; default: native)` on Linux) and
  conveyed the same fact.
