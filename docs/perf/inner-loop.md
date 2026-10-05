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
Done: see § M1 `@Model` macro cost (#110).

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

## M1 `@Model` macro cost (#110)

Re-measures the inner loop after #102 landed the `@Model` macro
(`CumulusDataMacros`, `swift-syntax` 602.0.0 exact; `Note` in
`CumulusFixtures` is now `@Model`), as the § Budget paragraph above asked.
All figures below are fresh runs from 2026-10-02; the Baseline and M0-close
rows are not re-measured and stand. Toolchains: macOS Apple Swift 6.4
(swiftlang-6.4.0.34.1), `swiftbuild` build system, Apple M4, 10 cores;
Linux `swift:6.2-noble` container (Swift 6.2.4, native build system, native
container filesystem, Docker VM 10 CPUs) on the same Mac. Linux container
clocks are UTC, host clocks local (EDT).

### Budget (confirmed by the user in PR #146 review, 2026-10-02)

The number is chosen by the user; both figures below were confirmed by the
user in the PR #146 review on 2026-10-02.

1. **Incremental:** model-edit marginal cost **≤ 2.0 s median on
   the development Mac**, where marginal cost = (`model edit` median −
   `swift edit` median) from the same `bin/bench-rebuild` run — the same
   kind of number as § Budget's template marginal (template edit − steady
   state). Grounding: the M0-close Swift-edit median is 3.43 s, so +2.0 s
   lands near 5.5 s, about half the 10 s context-switch threshold § Budget
   uses for templates; the absolute model-edit median inherits that ≤ 10 s
   ceiling. The ADR 0013 spike's observed ≈ +2 s sits *at* this budget, so
   a breach means "revisit the design".
2. **Clean:** the macro target's **clean-build delta ≤ 10 s on
   the development Mac with prebuilt swift-syntax** (≈ 13% of the 72–77 s M0
   clean build; compiling swift-syntax from source, measured below at
   +11.7 s and +13.3 s, would breach it). Linux is reported, not budgeted:
   its clean builds swing far more than any plausible delta (below).

### Method

- **With/without pair.** The macro target cannot be toggled on today's
  `master` (`CumulusData` declares `#externalMacro`, `Note` uses it), so the
  pair is two adjacent master commits whose only difference is #102:
  `f63c912` (without) and `bcbf938` (with), each `git archive`d to a scratch
  directory and run with `CUMULUS_BENCH_RUNS=1`. Measured twice per
  platform: as `CumulusFixtures` (`bin/bench-rebuild`'s clean line, byte-
  identical at both commits) and as a `cumulus new` app generated by *that
  commit's own CLI* pointing at that commit (`swift package resolve`
  untimed, then `time swift build`). The app-side "with" build also compiles
  the one `@Model` use #102 added to `AppTemplate`.
- **Current cost, prebuilt vs from-source.** On this branch (`origin/master`
  1b42ffa + this change), `bin/bench-rebuild` at the default `RUNS=3`,
  once with default flags (prebuilt swift-syntax) and once with
  `CUMULUS_BENCH_BUILD_FLAGS=--disable-experimental-prebuilts`. The Linux
  runs archive the working tree (the change is not committed yet) rather than
  `git archive HEAD`.
- **The flag must reach `resolve`.** SwiftPM decides at resolve time whether
  macros use prebuilt swift-syntax (it downloads the prebuilt into
  `<scratch>/prebuilts`). A first from-source macOS attempt passed the flag
  to `swift build` only; the scratch still contained `prebuilts/` and the run
  was effectively a second prebuilt run (clean 68.988 s, no-change 4.751 s).
  It is **discarded** (kept in the raw outputs below). `bin/bench-rebuild`
  now passes `CUMULUS_BENCH_BUILD_FLAGS` to the untimed resolve as well
  (`swift package resolve` accepts both `--disable-experimental-prebuilts`
  and `--build-system native`).
- **Prebuilts honoured (evidence).** macOS, default flags: 0
  `SwiftSyntax*.build` intermediates, `prebuilts/swift-syntax/602.0.0/…`
  present; `--disable-experimental-prebuilts`: 9 `SwiftSyntax*.build`
  directories and no `prebuilts/`. Linux, default flags: `prebuilts/swift-syntax`
  present, 11 `SwiftSyntax*.build` directories but **0** `.o` files in them;
  `--disable-experimental-prebuilts`: 20 directories, 127 `.o` files, no
  `prebuilts/`. On Linux the prebuilt is downloaded during the untimed
  resolve, so it never enters a clean number. (The `prebuilts/…` directory alone is
  not proof — SwiftPM creates it even when no prebuilt exists; the `.o` counts
  are the evidence. ADR 0017 § How to verify a prebuilt is actually used.)
- **Settling.** Every run started once the host's 1-minute load average was
  below 5 (the 5- and 15-minute averages had not settled — typically ~9–14 —
  so these are no more settled than the M0-close rows). macOS and container
  runs were sequential and never overlapped. Load before → after is given per
  row; the "after" 1-minute figure is the bench's own load settling out.
  Linux HEAD rows 2 and 4 (the second run of each prebuilt/source pair)
  are the exception to the below-5 start: they began right after the
  preceding run, at container 1-minute load 13.76 and 11.88 respectively.

### With vs without the macro target (`f63c912` → `bcbf938`)

Clean builds, `RUNS=1`, one clean build per cell.

| Subject | Platform | Without (`f63c912`) | With (`bcbf938`) | Delta | Load before → after (without; with) |
|---|---|---|---|---|---|
| `CumulusFixtures` clean | macOS | 60.209 s | 61.843 s | **+1.634 s** | 4.27 8.71 9.23 → 21.66 13.56 11.04; 4.38 8.27 9.41 → 14.20 11.01 10.34 |
| Generated app clean | macOS | 62.679 s | 62.970 s | **+0.291 s** | 4.58 8.14 9.43 → 18.78 11.36 10.53; 4.50 7.76 9.06 → 17.72 11.05 10.21 |
| `CumulusFixtures` clean, pass 1 (without first) | Linux | 228.567 s | 166.408 s | −62.159 s | container 0.77 0.95 1.12; 1.21 5.92 8.01 (UTC) |
| Generated app clean, pass 1 | Linux | 216.595 s | 109.505 s | −107.090 s | container 8.47 14.12 7.95; 12.35 13.38 10.73 before the app build |
| `CumulusFixtures` clean, pass 2 (with first) | Linux | 146.297 s | 139.122 s | −7.175 s | container 2.73 9.58 11.54; 2.37 8.80 11.16 |
| Generated app clean, pass 2 | Linux | 171.629 s | 148.051 s | −23.578 s | container 9.55 12.06 12.23; 9.01 11.78 12.01 before the app build |

macOS: the macro target with prebuilt swift-syntax costs about **+1.6 s**
(fixtures) / **+0.3 s** (generated app) of clean build — both within the
run-to-run spread seen elsewhere in this doc (e.g. 60.2 s and 61.8 s here vs
68–71 s for the same target at HEAD in the next section), so the honest
statement is "no measurable clean-build cost with prebuilts", not "+1.6 s".
Linux: the clean build moved by −7 s to −107 s *in the direction of the
with-macro commit being faster*, in both orders, i.e. the noise (the doc's
§ Baseline already records ±25% settled-host swings; here the same commit
ranged 146–229 s for `f63c912` and 139–166 s for `bcbf938`) dwarfs any macro delta. **No Linux clean-build delta is
resolvable from these runs**; reported as measured, not budgeted. The
generated-app delta includes the one `@Model` use in `AppTemplate`.

