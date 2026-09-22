# Issue #26: Risk: build-plugin cost — record an inner-loop rebuild-time baseline

## Understanding

PRD §6 names "macro build cost" as a standing risk and the M0 epic (#17)
says "measure rebuild time in the fixture app from the start". Today the
only numbers are prose in PR bodies: PR #48 (#10) reported a 80.5 s clean
build and 3.4–4.3 s template-edit rebuilds on macOS, 212.5 s / 6.0 s on
Linux; PR #55 and issue #57 (#13) reported `built in 138.0s` /
`rebuilt in 4.5s` on macOS and `5.8s` / `2.3s` on Linux for a
`cumulus new` app. None of them is reproducible by running one command,
and none has a budget to compare against.

This issue turns the risk into a tracked measurement. Four artifacts:

1. **`bin/bench-rebuild`** — a bash script, portable to macOS (bash 3.2)
   and Linux (`swift:6.2-noble`), that builds `CumulusFixtures` in a scratch
   directory and prints wall time for: a clean build; a no-change rebuild
   (control — the floor the other numbers cannot beat, and the direct
   detector of a plugin that re-runs when it should not); a rebuild after a
   one-character edit to `views/components/greeting.html`; a rebuild after a
   one-character edit to `Controllers/PagesController.swift`. It restores
   both files via `trap` and exits non-zero if any build fails.
2. **`docs/perf/inner-loop.md`** — dated baselines for macOS (the
   development Mac) and Linux (a `swift:6.2-noble` container on its native
   filesystem, because CI is disabled), the prior data points above as
   history, a budget for the template-edit case with a one-paragraph
   rationale, and the note that it is revisited when `@Model` lands in M1.
3. **`.github/workflows/ci.yml`** — a non-gating `bin/bench-rebuild` step in
   `test-linux` and `test-macos` so the number is in every CI log once CI is
   re-enabled.
4. **Epic #17's "Exit ritual"** gains the compare-against-budget line.

**Interpretation flagged — "clean build".** A clean build of
`CumulusFixtures` necessarily compiles Vapor, MongoKitten, the compiler
tool and the plugin; that is what an app developer pays after `cumulus new`
and what PR #48 and #55 measured, so the script reports the whole thing.
Dependency *fetching* is excluded: the script runs `swift package resolve`
into the scratch path untimed before the timed clean build, so the number
is compile time, not network time.

**Interpretation flagged — "one-character edit".** The edit is a literal
single byte appended to the file (`printf ' ' >> file`). For the template
that is trailing literal text, so the plugin's command re-runs and the
regenerated `greeting.swift` recompiles; for the Swift file it is a
whitespace change to the controller — swift-driver recompiles that file
and re-checks its dependents, which is the realistic "I edited a
controller body" floor. `sed -i` is deliberately not used (BSD/GNU
incompatibility). The restore is itself a one-character edit, so each
iteration yields two timed samples (append, restore).

**Interpretation flagged — the Linux baseline.** The issue allows "Linux
numbers may come from the CI log", but CI is disabled (CLAUDE.md,
2026-09-18). The Linux number comes instead from the CLAUDE.md-prescribed
probe: `swift:6.2-noble` in Docker, with the repo **cloned onto the
container's native filesystem**, not bind-mounted (bind-mounted builds
are far slower and not what a developer or CI runner would see). The doc
labels it as such; the CI step exists so the runner number replaces it
when CI comes back.

## Milestone

M0. Prose need: PRD §5 M0 acceptance is "edit a template → it rebuilds and
renders"; PRD §1 goal 2 is a Rails-grade inner loop. The template compiler
bet (ADR 0002) trades ERB's zero build step for compile-time checking, and
PRD §6 says the inner loop dies if that cost is not budgeted. The Prose port
(M1+) edits templates hundreds of times; this is the number that says
whether the bet is paying. M0 epic #17 lists #26 under Infrastructure.

## ADR Coverage

No new API surface. The artifacts are a shell script, a Markdown document,
a CI step and an issue edit. Nothing an app developer imports or calls.
ADR 0002's "Consequences" paragraph is the decision the budget prices; it
is cited, not amended.

## Files to Touch

- `bin/bench-rebuild` (new, `chmod +x`) — the benchmark: scratch-path
  resolve + clean build, no-op rebuild, N×(template append/restore),
  N×(Swift append/restore), summary lines, trap-based restoration,
  toolchain/OS/hardware footer. Same shebang, `set -euo pipefail`,
  `cd "$(dirname "$0")/.."` and `== section ==` echo style as `bin/check`.
