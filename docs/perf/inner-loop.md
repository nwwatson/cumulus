# Inner-loop rebuild-time baseline

Tracks the risk PRD §6 names ("macro build cost") and the M0 epic's ("#17")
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
The no-change rebuild is the floor: if a template-edit rebuild comes in
within about a second of the no-change number, the time is going to
swiftc recompiling the regenerated template, not to plugin overhead, and if
it is instead close to the *clean*-build number, the plugin is doing
unnecessary work and that is a `kind:risk` issue on its own. The Swift-edit
number is reported here for comparison but carries no budget in M0 — it is
swiftc's ordinary incremental-compile cost, not something this framework's
template compiler adds.

Revisit when `@Model` macros land in M1 — macro expansion adds to both the
clean-build and the Swift-edit numbers, and the M1 macro work should re-run
this bench before and after landing to see what it costs.

## Baseline

Measured 2026-09-21. `CUMULUS_BENCH_RUNS=3` (six samples per edit case).

| Platform | Toolchain | Build system | OS | Hardware | Clean | No-change | Template edit (median / min) | Swift edit (median / min) |
|---|---|---|---|---|---|---|---|---|
| macOS (development Mac) | Apple Swift 6.4 (swiftlang-6.4.0.34.1) | swiftbuild (default) | Darwin 27.0 | arm64, Apple M4, 10 cores | 147.265 s | 5.645 s | 5.599 s / 5.037 s | 4.911 s / 4.156 s |
| Linux (`swift:6.2-noble` container, native filesystem) | Swift 6.2.4 (swift-6.2.4-RELEASE) | native (default) | Ubuntu 24.04.5 LTS | aarch64, 10 cores (Docker-allocated, ~12.3 GB RAM; container's `/proc/cpuinfo` has no model name), host is the same M4 Mac | 167.540 s | 5.205 s | 1.340 s / 1.186 s | 1.484 s / 1.174 s |

Both rows are within the ≤ 10 s template-edit budget; no `kind:risk` follow-up
is filed from this baseline. Note the macOS run's load average was elevated
(~12–15, per `uptime`) from other work on the same machine during
measurement — see Method notes.

<details>
<summary>Raw script output — macOS</summary>

```
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             147.265s
== no-op rebuild ==
no-change rebuild                           5.645s
== template edit ==
one-char template edit -> rebuilt [1]       7.127s
template restored -> rebuilt [1]            5.266s
one-char template edit -> rebuilt [2]       5.037s
template restored -> rebuilt [2]            5.932s
one-char template edit -> rebuilt [3]       7.139s
template restored -> rebuilt [3]            5.107s
== swift edit ==
one-char swift edit -> rebuilt [1]          5.098s
swift restored -> rebuilt [1]               4.724s
one-char swift edit -> rebuilt [2]          4.156s
swift restored -> rebuilt [2]               5.286s
one-char swift edit -> rebuilt [3]          4.479s
swift restored -> rebuilt [3]               5.111s
== summary ==
template edit                  median    5.599s  min    5.037s
swift edit                     median    4.911s  min    4.156s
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
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             167.540s
== no-op rebuild ==
no-change rebuild                           5.205s
== template edit ==
one-char template edit -> rebuilt [1]       1.511s
template restored -> rebuilt [1]            1.222s
one-char template edit -> rebuilt [2]       1.186s
template restored -> rebuilt [2]            1.323s
one-char template edit -> rebuilt [3]       1.604s
template restored -> rebuilt [3]            1.357s
== swift edit ==
one-char swift edit -> rebuilt [1]          1.174s
swift restored -> rebuilt [1]               1.287s
one-char swift edit -> rebuilt [2]          1.766s
swift restored -> rebuilt [2]               1.520s
one-char swift edit -> rebuilt [3]          1.780s
swift restored -> rebuilt [3]               1.448s
== summary ==
template edit                  median     1.34s  min    1.186s
swift edit                     median    1.484s  min    1.174s
== footer ==
toolchain: Swift version 6.2.4 (swift-6.2.4-RELEASE)
build system: (values: native, swiftbuild, xcode; default: native)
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

Knobs: `CUMULUS_BENCH_SCRATCH` (default `.build/bench`), `CUMULUS_BENCH_RUNS`
(default `3`), `CUMULUS_BENCH_KEEP=1` (keep the scratch path instead of
deleting it), `CUMULUS_BENCH_ALLOW_DIRTY=1` (skip the pre-flight check that
refuses to run against an already-dirty `greeting.html` /
`PagesController.swift`).

CI logs (when CI is enabled): the `bin/bench-rebuild (non-gating)` step in
`test-linux` and `test-macos` in `.github/workflows/ci.yml`.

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
- **Median of six, min alongside.** The first warm rebuild after a clean
  build is measurably slower than steady state (see History — PR #48 saw
  4.26 s then 3.38 s on one build system, 3.91 s then 0.86 s on the other).
  The median is the number this doc treats as the baseline; the min is
  reported alongside so the spread is visible. Run the bench with other
  heavy processes (IDE indexing, a sibling `swift build`) closed for the
  least noise — the macOS row above was measured with the machine under
  some background load (load average ~12–15) from other concurrent work
  on the same box, which is visible in the spread between its min and
  median.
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
  on the host Mac was `10 NCPU`, `~12.3 GB` (`docker info`), not the full
  host's resources. This row is a stand-in; the `bin/bench-rebuild
  (non-gating)` CI step (`.github/workflows/ci.yml`) is what should replace
  it with a runner number once CI is re-enabled.