Warm rebuilds in the same pair (macOS, `RUNS=1`, steady-state no-change /
template edit / Swift edit, medians of two samples): without 2.827 / 3.103 /
3.1445 s; with 3.708 / 4.194 / 4.086 s — the macro target adds about
**+0.9 s to every warm rebuild on macOS**, including a no-change one and a
Swift edit that never touches a model. Linux (native) does not show it
consistently: no-change 1.463 → 1.319 s (pass 1), 0.845 → 1.557 s (pass 2).

### Current cost on this branch — prebuilt vs from-source swift-syntax

Default `RUNS=3` (six samples per edit case). Marginal = `model edit` median
− `swift edit` median. Seconds.

| Platform / run | Flags | Clean | No-change warm-up | No-change (steady) | Template edit | Swift edit | **Model edit** | **Model marginal** | Load before → after |
|---|---|---|---|---|---|---|---|---|---|
| macOS run 1 | none (prebuilt) | 70.669 | 5.862 | 4.298 | 4.5655 | 4.325 | **4.8615** | **0.5365** | 4.89 8.52 9.32 → 12.95 15.23 12.31 |
| macOS run 1 | `--disable-experimental-prebuilts` | 82.391 | 5.809 | 5.337 | 3.9105 | 3.867 | **4.1665** | **0.2995** | 4.42 12.98 12.94 → 13.84 18.49 15.60 |
| macOS run 2 (source first) | `--disable-experimental-prebuilts` | 81.337 | 5.793 | 4.717 | 4.13 | 3.9305 | **4.224** | **0.2935** | 4.43 12.21 13.52 → 16.11 18.49 16.16 |
| macOS run 2 | none (prebuilt) | 68.054 | 6.138 | 4.735 | 4.3395 | 4.471 | **4.6** | **0.129** | 4.79 12.89 14.27 → 12.94 17.97 16.46 |
| macOS, native build system | `--build-system native` | 89.799 | 6.596 | 1.146 | 1.6825 | 1.5385 | **1.8395** | **0.301** | 4.86 9.28 12.33 → 22.38 17.66 15.34 |
| macOS, native build system | `--build-system native --disable-experimental-prebuilts` | 110.909 | 6.160 | 1.060 | 1.404 | 1.354 | **1.6335** | **0.2795** | 4.55 11.44 13.18 → 26.33 21.84 17.33 |
| Linux run 1 | none (prebuilt) | 140.595 | 6.406 | 1.253 | 1.8485 | 1.916 | **2.419** | **0.503** | container 6.17 12.80 11.43 (14:08 UTC); host 4.90 10.62 13.23 |
| Linux run 1 | `--disable-experimental-prebuilts` | 134.649 | 4.133 | 0.523 | 0.8125 | 0.7795 | **1.0355** | **0.256** | after the prebuilt run: container 13.76 15.61 12.94 (14:12 UTC) |
| Linux run 2 (source first) | `--disable-experimental-prebuilts` | 172.029 | 6.812 | 0.865 | 1.4425 | 1.547 | **2.0295** | **0.4825** | container 2.71 9.91 11.72 (14:18 UTC); host 4.21 9.90 12.29 |
| Linux run 2 | none (prebuilt) | 148.511 | 5.886 | 0.888 | 1.357 | 1.212 | **1.2885** | **0.0765** | after the source run: container 11.88 14.00 13.17 (14:22 UTC) |

(`--build-system native` rows: the bench footer still prints the toolchain
*default* build system — `swiftbuild` — as before; the `build flags:` footer
line carries the override.)

Findings:

- **Model-edit marginal cost: 0.13–0.54 s on macOS, 0.08–0.50 s on Linux** —
  against the budgeted ≤ 2.0 s. The absolute model-edit median is 4.2–4.9 s
  on macOS (ceiling 10 s). Caveat, as the Swift-edit case is
  whitespace and the model-edit case is semantic: the marginal figure also
  contains any dependent recompile inside the target that a semantic change
  causes, so it is an upper bound on the macro's own cost.
- **Clean-build cost of compiling swift-syntax from source (macOS):**
  +11.7 s (82.391 vs 70.669) and +13.3 s (81.337 vs 68.054) over the
  prebuilt path (native build system: +21.1 s). That is the cost the
  prebuilt binary avoids; Linux's clean builds (134.6–172.0 s from source,
  140.6–148.5 s prebuilt) are not separable at this noise.
- **Sanity:** the template-edit and Swift-edit medians at HEAD (macOS
  4.34–4.57 s and 4.33–4.47 s prebuilt) sit about 1 s above the M0-close
  figures (3.43 s / 3.43 s) — the same ≈ +0.9 s the with/without pair shows
  on `bcbf938` over `f63c912`, i.e. it arrived with the macro target, not
  with the model-edit scenario.

### The ADR 0013 "+2 s per warm rebuild with prebuilts" claim

The spike's claim: ≈ 6 s warm rebuilds with prebuilt swift-syntax vs ≈ 4 s
without the macro and ≈ 4 s with swift-syntax from source (macOS,
`swiftbuild`). Decision rule, fixed before the runs: **reproduced** if the
prebuilt run's steady-state no-change exceeds the from-source run's by ≥ 1.0
s; **refuted** if the two agree within 0.3 s; otherwise inconclusive — re-run.

| | macOS run 1 | macOS run 2 | Linux run 1 | Linux run 2 |
|---|---|---|---|---|
| prebuilt − from-source, steady no-change | −1.039 s | +0.018 s | +0.730 s | +0.023 s |
| rule | inconclusive | refuted | inconclusive | refuted |

**Verdict: the +2 s is not reproduced — refuted as stated** (the largest
prebuilt-over-source gap in any bench pair is +0.73 s, and the two re-runs
agree to 0.02 s). Two smaller effects are real and are reported rather than
folded into that verdict:

1. **The macro target adds ≈ +0.9 s to every warm macOS rebuild** (pair
   above; about +1 s at HEAD vs M0 close), present in both prebuilt and
   from-source runs.
2. **Prebuilt is a little slower than from-source on no-change rebuilds in
   interleaved A/B runs** (8 rounds each, alternating, on the kept scratch
   directories of run 2; median of 8): macOS 4.0625 s vs 3.387 s (+0.676 s,
   prebuilt slower in 8/8 rounds); Linux run 1 0.9555 s vs 0.58 s (+0.38 s,
   7/8) and run 2 1.0135 s vs 0.5555 s (+0.458 s, 8/8). Round 1 in each
   Linux set is a ~4–6 s warm-up outlier and is kept in the medians.