- `docs/perf/inner-loop.md` (new) — baseline table (macOS + Linux, dated),
  prior data points from PR #48 / PR #55 / #57 as history, the budget and
  its rationale, the M1 revisit note, and "how to reproduce".
- `.github/workflows/ci.yml` — add a `continue-on-error: true` bench step
  after "Run tests" in `test-linux` and `test-macos`; update the header
  comment that says bin/check and CI run "the same three steps" so the
  bench step is explicitly excluded from that promise.
- `bin/check` — one comment line only: the bench is *not* part of the gate
  and lives in `bin/bench-rebuild`, so the "same three steps" sentence
  stays literally true. No behaviour change.
- `docs/issues/m0/README.md` — tick `#26`; add a box for the follow-up in
  Non-Goals if the implementer files it (see there).
- GitHub issue #17 body (via `gh issue edit 17 --body-file`) — add the
  Exit ritual line and tick `#26`'s box. Not a repo file, but a required
  edit.
- GitHub issue #57 — a comment pointing at `docs/perf/inner-loop.md` as
  the home of its "first data points" table (its output-contract half
  belongs to #27; do not close #57).

No Swift source changes. No `Package.swift` change. No `.gitignore` change
(the scratch path lives under the already-ignored `.build/`).

## Order of Operations

1. **Write `bin/bench-rebuild`.** Mechanics, each independently checkable:
   - Header comment: purpose, the four numbers, `CUMULUS_BENCH_*` knobs,
     and "if this script is SIGKILLed mid-run, restore with
     `git checkout -- Sources/CumulusFixtures/views/components/greeting.html
     Sources/CumulusFixtures/Controllers/PagesController.swift`".
   - `set -euo pipefail; cd "$(dirname "$0")/.."` as in `bin/check`.
   - Knobs (env vars, all optional): `CUMULUS_BENCH_SCRATCH`
     (default `.build/bench`), `CUMULUS_BENCH_RUNS` (default `3`
     iterations per edit case → 6 samples each), `CUMULUS_BENCH_KEEP=1`
     (do not delete the scratch path at exit; default deletes it so the
     3 GB does not linger on developer machines or inside CI's
     `actions/cache` of `.build`).
   - Constants: `TEMPLATE=Sources/CumulusFixtures/views/components/greeting.html`,
     `SWIFT_FILE=Sources/CumulusFixtures/Controllers/PagesController.swift`,
     `TARGET=CumulusFixtures`.
   - **Timing primitive:** bash's `time` keyword with `TIMEFORMAT=%R` —
     works on macOS's bash 3.2 and Ubuntu's bash 5, needs no `date +%N`
     (BSD `date` has no `%N`; do not use it) and no `gdate`/`perl`/
     `python`. Pattern, verified on bash 3.2.57:
     ```bash
     timed() {  # timed <label> <cmd...> ; prints "<label>: N.NNNs", fails if cmd fails
       local label=$1; shift
       local t; t=$(mktemp)
       local status=0
       { time "$@" >"$LOG" 2>&1; } 2>"$t" || status=$?
       if [ "$status" -ne 0 ]; then
         echo "error: build failed during '$label' (exit $status); log: $LOG" >&2
         tail -n 40 "$LOG" >&2
         rm -f "$t"; return "$status"
       fi
       printf '%-40s %8ss\n' "$label" "$(cat "$t")"
       rm -f "$t"
     }
     ```
     `TIMEFORMAT=%R` prints elapsed real seconds with three decimals.
     Build output goes to `$LOG` (a `mktemp` file, printed on failure
     only) so the report is the four lines the issue shows.
   - **Isolation:** every SwiftPM call carries `--scratch-path "$SCRATCH"`
     (`swift build --scratch-path … --target CumulusFixtures`; for
     resolve the flag is a *global* option and precedes the subcommand:
     `swift package --scratch-path "$SCRATCH" resolve`). The developer's
     `.build/` products are never read or written. `rm -rf "$SCRATCH"` at
     the start guarantees "clean" without `swift package clean` (which
     would touch `.build/`).
   - **Restoration:** before any edit, `BACKUP=$(mktemp -d)` and
     `cp "$TEMPLATE" "$SWIFT_FILE" "$BACKUP"/`. Install
     `trap restore EXIT` **before the first edit**, where `restore` copies
     both files back from `$BACKUP`, `rm -rf "$BACKUP"`, and deletes
     `$SCRATCH` unless `CUMULUS_BENCH_KEEP=1`. `EXIT` fires on `set -e`
     failures and on SIGINT/SIGTERM under bash; add `trap 'exit 130' INT
     TERM` so the EXIT trap runs on Ctrl-C. Restoring by `cp` (not
     `git checkout`) means the script is safe on a dirty working tree and
     does not need git. Note in the header that the restore bumps mtimes,
     so the developer's next normal `swift build` recompiles those two
     files once.
   - **Pre-flight:** `command -v swift`; refuse to start if
     `git diff --quiet -- "$TEMPLATE" "$SWIFT_FILE"` fails, with an
     explicit `CUMULUS_BENCH_ALLOW_DIRTY=1` override (a developer mid-edit
     on exactly these files should not have them silently round-tripped).
   - **Sequence:**
     1. `== resolve (untimed) ==` → `swift package --scratch-path … resolve`.
     2. `== clean build ==` → `timed "clean build (CumulusFixtures)" swift build --scratch-path … --target CumulusFixtures`.
     3. `== no-op rebuild ==` → same command, timed, label
        `no-change rebuild`.
     4. `== template edit ==` → for `i` in `1..RUNS`: `printf ' ' >> "$TEMPLATE"`;
        `timed "one-char template edit → rebuilt [$i]" …`; `cp "$BACKUP/greeting.html" "$TEMPLATE"`;
        `timed "template restored → rebuilt [$i]" …`.
     5. `== swift edit ==` → same shape on `$SWIFT_FILE`.
     6. Summary: for each edit case print `min` and `median` over its
        samples (`sort -n | awk`), because run-to-run variance on the
        first warm rebuild after a clean build is large (PR #48 saw
        4.26 s then 3.38 s, 3.36 s; native build system 3.91 s then
        0.86 s). The first template sample doubles as the warm-up; the
        median is the number the doc records, the min is reported so a
        reviewer can see the spread.
     7. Footer: `toolchain: <first line of swift --version>`,
        `build system: <swift build --help | grep -A1 build-system default,
        or "default">`, `os: $(uname -s) $(sw_vers -productVersion 2>/dev/null
        || . /etc/os-release && echo "$PRETTY_NAME")`, `hardware: $(uname -m),
        $(sysctl -n hw.ncpu 2>/dev/null || nproc) cores, $(sysctl -n
        machdep.cpu.brand_string 2>/dev/null || grep -m1 'model name'
        /proc/cpuinfo | cut -d: -f2 | xargs || echo unknown)`. In an arm64
        Linux container `/proc/cpuinfo` has no `model name`; the
        `|| echo unknown` branch covers it — never let the footer fail the
        script.
   - Exit code: the `timed` failure path returns non-zero and `set -e`
     aborts; the EXIT trap still restores. `echo "Bench complete."` last.
   Verify: `bash -n bin/bench-rebuild`; run it once on the Mac; confirm
   `git status --short` is empty afterwards and `.build/bench` is gone;
   run once with `CUMULUS_BENCH_RUNS=1` after deliberately breaking the
   template (add `{` to the copy — restore first!) to see the non-zero
   exit plus restoration; Ctrl-C mid-build and confirm restoration.
2. **Run the macOS baseline** on the development Mac (`RUNS=3`, close
   other heavy processes, note the build system: Swift 6.4 defaults to
   `swiftbuild`, CI's Swift 6.2 uses native — PR #48 measured both and
   they differ ~4×; record which one the footer shows). Paste the output
   verbatim into the doc.
3. **Run the Linux baseline** on the container's native filesystem:
   ```bash
   docker run --rm -v "$PWD":/src -w /tmp swift:6.2-noble bash -c '
     git config --global --add safe.directory /src &&
     git clone -q /src cumulus && cd cumulus && bin/bench-rebuild'
   ```
   `git clone` copies committed state only — commit the script first (or
   `git stash`-free: make a WIP commit, run, then amend). Bind-mounted
   builds are not the baseline; say so in the doc. Record Docker's CPU
   allocation (`docker info --format '{{.NCPU}} {{.MemTotal}}'`) alongside
   the hardware line because it is not the host's.
4. **Write `docs/perf/inner-loop.md`.** Sections, in order:
   - Title, one-line purpose, pointer to `bin/bench-rebuild` and #26.
   - **Budget.** "Template edit → rebuilt: ≤ 10 s median on the development
     Mac." One paragraph of rationale, the implementer transcribes this
     substance: ERB pays nothing per edit; ADR 0002 buys compile-time
     checking with a build step; `cumulus dev`'s cycle is that build plus a
     sub-second server restart (#13 measured `rebuilt in 4.5s` end to end),
     so a 10 s build keeps the edit→reload loop under the ~10 s at which a
     developer stops waiting and switches context; the no-change rebuild
     is the floor and any template-edit number within ~1 s of it means the
     plugin, not swiftc, is where the time goes; the Swift-edit number is
     reported for comparison but has no budget in M0 — it is swiftc's cost,
     not ours. State plainly: "Revisit when `@Model` macros land in M1 —
     macro expansion adds to both the clean and the Swift-edit numbers,
     and the M1 expansion should re-run this bench before and after."
   - **Baseline** table: date, platform, toolchain, build system, OS,
     hardware, clean, no-change, template-edit (median / min), Swift-edit
     (median / min). Two rows (macOS dev machine, Linux container), plus
     the raw script output in a collapsed block or below the table.
   - **History** — the PR #48 (2026-09-17), PR #55 / #57 (2026-09-18)
     numbers quoted above, labelled as hand-measured and from a different
     app (#57's are the `cumulus new` app, not CumulusFixtures) so nobody
     compares them 1:1.
   - **How to reproduce** — the Mac command, the Docker command from step
     3, the knobs, and "CI logs (when CI is enabled): the
     `bin/bench-rebuild (non-gating)` step in test-linux / test-macos".
   - **Method notes** — scratch path, untimed resolve, append-a-byte edits,
     median-of-6, and why the clean number includes Vapor/MongoKitten.
5. **Edit `.github/workflows/ci.yml`.** In `test-linux` and `test-macos`,
   after the "Run tests" step:
   ```yaml
   - name: bin/bench-rebuild (non-gating)
     continue-on-error: true
     timeout-minutes: 30
     env:
       CUMULUS_BENCH_RUNS: "1"
     run: bin/bench-rebuild
   ```
   `RUNS=1` in CI (two samples per case) because the clean build alone is
   ~4–10 min on a runner and the step is informational. Update the
   header comment: "Local twin of this pipeline: bin/check (same three
   steps, one script). The `bin/bench-rebuild` step is measurement, not a
   gate, and is not in bin/check." Do not add the step to the
   `generator-*` jobs or `lint`. Validate with `gh workflow view CI` is
   not possible while disabled; `yamllint`-level check by
   `python3 -c 'import yaml,sys; yaml.safe_load(open(".github/workflows/ci.yml"))'`
   or careful eyeballing — the workflow will not run, so the reviewer
   reads it.
6. **`bin/check` comment.** Add one sentence after the existing header:
   "bin/bench-rebuild is measurement (#26), not part of this gate — it is
   never run here." No code change.
7. **Epic #17.** `gh issue view 17 --json body -q .body > /tmp/17.md`; in
   the `## Exit ritual` section, after the line "When this closes, expand
   M1 into real issues — not before. Framework work is pulled by app need
   (PRD §5 sequencing rule).", add:
   "Before closing, run `bin/bench-rebuild` on the development Mac and in
   `swift:6.2-noble`, compare against the budget in
   `docs/perf/inner-loop.md`, and append the result there. A miss does not
   block the close — it files a `kind:risk` issue with the number attached."
   Tick `- [ ] #26 Risk: build-plugin cost …` → `- [x]`. Apply with
   `gh issue edit 17 --body-file /tmp/17.md`. Leave every other checkbox
   as it is (see Non-Goals).
8. **Ledger + #57.** Tick `#26` in `docs/issues/m0/README.md`. Comment on
   #57: "#26's half of this is done — the first data points table is
   recorded in docs/perf/inner-loop.md § History; the output-contract half
   is #27's." Do not close #57.
9. **Preflight and PR.** `bin/check` (the script is not Swift, so
   `swift format lint` does not see it; `bash -n bin/bench-rebuild` is the
   lint). Commit body names M0; stage explicit paths (never `git add -A`).
   PR body: the `bin/check` result, both bench outputs verbatim, the
   budget, and the note that CI is disabled so the Linux row is a
   container measurement.

## Test Strategy

This is measurement, not behaviour; the issue asks for no tests beyond the
script running green. What proves it:

- **Script correctness, by hand, recorded in the PR body:** (a) a full run
  on macOS exits 0, prints the four numbers plus summary and footer, leaves
  `git status --short` empty and `.build/bench` absent; (b) `CUMULUS_BENCH_KEEP=1`
  leaves `.build/bench` and the developer's `.build/` timestamps untouched
  (`ls -la .build/build.db` before/after); (c) a forced failure (temporarily
  make the copied-in template invalid inside the bench loop by editing the
  script locally, or run with `TARGET` set to a non-existent target via a
  one-off edit) exits non-zero and the two files are byte-identical to the
  backup (`git diff --quiet` passes); (d) Ctrl-C during the clean build
  restores both files; (e) the Linux container run exits 0.
- **No Swift Testing suites change.** `CumulusFixturesTests` and the golden
  corpus are untouched: the script never runs `swift test`, and the edits
  it makes are restored before any test could observe them. No goldens
  change — the plugin output is not captured by the golden harness.
- **CI:** cannot be exercised (disabled). The YAML is reviewed by eye and a
  YAML parse; the plan calls this out honestly rather than claiming a green
  step.

## Non-Goals

- **Do not optimise anything the numbers reveal** — not the plugin, not
  the tool binary's linking, not the no-op rebuild's 7.6 s on Linux (PR #48).
  A bad number files a `kind:risk`/`kind:chore` issue with the number
  attached (add its box under "Follow-ups filed during M0" in the ledger).
- **Do not measure the `cumulus new` app** or call `cumulus dev`; the
  fixture app is the subject (#17: "measure rebuild time in the fixture
  app"). A generated-app bench is a follow-up if #27's demo wants it.
- **Do not add a Swift test that spawns the bench** or asserts on a time
  budget — timing assertions in CI are flake generators, and the issue
  says the step must never fail the build.
- **Do not add `--build-system` switching, JSON output, CSV history, or a
  `--compare` mode.** One script, one report. If the build-system gap
  (~4× per PR #48) matters, the footer records which one ran; a follow-up
  can add a flag.
- **Do not put the scratch path outside `.build/`** (would need a
  `.gitignore` entry) and do not use `swift package clean` or `rm -rf
  .build` (destroys the developer's incremental state).
- **Do not use `date +%N`, `gdate`, `sed -i`, `perl`, or `python` in the
  script** — none is guaranteed on both platforms; `time`/`TIMEFORMAT`,
  `printf >>`, `cp`, `mktemp`, `sort`, `awk` are.
- **Do not retro-tick the other closed issues' boxes in epic #17** (they
  are stale — #2–#11 are closed but unticked). That is the ledger's
  "Tick epic #17" task, owned by whoever closes M0; touching only `#26`
  keeps this PR's edit reviewable.
- **Do not close #57** — its output-contract half is #27's.
- **Do not re-enable CI** to obtain a runner number; CLAUDE.md's
  disable decision stands. The container number is the Linux baseline
  until CI returns.
- **Do not edit `bin/check` beyond a comment** — the bench must not enter
  the merge gate (a 3–10 minute clean build per `/preflight` would itself
  kill the inner loop).

## Risks

- **Variance.** The first warm rebuild after a clean build is slower than
  the steady state (PR #48: 4.26 → 3.38 s; native 3.91 → 0.86 s). Median of
  six samples with the first acting as warm-up is the mitigation; the doc
  records min alongside so the spread is visible. Background load on the
  dev Mac (IDE indexing, another `swift build` in a sibling worktree) can
  double a number — the doc's reproduce section says to run it quiet.
- **Build system divergence.** Swift 6.4 on macOS defaults to `swiftbuild`;
  CI's 6.2 uses native. PR #48 saw 3.4 s vs 0.86 s for the same edit. The
  footer must say which; a future toolchain bump changes the baseline and
  the doc must be re-run, not compared blindly.
- **CI time.** A clean build in a fresh scratch path on a GitHub runner is
  ~4–10 min (M-series local: 80–138 s; arm64 container: 212 s). The
  non-gating step lengthens `test-linux`/`test-macos` noticeably when CI
  is re-enabled; `timeout-minutes: 30` caps it and `continue-on-error`
  keeps it informational. If that proves too slow, moving it to its own
  job is a one-line follow-up — not in scope now because the issue names
  the two jobs explicitly.
- **Dependency fetch in a fresh scratch path.** Locally, SwiftPM's shared
  repository cache makes `resolve` fast; on a runner it clones Vapor and
  MongoKitten again (untimed, but network-dependent). The `actions/cache`
  of `.build` does not help a fresh scratch path.
- **Nested scratch under `.build/`.** Neither build system scans `.build/`
  for stray directories, but CI's `actions/cache` of `.build` would
  persist the 3 GB bench tree if the script exits without cleaning —
  that is why the default deletes it in the EXIT trap and why the trap
  runs on failure too.
- **Restore bumps mtimes.** After a bench run the developer's next normal
  `swift build` recompiles `greeting.swift` and `PagesController.swift`
  once (~seconds). Documented in the script header; not avoidable without
  `touch -r`, which is portable (`touch -r "$BACKUP/x" "$x"`) — the
  implementer may add it to `restore` as a nicety; it is not required.
- **Container hardware line.** `/proc/cpuinfo` on arm64 Docker lacks a
  model name and `nproc` reports Docker's CPU allocation, not the host's.
  The footer must never fail on this; the doc records `docker info`
  alongside.
- **Git safe.directory in the container.** `git clone /src` from a
  bind-mounted repo owned by a different uid fails with "dubious
  ownership" without `git config --global --add safe.directory /src`.

## Complexity Assessment

low — one bash script with well-understood portable primitives (verified
on bash 3.2: `TIMEFORMAT`, `time`, `trap`, `mktemp`), one document, a
four-line CI step, and two issue edits; the only real work is running the
benchmark twice and writing the budget paragraph honestly.

---

## Amendment 1 — review findings 1 and 2 (2026-09-21)

The review of PR #58 (no blocking findings) raised four non-blocking items.
The user approved acting on **1** and **2** only. Findings 3
(`CUMULUS_BENCH_SCRATCH` under `runner.temp` in CI), 4 (`RUNS >= 1`
validation) and the footer nit are **deliberately not in scope here** —
leave them alone; they can be a separate chore issue if wanted.

### Finding 1 — the no-change row contradicts the document's own rule

`docs/perf/inner-loop.md` § Budget states "The no-change rebuild is the
floor", but the measured Linux row has no-change at 5.205 s against a
template edit of 1.340 s — four times the "floor". This is not a
measurement error and not a plugin fault: `bin/bench-rebuild` samples the
no-change case exactly once, immediately after the clean build, which the
document's own Method notes identify as the anomalously slow first warm
rebuild.

Fix, in two parts:

1. **Script.** In `bin/bench-rebuild`, run the no-change rebuild **twice**
   and report the second as the headline `no-change rebuild` figure. Print
   the first as a distinct, clearly-labelled warm-up line (e.g.
   `no-change rebuild (first, warm-up)`) so it stays visible rather than
   being silently discarded — its gap from the steady-state figure is
   itself information. Do not change the sampling of the two edit cases.
2. **Document.** Add one sentence to § Budget defining the plugin's
   marginal cost as **(template-edit median − steady-state no-change)**,
   and make the "floor" sentence refer to the steady-state figure
   explicitly. The existing rationale attributes the warm-rebuild time to
   "swiftc recompiling the regenerated template"; on the measured macOS
   numbers every warm case sits at roughly the same ~5 s, so that
   attribution is not supported by the data — correct it to say plainly
   that most of the measured time is fixed SwiftPM per-invocation
   overhead, and that this is precisely why the marginal figure, not the
   absolute one, is what the M1 `@Model` revisit must compare.

This matters beyond tidiness: the document mandates re-running this bench
before and after `@Model` lands in M1, and that comparison is only
meaningful from a sound reference point.

### Finding 2 — the canonical numbers were measured under contention

The recorded macOS row (147.265 s clean, 5.599 s template median) was
taken at load average ~12–15. An earlier run of an almost-identical script
gave ~67 s clean / ~3.4 s template median. Those quieter numbers currently
exist only in the PR #58 description, not in the canonical document. A
baseline inflated ~1.6× on the budgeted case would mask a real regression.

Fix: **re-measure both platforms with the amended script on an idle
machine** and record those as the canonical rows. The script is changing
under finding 1 anyway, so both platform rows must be re-measured
regardless — the two findings collapse into one measurement pass. Record
the load average at the time of each run alongside the row, so the
condition is part of the data rather than a caveat in prose. If the
machine cannot be made reasonably idle, record what was achieved and say
so plainly rather than presenting a contended run as a clean baseline.

### Order of operations

1. Amend `bin/bench-rebuild` (finding 1, part 1).
2. Re-run on macOS at low load; capture raw output and `uptime`.
3. Re-run in the `swift:6.2-noble` container per the existing
   "How to reproduce" recipe; capture raw output.
4. Rewrite the § Baseline table, both raw-output blocks, and the
   load-average note in `docs/perf/inner-loop.md` with the new numbers.
5. Amend § Budget per finding 1, part 2.
6. Re-check the ≤ 10 s budget verdict against the new numbers. If either
   platform now exceeds it, **stop and report** rather than quietly
   adjusting the budget to fit — that is a finding for the user, and per
   the issue's Out of scope it is a follow-up issue, not an optimisation
   to perform here.

### Not in scope for this amendment

Everything already accepted in PR #58 that these two findings do not
touch: the CI wiring, `bin/check`'s comment, the M0 checklist tick, issue
#17's Exit ritual line, the #57 comment, the History section, and the
`≤ 10 s` budget value itself.

---

## Amendment 2 — review findings 3 and 4 (2026-09-21)

The remaining two non-blocking findings from the PR #58 review, now
approved. The footer `build system:` nit is still **not** in scope — leave
it. Neither of these findings changes what is measured, so **no
re-benchmark is required** and the § Baseline numbers in
`docs/perf/inner-loop.md` must not be touched.

### Finding 3 — the CI scratch path sits inside the cached `.build`

`bin/bench-rebuild` defaults `CUMULUS_BENCH_SCRATCH` to `.build/bench`, and
the CI steps added in `.github/workflows/ci.yml` do not override it. The
script deletes the scratch path in its EXIT trap, but a step timeout that
escalates to SIGKILL, or a cancelled workflow run, skips the trap — and
the leftover ~3 GB then falls inside whatever `.build` caching the runner
does, poisoning the SwiftPM cache for subsequent runs.

Fix: in both the `test-linux` and `test-macos` bench steps in
`.github/workflows/ci.yml`, set `CUMULUS_BENCH_SCRATCH` alongside the
existing `CUMULUS_BENCH_RUNS` env entry, pointing at the runner's temp
directory (`${{ runner.temp }}/bench`) so the scratch path is outside the
workspace entirely and is reclaimed with the runner. Do not change the
script's own default — `.build/bench` is the right default for a
developer, where the EXIT trap is reliable and keeping it under `.build`
means one gitignore entry covers it.

The local default stays documented as-is; add the CI override to the
`docs/perf/inner-loop.md` § How to reproduce "CI logs" sentence only if it
reads naturally in one clause, otherwise leave that section alone.

### Finding 4 — `CUMULUS_BENCH_RUNS=0` diverges silently by platform

`for i in $(seq 1 "$RUNS")` with `RUNS=0` behaves differently on the two
platforms the script explicitly claims to support: BSD `seq 1 0` prints
`1 0`, so macOS runs **two** iterations, while GNU `seq 1 0` prints
nothing, so Linux runs none — and on Linux the resulting empty
`TEMPLATE_SAMPLES` array is then expanded as `"${TEMPLATE_SAMPLES[@]}"`
under `set -u`. The reviewer found bash 5 tolerates that expansion, so it
does not error today, but the platform divergence is real and silent.

Fix: validate `CUMULUS_BENCH_RUNS` immediately after reading it, next to
the existing `swift` / dirty-tree pre-flight checks. It must be a positive
integer (`[0-9]+`, `>= 1`); anything else — empty, `0`, negative,
non-numeric — exits non-zero with a message naming the variable and the
value received. A non-integer today would produce a `seq: invalid
argument` failure mid-run after the backup is taken; catching it up front
with the other pre-flight checks is both clearer and cheaper. Apply the
same treatment to nothing else — `CUMULUS_BENCH_KEEP`,
`CUMULUS_BENCH_ALLOW_DIRTY` and `CUMULUS_BENCH_SCRATCH` are compared
literally or used as paths and need no validation.

### Verification for this amendment

No benchmark run. Verify with:

1. `bash -n bin/bench-rebuild`.
2. `shellcheck bin/bench-rebuild` if it is installed (report the output;
   do not act on pre-existing warnings unrelated to these two findings).
3. A stub-`swift` smoke test — put a fake `swift` early on `PATH` that
   exits 0 and prints nothing, then run the script with
   `CUMULUS_BENCH_RUNS=1` in a scratch directory to confirm it still
   completes end to end and the summary lines still print. Confirm
   afterwards that `git status` shows no modified source files.
4. Confirm the new validation rejects `CUMULUS_BENCH_RUNS=0`, `=-1`,
   `=abc` and `=` (empty) with a non-zero exit, and still accepts `=1`.
   These reject cases must fail **before** any build is attempted, so
   they need no stub at all.
5. `git diff` to confirm `docs/perf/inner-loop.md`'s § Baseline table and
   both raw-output blocks are byte-identical to what is committed.

### Not in scope

The footer `build system:` nit; the `git clone` vs worktree caveat in
§ How to reproduce; anything in § Baseline, § Budget or § History; the
M0 checklist; issues #17 and #57.

### Correction to Amendment 2 (2026-09-21)

The verification list above required that `CUMULUS_BENCH_RUNS=` (set but
empty) be rejected with a non-zero exit. **That requirement was wrong and
is withdrawn.** The script reads the knob as
`RUNS="${CUMULUS_BENCH_RUNS:-3}"`, and `:-` substitutes the default for a
set-but-empty variable as well as an unset one, so an empty value becomes
`3` before any validation can see it.

The fix is to the specification, not the script. Treating an empty
environment variable as "not set" is the ordinary shell convention, and it
is what a CI expression that evaluates to nothing should do — silently
using the default is the right outcome there, not a hard failure. Changing
`:-` to `-` to make empty an error would be a behaviour regression for no
benefit, and would also diverge from how `CUMULUS_BENCH_KEEP` and
`CUMULUS_BENCH_ALLOW_DIRTY` treat empty (neither equals `1`, so both are
simply off).

Accepted behaviour, which the implementation already has:

| `CUMULUS_BENCH_RUNS` | Result |
| --- | --- |
| unset, or set to empty | defaults to `3` |
| `0`, `-1`, `abc`, any non-digit | pre-flight error, exit 1, before any build |
| `1` or greater | runs that many iterations |

Verification item 4 stands with the empty case struck; the other three
reject cases and the accept case were confirmed.

The `|| ''` branch of the `case` statement stays as written even though
`$RUNS` can no longer be empty at that point — it costs nothing and keeps
the validation correct if the default handling is ever changed.

---

## Amendment 3 — second-pass review findings 1 and 2 (2026-09-21)

The second review pass of PR #58 found no blocking issues and confirmed
all four earlier fixes. Of its three non-blocking findings, the user
approved **1** and **2**. Finding 3 (§ How to reproduce not mentioning the
CI scratch override) and all three nits — the >2^63−1 validation hole, the
stale emphasis in the "Median of six" bullet, the `("#17")` typo — are
**out of scope**. Both approved items are prose only: **take no new
measurements**, and leave every number in § Baseline, the raw-output
blocks and § History exactly as committed.

### Finding 1 — the script header contradicts the document it feeds

`bin/bench-rebuild:8-10` currently reads:

```
#   2. a no-change rebuild, run twice — the first warm rebuild after a clean
#      build is anomalously slow (fixed SwiftPM per-invocation overhead),
#      so the second run is reported as the steady-state floor that detects
#      a plugin re-running when it should not
```

The parenthetical is wrong, and it contradicts `docs/perf/inner-loop.md`
§ Budget, which was corrected in `fe42295`. Fixed per-invocation overhead
explains why all the *warm* numbers cluster together; it does not explain
why the *first* warm rebuild is slower than the rest — a constant cost is
by definition paid equally by every invocation.

Fix: replace the parenthetical with an honest empirical statement. We have
not established the mechanism, so do not assert one. Say that the first
warm rebuild after a clean build measures slower on both platforms (cite
the observed figures: macOS 3.330 s → 3.070 s, Linux 6.045 s → 1.011 s)
and that the cause has not been investigated, which is why it is reported
separately rather than folded into the floor. Per CLAUDE.md prime
directive 3, an acknowledged gap beats an invented explanation. Keep the
comment to roughly its present length; this is a header, not an essay.

While in that comment, make sure nothing else in it still describes
pre-`fe42295` behaviour.

### Finding 2 — the superseded Linux pass vanished without a note

§ Baseline's closing paragraph records the superseded macOS numbers
("147.265 s clean / 5.599 s template-edit median") but silently drops the
superseded Linux row. That matters more than symmetry: the replacement
Linux clean build is **209.911 s against the earlier 167.540 s** — 25%
*slower*, in the pass that was supposed to be the less contended one. The
macOS row moved the other way (147.265 s → 76.535 s). A reader comparing
against this baseline during the M0 exit ritual should not have to
discover that from the PR history.

Fix: extend that closing paragraph to give the superseded Linux figures
alongside the macOS ones (167.540 s clean, 1.340 s template-edit median,
5.205 s single-sample no-change), and add a sentence stating plainly that
the new Linux clean build came in slower than the pass it replaces, that
the two container runs are not controlled against each other (the host was
doing different things, and the Linux run followed immediately after the
macOS one both times), and that the Linux clean-build figure should
therefore be treated as indicative rather than a tight baseline. Do not
speculate beyond that about the cause, and do not re-run anything to
resolve it.

If this reads as though it wants its own follow-up issue, say so in your
report — do not file one.

### Verification

No benchmark run, no `swift` invocation needed. Verify with:

1. `bash -n bin/bench-rebuild`.
2. `git diff` proving that § Baseline's table, both raw-output blocks and
   § History are byte-identical, and that the only changes to
   `docs/perf/inner-loop.md` are within that one closing paragraph.
3. `git diff` proving `bin/bench-rebuild`'s only change is inside the
   header comment block — no executable line altered.
4. Re-read § Budget and confirm the corrected header comment agrees with
   it rather than contradicting it a second time.