**Cause: not isolated.** What the logs rule out: (a) re-linking the macro
plugin each build — a Linux no-change build rewrites only `.lock` and
`build.db` in both modes; on macOS both modes rewrite the same set (plugin
cache, `CompilationCache`, `build.db`, SDK stat cache), prebuilt no more
than from-source; (b) persistent manifest re-evaluation — the first
`-v` build in a prebuilt scratch re-compiles all 35 package manifests
(macOS and Linux; `Build of target … complete! (2.68s)` vs `(0.45s)`), but
repeated `-v` builds do not (0 manifest compiles, 6-line logs on Linux);
(c) the build system — with `--build-system native` on macOS the gap is
+0.086 s on no-change (1.146 vs 1.060) and +0.02 on the model marginal, and
Linux (native by default) shows +0.4 s in the A/B, so the sub-second gap is
not specific to `swiftbuild`. SwiftPM's own `Build complete!` figures for
repeated no-change builds overlap between modes (1.08/1.76 s prebuilt,
1.57/0.90 s source, Linux), so the residual ≈ 0.4–0.7 s is wall-clock
outside the part SwiftPM times (process startup / prebuilt module
validation are candidates; nothing here proves either). Not fixing it is
deliberate: the issue's out-of-scope clause leaves macro and plugin
performance to #10, and the amount is far below the budget. Owner: #10
(plugin/build incrementality) — the residual +0.4–0.7 s is within budget
and unexplained.

### Budget check and criterion 5

| Budget | Measured | Result |
|---|---|---|
| model-edit marginal ≤ 2.0 s (dev Mac) | 0.13–0.54 s (macOS, all runs); 0.30 s native | within |
| macro clean delta ≤ 10 s (dev Mac, prebuilt) | +1.6 s (fixtures), +0.3 s (generated app) | within |
| absolute model-edit median ≤ 10 s | 4.2–4.9 s (swiftbuild), 1.6–1.8 s (native) | within |

**No issue filed** for evaluating the prebuilt swift-syntax binary: the
prebuilt clean delta (+1.6 s) is far below the 10 s budget, and prebuilts
are honoured on both platforms (macOS: 0 `SwiftSyntax*.build`
intermediates; Linux: 0 compiled `SwiftSyntax*` objects). The from-source
cost (+11.7 s, +13.3 s) would breach 10 s, which is why the budget applies to
the *prebuilt* path and why a toolchain that stops honouring
`--enable-experimental-prebuilts` (the default) would be the trigger to
revisit.

### Reproduce

See § How to reproduce (the pair-of-commits and prebuilts-off recipes).

### Raw outputs

Linux outputs have the tar `LIBARCHIVE.xattr` warnings and `cumulus new`
`create …` lines stripped; everything else is verbatim. The generated-app
Linux build prints only the wall seconds (`time` output).

<details>
<summary>Pair, macOS, `CumulusFixtures` @ f63c912 (without)</summary>

```
### fixtures f63c912 macos
uptime before:  8:37  up 12 days, 12:33, 8 users, load averages: 4.27 8.71 9.23
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)              60.209s
== no-op rebuild ==
no-change rebuild (first, warm-up)          3.072s
no-change rebuild                           2.827s
== template edit ==
one-char template edit -> rebuilt [1]       3.102s
template restored -> rebuilt [1]            3.104s
== swift edit ==
one-char swift edit -> rebuilt [1]          3.199s
swift restored -> rebuilt [1]               3.090s
== summary ==
template edit                  median    3.103s  min    3.102s
swift edit                     median   3.1445s  min    3.090s
== footer ==
toolchain: swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
build system: swiftbuild (toolchain default)
os: Darwin 27.0
hardware: arm64, 10 cores, Apple M4
Bench complete.
uptime after:  8:38  up 12 days, 12:35, 8 users, load averages: 21.66 13.56 11.04
```

</details>

<details>
<summary>Pair, macOS, `CumulusFixtures` @ bcbf938 (with)</summary>

```
### fixtures bcbf938 macos
uptime before:  8:48  up 12 days, 12:45, 8 users, load averages: 4.38 8.27 9.41
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)              61.843s
== no-op rebuild ==
no-change rebuild (first, warm-up)          3.916s
no-change rebuild                           3.708s
== template edit ==
one-char template edit -> rebuilt [1]       4.233s
template restored -> rebuilt [1]            4.155s
== swift edit ==
one-char swift edit -> rebuilt [1]          4.116s
swift restored -> rebuilt [1]               4.056s
== summary ==
template edit                  median    4.194s  min    4.155s
swift edit                     median    4.086s  min    4.056s
== footer ==
toolchain: swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
build system: swiftbuild (toolchain default)
os: Darwin 27.0
hardware: arm64, 10 cores, Apple M4
Bench complete.
uptime after:  8:50  up 12 days, 12:47, 8 users, load averages: 14.20 11.01 10.34
```

</details>

<details>
<summary>Pair, macOS, generated app @ f63c912 (without)</summary>

```
### app f63c912 macos
uptime before:  8:43  up 12 days, 12:40, 8 users, load averages: 4.90 9.18 9.90
swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
uptime before build:  8:45  up 12 days, 12:42, 8 users, load averages: 4.58 8.14 9.43
[2961 / 2962] App-product
Build complete! (59.88 sec)
app clean build: 62.679s
uptime after:  8:46  up 12 days, 12:43, 8 users, load averages: 18.78 11.36 10.53
```

</details>

<details>
<summary>Pair, macOS, generated app @ bcbf938 (with)</summary>

```
### app bcbf938 macos
uptime before:  8:52  up 12 days, 12:49, 8 users, load averages: 4.99 8.64 9.49
swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
uptime before build:  8:54  up 12 days, 12:51, 8 users, load averages: 4.50 7.76 9.06
[3013 / 3014] App-product
Build complete! (59.35 sec)
app clean build: 62.970s
uptime after:  8:55  up 12 days, 12:52, 8 users, load averages: 17.72 11.05 10.21
```

</details>

<details>
<summary>Pair, Linux pass 1 @ f63c912 (without; fixtures then generated app)</summary>

```
### linux f63c912
host uptime before:  9:42  up 12 days, 13:39, 8 users, load averages: 4.58 13.93 14.85
container uptime (UTC) before: 13:42  13:42:47 up 7 days, 18:02,  0 user,  load average: 0.77, 0.95, 1.12
Swift version 6.2.4 (swift-6.2.4-RELEASE)
Target: aarch64-unknown-linux-gnu
##### fixtures bench f63c912
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             228.567s
== no-op rebuild ==
no-change rebuild (first, warm-up)          8.349s
no-change rebuild                           1.463s
== template edit ==
one-char template edit -> rebuilt [1]       1.643s
template restored -> rebuilt [1]            1.515s
== swift edit ==
one-char swift edit -> rebuilt [1]          1.236s
swift restored -> rebuilt [1]               4.160s
== summary ==
template edit                  median    1.579s  min    1.515s
swift edit                     median    2.698s  min    1.236s
== footer ==
toolchain: Swift version 6.2.4 (swift-6.2.4-RELEASE)
build system: native (toolchain default)
os: Linux Ubuntu 24.04.5 LTS
hardware: aarch64, 10 cores, unknown
Bench complete.
container uptime (UTC) after fixtures: 13:47  13:47:35 up 7 days, 18:07,  0 user,  load average: 19.06, 16.94, 8.23
##### generated app f63c912
container uptime (UTC) before app build: 13:48  13:48:56 up 7 days, 18:09,  0 user,  load average: 8.47, 14.12, 7.95
generated app clean build (f63c912):
216.595
container uptime (UTC) after: 13:52  13:52:32 up 7 days, 18:12,  0 user,  load average: 24.50, 20.07, 11.60
host uptime after:  9:52  up 12 days, 13:49, 8 users, load averages: 22.68 22.92 19.09
```

</details>

<details>
<summary>Pair, Linux pass 1 @ bcbf938 (with)</summary>

```
### linux bcbf938
host uptime before:  9:59  up 12 days, 13:56, 8 users, load averages: 4.50 9.92 14.03
container uptime (UTC) before: 13:59  13:59:59 up 7 days, 18:20,  0 user,  load average: 1.21, 5.92, 8.01
Swift version 6.2.4 (swift-6.2.4-RELEASE)
Target: aarch64-unknown-linux-gnu
##### fixtures bench bcbf938
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             166.408s
== no-op rebuild ==
no-change rebuild (first, warm-up)          5.865s
no-change rebuild                           1.319s
== template edit ==
one-char template edit -> rebuilt [1]       1.976s
template restored -> rebuilt [1]            1.688s
== swift edit ==
one-char swift edit -> rebuilt [1]          2.059s
swift restored -> rebuilt [1]               1.897s
== summary ==
template edit                  median    1.832s  min    1.688s
swift edit                     median    1.978s  min    1.897s
== footer ==
toolchain: Swift version 6.2.4 (swift-6.2.4-RELEASE)
build system: native (toolchain default)
os: Linux Ubuntu 24.04.5 LTS
hardware: aarch64, 10 cores, unknown
Bench complete.
container uptime (UTC) after fixtures: 14:03  14:03:48 up 7 days, 18:23,  0 user,  load average: 22.79, 14.94, 11.04
##### generated app bcbf938
container uptime (UTC) before app build: 14:04  14:04:45 up 7 days, 18:24,  0 user,  load average: 12.35, 13.38, 10.73
generated app clean build (bcbf938):
109.505
container uptime (UTC) after: 14:06  14:06:35 up 7 days, 18:26,  0 user,  load average: 24.16, 17.55, 12.55
host uptime after: 10:06  up 12 days, 14:03, 8 users, load averages: 15.45 14.29 14.75
```

</details>

<details>
<summary>Pair, Linux pass 2 @ bcbf938 (with first)</summary>

```
### linux bcbf938
host uptime before: 10:45  up 12 days, 14:42, 8 users, load averages: 4.77 12.41 15.16
container uptime (UTC) before: 14:45  14:45:36 up 7 days, 19:05,  0 user,  load average: 2.37, 8.80, 11.16
Swift version 6.2.4 (swift-6.2.4-RELEASE)
Target: aarch64-unknown-linux-gnu
##### fixtures bench bcbf938
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             139.122s
== no-op rebuild ==
no-change rebuild (first, warm-up)          8.147s
no-change rebuild                           1.557s
== template edit ==
one-char template edit -> rebuilt [1]       2.105s
template restored -> rebuilt [1]            2.041s
== swift edit ==
one-char swift edit -> rebuilt [1]          2.728s
swift restored -> rebuilt [1]               2.018s
== summary ==
template edit                  median    2.073s  min    2.041s
swift edit                     median    2.373s  min    2.018s
== footer ==
toolchain: Swift version 6.2.4 (swift-6.2.4-RELEASE)
build system: native (toolchain default)
os: Linux Ubuntu 24.04.5 LTS
hardware: aarch64, 10 cores, unknown
Bench complete.
container uptime (UTC) after fixtures: 14:48  14:48:54 up 7 days, 19:09,  0 user,  load average: 16.18, 13.36, 12.50
##### generated app bcbf938
container uptime (UTC) before app build: 14:49  14:49:54 up 7 days, 19:10,  0 user,  load average: 9.01, 11.78, 12.01
generated app clean build (bcbf938):
148.051
container uptime (UTC) after: 14:52  14:52:22 up 7 days, 19:12,  0 user,  load average: 21.72, 16.31, 13.69
host uptime after: 10:52  up 12 days, 14:49, 8 users, load averages: 14.79 13.84 14.77
```

</details>

<details>
<summary>Pair, Linux pass 2 @ f63c912 (without)</summary>

```
### linux f63c912
host uptime before: 10:55  up 12 days, 14:52, 8 users, load averages: 4.87 9.62 12.78
container uptime (UTC) before: 14:55  14:55:46 up 7 days, 19:15,  0 user,  load average: 2.73, 9.58, 11.54
Swift version 6.2.4 (swift-6.2.4-RELEASE)
Target: aarch64-unknown-linux-gnu
##### fixtures bench f63c912
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             146.297s
== no-op rebuild ==
no-change rebuild (first, warm-up)          5.763s
no-change rebuild                           0.845s
== template edit ==
one-char template edit -> rebuilt [1]       2.084s
template restored -> rebuilt [1]            1.286s
== swift edit ==
one-char swift edit -> rebuilt [1]          1.373s
swift restored -> rebuilt [1]               1.365s
== summary ==
template edit                  median    1.685s  min    1.286s
swift edit                     median    1.369s  min    1.365s
== footer ==
toolchain: Swift version 6.2.4 (swift-6.2.4-RELEASE)
build system: native (toolchain default)
os: Linux Ubuntu 24.04.5 LTS
hardware: aarch64, 10 cores, unknown
Bench complete.
container uptime (UTC) after fixtures: 14:59  14:59:06 up 7 days, 19:19,  0 user,  load average: 17.20, 13.66, 12.72
##### generated app f63c912
container uptime (UTC) before app build: 15:00  15:00:10 up 7 days, 19:20,  0 user,  load average: 9.55, 12.06, 12.23
generated app clean build (f63c912):
171.629
container uptime (UTC) after: 15:03  15:03:02 up 7 days, 19:23,  0 user,  load average: 20.75, 16.29, 13.83
host uptime after: 11:03  up 12 days, 15 hrs, 8 users, load averages: 25.25 18.35 15.44
```

</details>

<details>
<summary>HEAD, macOS run 1, prebuilt</summary>

```
### head prebuilt macos
uptime before:  8:57  up 12 days, 12:54, 8 users, load averages: 4.89 8.52 9.32
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)              70.669s
== no-op rebuild ==
no-change rebuild (first, warm-up)          5.862s
no-change rebuild                           4.298s
== template edit ==
one-char template edit -> rebuilt [1]       4.719s
template restored -> rebuilt [1]            4.251s
one-char template edit -> rebuilt [2]       4.712s
template restored -> rebuilt [2]            4.444s
one-char template edit -> rebuilt [3]       4.687s
template restored -> rebuilt [3]            4.393s
== swift edit ==
one-char swift edit -> rebuilt [1]          4.421s
swift restored -> rebuilt [1]               4.268s
one-char swift edit -> rebuilt [2]          4.119s
swift restored -> rebuilt [2]               4.247s
one-char swift edit -> rebuilt [3]          4.382s
swift restored -> rebuilt [3]               4.694s
== model edit ==
one-field model edit -> rebuilt [1]         5.109s
model restored -> rebuilt [1]               5.030s
one-field model edit -> rebuilt [2]         4.613s
model restored -> rebuilt [2]               4.864s
one-field model edit -> rebuilt [3]         4.423s
model restored -> rebuilt [3]               4.859s
== summary ==
template edit                  median   4.5655s  min    4.251s
swift edit                     median    4.325s  min    4.119s
model edit                     median   4.8615s  min    4.423s
== footer ==
toolchain: swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
build system: swiftbuild (toolchain default)
build flags: none
os: Darwin 27.0
hardware: arm64, 10 cores, Apple M4
Bench complete.
uptime after:  9:00  up 12 days, 12:57, 8 users, load averages: 12.95 15.23 12.31
```

</details>

<details>
<summary>HEAD, macOS run 1, from source (flag reaches resolve)</summary>

```
### head from-source macos
uptime before:  9:07  up 12 days, 13:04, 8 users, load averages: 4.42 12.98 12.94
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)              82.391s
== no-op rebuild ==
no-change rebuild (first, warm-up)          5.809s
no-change rebuild                           5.337s
== template edit ==
one-char template edit -> rebuilt [1]       4.295s
template restored -> rebuilt [1]            3.768s
one-char template edit -> rebuilt [2]       3.925s
template restored -> rebuilt [2]            3.816s
one-char template edit -> rebuilt [3]       3.984s
template restored -> rebuilt [3]            3.896s
== swift edit ==
one-char swift edit -> rebuilt [1]          3.752s
swift restored -> rebuilt [1]               3.950s
one-char swift edit -> rebuilt [2]          3.898s
swift restored -> rebuilt [2]               4.401s
one-char swift edit -> rebuilt [3]          3.836s
swift restored -> rebuilt [3]               3.802s
== model edit ==
one-field model edit -> rebuilt [1]         4.231s
model restored -> rebuilt [1]               4.152s
one-field model edit -> rebuilt [2]         4.277s
model restored -> rebuilt [2]               4.181s
one-field model edit -> rebuilt [3]         4.152s
model restored -> rebuilt [3]               4.107s
== summary ==
template edit                  median   3.9105s  min    3.768s
swift edit                     median    3.867s  min    3.752s
model edit                     median   4.1665s  min    4.107s
== footer ==
toolchain: swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
build system: swiftbuild (toolchain default)
build flags: --disable-experimental-prebuilts
os: Darwin 27.0
hardware: arm64, 10 cores, Apple M4
Bench complete.
uptime after:  9:10  up 12 days, 13:07, 8 users, load averages: 13.84 18.49 15.60
```

</details>

<details>
<summary>DISCARDED: HEAD, macOS from-source attempt 1 (flag did not reach resolve; scratch still held prebuilts/)</summary>

```
### head from-source macos
uptime before:  9:02  up 12 days, 12:59, 8 users, load averages: 4.87 11.48 11.20
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)              68.988s
== no-op rebuild ==
no-change rebuild (first, warm-up)          5.235s
no-change rebuild                           4.751s
== template edit ==
one-char template edit -> rebuilt [1]       3.813s
template restored -> rebuilt [1]            3.592s
one-char template edit -> rebuilt [2]       3.835s
template restored -> rebuilt [2]            3.563s
one-char template edit -> rebuilt [3]       3.700s
template restored -> rebuilt [3]            3.723s
== swift edit ==
one-char swift edit -> rebuilt [1]          3.503s
swift restored -> rebuilt [1]               4.012s
one-char swift edit -> rebuilt [2]          3.577s
swift restored -> rebuilt [2]               3.549s
one-char swift edit -> rebuilt [3]          3.652s
swift restored -> rebuilt [3]               3.708s
== model edit ==
one-field model edit -> rebuilt [1]         3.791s
model restored -> rebuilt [1]               3.886s
one-field model edit -> rebuilt [2]         3.697s
model restored -> rebuilt [2]               3.962s
one-field model edit -> rebuilt [3]         3.867s
model restored -> rebuilt [3]               3.683s
== summary ==
template edit                  median   3.7115s  min    3.563s
swift edit                     median   3.6145s  min    3.503s
model edit                     median    3.829s  min    3.683s
== footer ==
toolchain: swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
build system: swiftbuild (toolchain default)
build flags: --disable-experimental-prebuilts
os: Darwin 27.0
hardware: arm64, 10 cores, Apple M4
Bench complete.
uptime after:  9:05  up 12 days, 13:02, 8 users, load averages: 18.11 19.29 14.80
```

</details>

<details>
<summary>HEAD, macOS run 2, from source (first)</summary>

```
### head from-source macos (rerun, source first)
uptime before:  9:13  up 12 days, 13:10, 8 users, load averages: 4.43 12.21 13.52
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)              81.337s
== no-op rebuild ==
no-change rebuild (first, warm-up)          5.793s
no-change rebuild                           4.717s
== template edit ==
one-char template edit -> rebuilt [1]       4.183s
template restored -> rebuilt [1]            4.651s
one-char template edit -> rebuilt [2]       4.077s
template restored -> rebuilt [2]            3.985s
one-char template edit -> rebuilt [3]       4.195s
template restored -> rebuilt [3]            4.007s
== swift edit ==
one-char swift edit -> rebuilt [1]          3.806s
swift restored -> rebuilt [1]               4.022s
one-char swift edit -> rebuilt [2]          3.785s
swift restored -> rebuilt [2]               4.212s
one-char swift edit -> rebuilt [3]          3.938s
swift restored -> rebuilt [3]               3.923s
== model edit ==
one-field model edit -> rebuilt [1]         4.251s
model restored -> rebuilt [1]               4.006s
one-field model edit -> rebuilt [2]         4.197s
model restored -> rebuilt [2]               4.037s
one-field model edit -> rebuilt [3]         4.259s
model restored -> rebuilt [3]               4.666s
== summary ==
template edit                  median     4.13s  min    3.985s
swift edit                     median   3.9305s  min    3.785s
model edit                     median    4.224s  min    4.006s
== footer ==
toolchain: swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
build system: swiftbuild (toolchain default)
build flags: --disable-experimental-prebuilts
os: Darwin 27.0
hardware: arm64, 10 cores, Apple M4
Bench complete.
uptime after:  9:17  up 12 days, 13:13, 8 users, load averages: 16.11 18.49 16.16
```

</details>

<details>
<summary>HEAD, macOS run 2, prebuilt</summary>

```
### head prebuilt macos (rerun)
uptime before:  9:19  up 12 days, 13:16, 8 users, load averages: 4.79 12.89 14.27
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)              68.054s
== no-op rebuild ==
no-change rebuild (first, warm-up)          6.138s
no-change rebuild                           4.735s
== template edit ==
one-char template edit -> rebuilt [1]       4.454s
template restored -> rebuilt [1]            4.427s
one-char template edit -> rebuilt [2]       4.334s
template restored -> rebuilt [2]            4.345s
one-char template edit -> rebuilt [3]       4.082s
template restored -> rebuilt [3]            4.200s
== swift edit ==
one-char swift edit -> rebuilt [1]          4.133s
swift restored -> rebuilt [1]               4.589s
one-char swift edit -> rebuilt [2]          4.615s
swift restored -> rebuilt [2]               4.539s
one-char swift edit -> rebuilt [3]          4.206s
swift restored -> rebuilt [3]               4.403s
== model edit ==
one-field model edit -> rebuilt [1]         4.839s
model restored -> rebuilt [1]               4.457s
one-field model edit -> rebuilt [2]         4.529s
model restored -> rebuilt [2]               4.671s
one-field model edit -> rebuilt [3]         4.499s
model restored -> rebuilt [3]               4.690s
== summary ==
template edit                  median   4.3395s  min    4.082s
swift edit                     median    4.471s  min    4.133s
model edit                     median      4.6s  min    4.457s
== footer ==
toolchain: swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
build system: swiftbuild (toolchain default)
build flags: none
os: Darwin 27.0
hardware: arm64, 10 cores, Apple M4
Bench complete.
uptime after:  9:22  up 12 days, 13:19, 8 users, load averages: 12.94 17.97 16.46
```

</details>

<details>
<summary>HEAD, macOS, interleaved no-change A/B (run 2 scratch directories)</summary>

```
### interleaved no-change A/B (pre2 vs src2), seconds
uptime before:  9:24  up 12 days, 13:21, 8 users, load averages: 4.40 13.55 14.91
round 1  prebuilt 10.046  source 4.879
round 2  prebuilt 3.883  source 3.212
round 3  prebuilt 4.277  source 3.315
round 4  prebuilt 5.155  source 3.547
round 5  prebuilt 3.893  source 3.451
round 6  prebuilt 3.961  source 3.381
round 7  prebuilt 3.807  source 3.278
round 8  prebuilt 4.164  source 3.393
uptime after:  9:25  up 12 days, 13:22, 8 users, load averages: 4.44 11.86 14.18
```

</details>

<details>
<summary>HEAD, macOS, prebuilts evidence (SwiftSyntax intermediates; the first two entries are from the discarded attempt-1 scratch, the third is the valid from-source scratch)</summary>

```
### evidence pre
SwiftSyntax*.swiftmodule/build dirs in scratch:       11
### evidence src
SwiftSyntax*.swiftmodule/build dirs in scratch:       11
### evidence src (rerun)
prebuilts dir present: ls: .build/bench-src/prebuilts: No such file or directory
SwiftSyntax*.build dirs:        9
```

</details>

<details>
<summary>HEAD, macOS, native build system, prebuilt</summary>

```
### head prebuilt macos NATIVE
uptime before:  9:31  up 12 days, 13:28, 8 users, load averages: 4.86 9.28 12.33
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)              89.799s
== no-op rebuild ==
no-change rebuild (first, warm-up)          6.596s
no-change rebuild                           1.146s
== template edit ==
one-char template edit -> rebuilt [1]       1.603s
template restored -> rebuilt [1]            1.700s
one-char template edit -> rebuilt [2]       1.665s
template restored -> rebuilt [2]            1.520s
one-char template edit -> rebuilt [3]       1.723s
template restored -> rebuilt [3]            1.920s
== swift edit ==
one-char swift edit -> rebuilt [1]          1.548s
swift restored -> rebuilt [1]               1.501s
one-char swift edit -> rebuilt [2]          1.753s
swift restored -> rebuilt [2]               1.529s
one-char swift edit -> rebuilt [3]          1.562s
swift restored -> rebuilt [3]               1.433s
== model edit ==
one-field model edit -> rebuilt [1]         1.704s
model restored -> rebuilt [1]               1.663s
one-field model edit -> rebuilt [2]         2.129s
model restored -> rebuilt [2]               1.914s
one-field model edit -> rebuilt [3]         1.788s
model restored -> rebuilt [3]               1.891s
== summary ==
template edit                  median   1.6825s  min    1.520s
swift edit                     median   1.5385s  min    1.433s
model edit                     median   1.8395s  min    1.663s
== footer ==
toolchain: swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
build system: swiftbuild (toolchain default)
build flags: --build-system native
os: Darwin 27.0
hardware: arm64, 10 cores, Apple M4
Bench complete.
uptime after:  9:33  up 12 days, 13:30, 8 users, load averages: 22.38 17.66 15.34
```

</details>

<details>
<summary>HEAD, macOS, native build system, from source</summary>

```
### head from-source macos NATIVE
uptime before:  9:36  up 12 days, 13:33, 8 users, load averages: 4.55 11.44 13.18
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             110.909s
== no-op rebuild ==
no-change rebuild (first, warm-up)          6.160s
no-change rebuild                           1.060s
== template edit ==
one-char template edit -> rebuilt [1]       1.580s
template restored -> rebuilt [1]            1.782s
one-char template edit -> rebuilt [2]       1.396s
template restored -> rebuilt [2]            1.391s
one-char template edit -> rebuilt [3]       1.412s
template restored -> rebuilt [3]            1.326s
== swift edit ==
one-char swift edit -> rebuilt [1]          1.315s
swift restored -> rebuilt [1]               1.379s
one-char swift edit -> rebuilt [2]          1.506s
swift restored -> rebuilt [2]               1.329s
one-char swift edit -> rebuilt [3]          1.427s
swift restored -> rebuilt [3]               1.292s
== model edit ==
one-field model edit -> rebuilt [1]         1.683s
model restored -> rebuilt [1]               1.603s
one-field model edit -> rebuilt [2]         1.529s
model restored -> rebuilt [2]               1.720s
one-field model edit -> rebuilt [3]         1.664s
model restored -> rebuilt [3]               1.586s
== summary ==
template edit                  median    1.404s  min    1.326s
swift edit                     median    1.354s  min    1.292s
model edit                     median   1.6335s  min    1.529s
== footer ==
toolchain: swift-driver version: 1.168.6 Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)
build system: swiftbuild (toolchain default)
build flags: --build-system native --disable-experimental-prebuilts
os: Darwin 27.0
hardware: arm64, 10 cores, Apple M4
Bench complete.
uptime after:  9:39  up 12 days, 13:36, 8 users, load averages: 26.33 21.84 17.33
```

</details>

<details>
<summary>HEAD, Linux run 1 (prebuilt, then from source, evidence, A/B)</summary>

```
### linux head
host uptime before: 10:08  up 12 days, 14:05, 8 users, load averages: 4.90 10.62 13.23
container uptime (UTC) before: 14:08  14:08:39 up 7 days, 18:28,  0 user,  load average: 6.17, 12.80, 11.43
Swift version 6.2.4 (swift-6.2.4-RELEASE)
Target: aarch64-unknown-linux-gnu
##### head PREBUILT
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             140.595s
== no-op rebuild ==
no-change rebuild (first, warm-up)          6.406s
no-change rebuild                           1.253s
== template edit ==
one-char template edit -> rebuilt [1]       1.618s
template restored -> rebuilt [1]            1.602s
one-char template edit -> rebuilt [2]       1.890s
template restored -> rebuilt [2]            2.160s
one-char template edit -> rebuilt [3]       1.839s
template restored -> rebuilt [3]            1.858s
== swift edit ==
one-char swift edit -> rebuilt [1]          1.685s
swift restored -> rebuilt [1]               1.919s
one-char swift edit -> rebuilt [2]          2.551s
swift restored -> rebuilt [2]               1.913s
one-char swift edit -> rebuilt [3]          1.653s
swift restored -> rebuilt [3]               2.082s
== model edit ==
one-field model edit -> rebuilt [1]         2.303s
model restored -> rebuilt [1]               2.593s
one-field model edit -> rebuilt [2]         2.535s
model restored -> rebuilt [2]               2.245s
one-field model edit -> rebuilt [3]         1.859s
model restored -> rebuilt [3]               2.692s
== summary ==
template edit                  median   1.8485s  min    1.602s
swift edit                     median    1.916s  min    1.653s
model edit                     median    2.419s  min    1.859s
== footer ==
toolchain: Swift version 6.2.4 (swift-6.2.4-RELEASE)
build system: native (toolchain default)
build flags: none
os: Linux Ubuntu 24.04.5 LTS
hardware: aarch64, 10 cores, unknown
Bench complete.
container uptime (UTC) after prebuilt: 14:12  14:12:32 up 7 days, 18:32,  0 user,  load average: 13.76, 15.61, 12.94
##### head FROM SOURCE
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             134.649s
== no-op rebuild ==
no-change rebuild (first, warm-up)          4.133s
no-change rebuild                           0.523s
== template edit ==
one-char template edit -> rebuilt [1]       1.114s
template restored -> rebuilt [1]            0.993s
one-char template edit -> rebuilt [2]       0.825s
template restored -> rebuilt [2]            0.798s
one-char template edit -> rebuilt [3]       0.800s
template restored -> rebuilt [3]            0.799s
== swift edit ==
one-char swift edit -> rebuilt [1]          0.788s
swift restored -> rebuilt [1]               0.803s
one-char swift edit -> rebuilt [2]          0.805s
swift restored -> rebuilt [2]               0.768s
one-char swift edit -> rebuilt [3]          0.771s
swift restored -> rebuilt [3]               0.758s
== model edit ==
one-field model edit -> rebuilt [1]         1.341s
model restored -> rebuilt [1]               1.018s
one-field model edit -> rebuilt [2]         1.015s
model restored -> rebuilt [2]               1.319s
one-field model edit -> rebuilt [3]         1.053s
model restored -> rebuilt [3]               0.950s
== summary ==
template edit                  median   0.8125s  min    0.798s
swift edit                     median   0.7795s  min    0.758s
model edit                     median   1.0355s  min    0.950s
== footer ==
toolchain: Swift version 6.2.4 (swift-6.2.4-RELEASE)
build system: native (toolchain default)
build flags: --disable-experimental-prebuilts
os: Linux Ubuntu 24.04.5 LTS
hardware: aarch64, 10 cores, unknown
Bench complete.
container uptime (UTC) after source: 14:15  14:15:26 up 7 days, 18:35,  0 user,  load average: 13.71, 16.35, 13.76
##### evidence pre: prebuilts dir / SwiftSyntax*.build dirs (outside prebuilts)
swift-syntax
11
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntaxBuilder.build
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntax509.build
##### evidence src: prebuilts dir / SwiftSyntax*.build dirs (outside prebuilts)
ls: cannot access '.build/bench-src/prebuilts': No such file or directory
20
.build/bench-src/aarch64-unknown-linux-gnu/debug/SwiftSyntaxBuilder.build
.build/bench-src/aarch64-unknown-linux-gnu/debug/SwiftSyntax509.build
##### interleaved no-change A/B (seconds)
round 1  prebuilt 6.281  source 3.965
round 2  prebuilt 0.795  source 0.822
round 3  prebuilt 1.125  source 0.580
round 4  prebuilt 1.196  source 0.580
round 5  prebuilt 1.034  source 0.729
round 6  prebuilt 0.808  source 0.518
round 7  prebuilt 0.877  source 0.510
round 8  prebuilt 0.789  source 0.518
container uptime (UTC) after A/B: 14:15  14:15:47 up 7 days, 18:35,  0 user,  load average: 11.00, 15.57, 13.56
host uptime after: 10:15  up 12 days, 14:12, 8 users, load averages: 12.46 14.03 13.99
```

</details>

<details>
<summary>HEAD, Linux run 2 (from source first, then prebuilt, evidence, A/B, no-change diagnostics)</summary>

```
### linux head rerun
host uptime before: 10:18  up 12 days, 14:15, 8 users, load averages: 4.21 9.90 12.29
container uptime (UTC) before: 14:18  14:18:41 up 7 days, 18:38,  0 user,  load average: 2.71, 9.91, 11.72
##### head FROM SOURCE (rerun, source first)
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             172.029s
== no-op rebuild ==
no-change rebuild (first, warm-up)          6.812s
no-change rebuild                           0.865s
== template edit ==
one-char template edit -> rebuilt [1]       1.463s
template restored -> rebuilt [1]            1.422s
one-char template edit -> rebuilt [2]       1.299s
template restored -> rebuilt [2]            1.111s
one-char template edit -> rebuilt [3]       1.479s
template restored -> rebuilt [3]            1.936s
== swift edit ==
one-char swift edit -> rebuilt [1]          1.217s
swift restored -> rebuilt [1]               1.500s
one-char swift edit -> rebuilt [2]          1.377s
swift restored -> rebuilt [2]               1.594s
one-char swift edit -> rebuilt [3]          1.688s
swift restored -> rebuilt [3]               1.697s
== model edit ==
one-field model edit -> rebuilt [1]         3.072s
model restored -> rebuilt [1]               2.037s
one-field model edit -> rebuilt [2]         1.826s
model restored -> rebuilt [2]               2.022s
one-field model edit -> rebuilt [3]         2.954s
model restored -> rebuilt [3]               1.926s
== summary ==
template edit                  median   1.4425s  min    1.111s
swift edit                     median    1.547s  min    1.217s
model edit                     median   2.0295s  min    1.826s
== footer ==
toolchain: Swift version 6.2.4 (swift-6.2.4-RELEASE)
build system: native (toolchain default)
build flags: --disable-experimental-prebuilts
os: Linux Ubuntu 24.04.5 LTS
hardware: aarch64, 10 cores, unknown
Bench complete.
container uptime (UTC) after source: 14:22  14:22:40 up 7 days, 18:42,  0 user,  load average: 11.88, 14.00, 13.17
##### head PREBUILT (rerun)
== resolve (untimed) ==
== clean build ==
clean build (CumulusFixtures)             148.511s
== no-op rebuild ==
no-change rebuild (first, warm-up)          5.886s
no-change rebuild                           0.888s
== template edit ==
one-char template edit -> rebuilt [1]       1.347s
template restored -> rebuilt [1]            1.171s
one-char template edit -> rebuilt [2]       1.097s
template restored -> rebuilt [2]            1.367s
one-char template edit -> rebuilt [3]       1.375s
template restored -> rebuilt [3]            1.647s
== swift edit ==
one-char swift edit -> rebuilt [1]          1.450s
swift restored -> rebuilt [1]               1.395s
one-char swift edit -> rebuilt [2]          1.161s
swift restored -> rebuilt [2]               1.232s
one-char swift edit -> rebuilt [3]          1.136s
swift restored -> rebuilt [3]               1.192s
== model edit ==
one-field model edit -> rebuilt [1]         1.101s
model restored -> rebuilt [1]               1.324s
one-field model edit -> rebuilt [2]         1.253s
model restored -> rebuilt [2]               1.603s
one-field model edit -> rebuilt [3]         1.459s
model restored -> rebuilt [3]               1.133s
== summary ==
template edit                  median    1.357s  min    1.097s
swift edit                     median    1.212s  min    1.136s
model edit                     median   1.2885s  min    1.101s
== footer ==
toolchain: Swift version 6.2.4 (swift-6.2.4-RELEASE)
build system: native (toolchain default)
build flags: none
os: Linux Ubuntu 24.04.5 LTS
hardware: aarch64, 10 cores, unknown
Bench complete.
container uptime (UTC) after prebuilt: 14:26  14:26:08 up 7 days, 18:46,  0 user,  load average: 15.70, 16.68, 14.44
##### SwiftSyntax object files in scratch (outside prebuilts dir)
pre: .o files under SwiftSyntax*.build: 0
pre: SwiftSyntax*.build dirs: 11
src: .o files under SwiftSyntax*.build: 127
src: SwiftSyntax*.build dirs: 20
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntaxBuilder.build
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntax509.build
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntax600.build
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntaxMacros.build
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntax602.build
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntaxMacrosGenericTestSupport.build
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntaxMacrosTestSupport.build
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntax.build
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntax601.build
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntax510.build
.build/bench-pre/aarch64-unknown-linux-gnu/debug/SwiftSyntaxMacroExpansion.build
##### interleaved no-change A/B (seconds)
round 1  prebuilt 6.495  source 4.427
round 2  prebuilt 1.004  source 0.588
round 3  prebuilt 1.039  source 0.552
round 4  prebuilt 0.942  source 0.614
round 5  prebuilt 1.036  source 0.559
round 6  prebuilt 1.023  source 0.520
round 7  prebuilt 0.932  source 0.516
round 8  prebuilt 0.826  source 0.538
##### no-change build diagnostics
== pre: lines in -v log: 496; files rewritten by a no-change build:
.build/BENCH/.lock
.build/BENCH/build.db
-- grep (CumulusDataMacros|swift-syntax|MacroSupport|ld ) first 10:
58:warning: 'swift-syntax': /usr/bin/swift-frontend -frontend -c -primary-file /tmp/cumulus/.build/bench-pre/checkouts/swift-syntax/Package.swift -target aarch64-unknown-linux-gnu -Xllvm -aarch64-use-tbi -disable-objc-in
60:/usr/bin/clang -pie -Xlinker --build-id -Xlinker -rpath -Xlinker /usr/lib/swift/linux /usr/lib/swift/linux/aarch64/swiftrt.o /tmp/TemporaryDirectory.93tZ1U/Package-1.o @/tmp/TemporaryDirectory.93tZ1U/main-1.autolink -
71: "/usr/bin/ld.gold" -EL -z relro --hash-style=gnu --eh-frame-hdr -m aarch64linux -pie -dynamic-linker /lib/ld-linux-aarch64.so.1 -o /tmp/TemporaryDirectory.Axloqu/swift-syntax-manifest /lib/aarch64-linux-gnu/Scrt1.o /
496:Build of target: 'CumulusFixtures' complete! (2.68s)
-- SwiftSyntax in -v log (count): 0
== src: lines in -v log: 6; files rewritten by a no-change build:
.build/BENCH/.lock
.build/BENCH/build.db
-- grep (CumulusDataMacros|swift-syntax|MacroSupport|ld ) first 10:
6:Build of target: 'CumulusFixtures' complete! (0.45s)
-- SwiftSyntax in -v log (count): 0
container uptime (UTC) after: 14:26  14:26:36 up 7 days, 18:46,  0 user,  load average: 11.32, 15.56, 14.13
host uptime after: 10:26  up 12 days, 14:23, 8 users, load averages: 13.99 17.23 15.27
```

</details>

<details>
<summary>Linux manifest-evaluation control (repeated `-v` no-change builds)</summary>

```
### linux manifest control
host uptime before: 10:34  up 12 days, 14:31, 8 users, load averages: 4.88 12.02 14.21
container uptime (UTC) before: 14:34  14:34:18 up 7 days, 18:54,  0 user,  load average: 1.70, 5.01, 9.55
== pre: built; 14:37
== src: built; 14:40
round 1 pre (-v): manifest compiles in log: 35; log lines 806; Build of target: 'CumulusFixtures' complete! (14.98s)
round 1 src (-v): manifest compiles in log: 0; log lines 364; Build of target: 'CumulusFixtures' complete! (12.88s)
round 2 pre (-v): manifest compiles in log: 0; log lines 6; Build of target: 'CumulusFixtures' complete! (1.08s)
round 2 src (-v): manifest compiles in log: 0; log lines 6; Build of target: 'CumulusFixtures' complete! (1.57s)
round 3 pre (-v): manifest compiles in log: 0; log lines 6; Build of target: 'CumulusFixtures' complete! (1.76s)
round 3 src (-v): manifest compiles in log: 0; log lines 6; Build of target: 'CumulusFixtures' complete! (0.90s)
plain no-change pre round 1: 1.219s
plain no-change src round 1: 1.047s
plain no-change pre round 2: 1.650s
plain no-change src round 2: 1.062s
plain no-change pre round 3: 2.072s
plain no-change src round 3: 1.505s
-- manifest compiles listed (pre, round 3):
container uptime (UTC) after: 14:41  14:41:30 up 7 days, 19:01,  0 user,  load average: 13.94, 16.10, 13.57
host uptime after: 10:41  up 12 days, 14:38, 8 users, load averages: 14.96 21.30 18.39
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

If either container build prints `Internal Error: dataCorrupted …
"Corrupted JSON"`, that is the swift-syntax 602.0.0 macro plugin reacting
to the compiler's termination message; it is harmless and the build's
outputs — and these timings — are unaffected. See
[ADR 0017](../adr/0017-swift-syntax-602-termination-noise.md).

This archives `HEAD`, so uncommitted edits are not benched — the one
behavioural difference from the clone recipe above.

**Prebuilts off (#110).** SwiftPM decides at resolve time whether macros use
prebuilt swift-syntax, so the flag has to reach the untimed resolve; the
script passes `CUMULUS_BENCH_BUILD_FLAGS` to both resolve and build:

```bash
CUMULUS_BENCH_BUILD_FLAGS=--disable-experimental-prebuilts   CUMULUS_BENCH_SCRATCH=.build/bench-src bin/bench-rebuild
```

**With/without the macro target (#110).** The target cannot be toggled on
`master`, so measure two adjacent commits whose only difference is #102
(`f63c912` without, `bcbf938` with):

```bash
SHA=f63c912; d=/tmp/bench-$SHA; mkdir -p $d && git archive --format=tar $SHA | tar -x -C $d
(cd $d && CUMULUS_BENCH_RUNS=1 bin/bench-rebuild)
# generated app, built with that commit's own CLI:
(cd $d && swift build --scratch-path .build/cli --product cumulus)
bin=$(cd $d && swift build --scratch-path .build/cli --product cumulus --show-bin-path)/cumulus
(cd /tmp && $bin new app-$SHA --path $d)
(cd /tmp/app-$SHA && swift package resolve && time swift build)
```

On Linux run the same lines inside one `swift:6.2-noble` container fed by
`git archive` on stdin.

Knobs: `CUMULUS_BENCH_SCRATCH` (default `.build/bench`), `CUMULUS_BENCH_RUNS`
(1–999, default `3`), `CUMULUS_BENCH_KEEP=1` (keep the scratch path instead of
deleting it), `CUMULUS_BENCH_ALLOW_DIRTY=1` (skip the pre-flight check that
refuses to run against an already-dirty `greeting.html` /
`PagesController.swift` / `Note.swift`), `CUMULUS_BENCH_BUILD_FLAGS` (extra
`swift build` / `swift package resolve` flags, whitespace-separated; the
footer prints them as `build flags:`).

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
- **Model edit (#110).** The fifth scenario flips one defaulted `@Model`
  field in `Sources/CumulusFixtures/Models/Note.swift`
  (`var pinned: Bool = false` ↔ `= true`) rather than appending a byte: a
  byte append would recompile `Note.swift` and re-run the macro but leave the
  expansion identical, while the flip changes the emitted `init(from:)`
  (`?? false` → `?? true`), the edit a developer actually makes. The
  confound: the Swift-edit case is whitespace and the model-edit case is
  semantic, so the model-edit marginal (model median − Swift-edit median)
  includes any dependent recompile inside the target that a semantic change
  causes; it is an upper bound on the macro's own cost. The flip is written
  by `sed` from the backup to the live path (no `sed -i`; BSD and GNU
  differ), and restored by the existing `cp` from backup.
