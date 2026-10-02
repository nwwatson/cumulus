# Issue #110: Risk: macro build cost — measure swift-syntax and @Model expansion against the M0 rebuild baseline

## Understanding

#26 built `bin/bench-rebuild` and `docs/perf/inner-loop.md`: a scratch-path
build of `CumulusFixtures` that times a clean build, a steady-state
no-change rebuild, a one-byte template edit and a one-byte Swift edit, on
macOS and in `swift:6.2-noble`. The doc's § Budget ends with "Revisit when
`@Model` macros land in M1 … re-run this bench before and after landing to
see what it costs." #102 landed the macro (`CumulusDataMacros` target,
`swift-syntax` 602.0.0 exact, `Note` in `CumulusFixtures` now `@Model`).
This issue is that revisit, as numbers:

1. Add a **model-edit** scenario to the bench (edit one `@Model` field in
   `Sources/CumulusFixtures/Models/Note.swift`, rebuild), without changing
   any existing output line.
2. Record the **clean-build cost of the macro target** with and without it,
   on both platforms, with the toolchain version.
3. Propose a **budget** for the incremental cost of a model edit (the user
   confirms the number in review).
4. **Reproduce or refute** the ADR 0013 §1 spike's "+2 s per warm rebuild
   with prebuilt swift-syntax, +0 s from source" and name the cause if it
   reproduces.
5. File a follow-up issue only if the clean-build delta breaches the
   budget.

Three interpretation calls, stated so the implementer does not have to
make them:

- **"`docs/bench/`" does not exist; the results go in
  `docs/perf/inner-loop.md`.** The issue was drafted from #26's draft
  wording; #26 shipped the doc as `docs/perf/inner-loop.md` and that file
  is the "single owner of numbers" (its Method notes, `bin/bench-rebuild`'s
  header, and `bin/check:8` all point there). Creating a second directory
  would split the baseline from its successor. Add a new section to the
  existing file.
- **"Clean-build time of the generated app with and without the macro
  target" is measured on two adjacent master commits.** The macro target
  cannot be toggled on today's `master` (`CumulusData` declares
  `#externalMacro` and `Note` uses it — removing the target does not
  compile). The exact with/without pair is `f63c912` (master immediately
  before #102 merged) vs `bcbf938` (the #102 merge): the only diff between
  them is #102 itself (`Package.swift` gains the `.macro` target and the
  swift-syntax dependency; `CumulusData` gains four small files; `Note`
  becomes `@Model`; `AppTemplate` gains `app/models/Note.swift`). Both
  commits carry `bin/bench-rebuild` with a byte-identical
  `clean build (CumulusFixtures)` line. The pair is measured **twice**:
  as `CumulusFixtures` (comparable with #26's table, and the PRD §6 "budget
  for it in the fixture app" subject) and as a `cumulus new` app generated
  by each commit's own CLI (the issue's literal wording and the shape ADR
  0013's spike used). The *current* macro cost (prebuilt vs from-source,
  the model-edit scenario) is measured on this branch after the script
  change, i.e. on `origin/master` + this PR.
- **Prebuilt swift-syntax is toggled with `--disable-experimental-prebuilts`**
  (verified 2026-09-29: `swift build --help` lists
  `--enable-experimental-prebuilts/--disable-experimental-prebuilts
  … (default: --enable-experimental-prebuilts)` on Apple Swift 6.4
  `swiftlang-6.4.0.34.1` and on 6.2.4-RELEASE inside `swift:6.2-noble`;
  `swift package resolve --help` has no such flag on 6.4, so it is a build
  flag only). The issue's "`swiftSyntaxPrebuilts`, if the toolchain honours
  it" *is* this mechanism; criterion 5's "evaluate the prebuilt binary"
  issue is only filed if a platform turns out not to honour it or the
  delta breaches the budget even with it.

Nothing here is pre-satisfied on `origin/master` (grep: no `model edit`
scenario in `bin/bench-rebuild`; `docs/perf/inner-loop.md` has no M1
section; the M0-close re-run at `252d416` predates #102 and is the last
measurement). No comments on the issue.

**Branch drift:** this branch is 13 commits behind `origin/master` (#145
merged after it was cut). #145 touches none of the files below, but step 0
is a rebase so the doc edits and the ledger tick land on the right lines.

## Milestone

**M1** (PRD §5, epic #18). The Prose need is the M1 acceptance itself:
`prose-swift` is six `@Model` structs edited hundreds of times during the
port (#121, #124–#126), and PRD §6 names "Macro build cost" as a risk to
retire *in the fixture app* before it kills the inner loop. Ledger:
`docs/issues/m1/README.md:97` — `- [ ] #110 — risk-macro-build-cost`
(line number on `origin/master`).

## ADR Coverage

**No new API surface.** Measurement plus a shell script and a doc. ADR
0013 §1 already justifies the swift-syntax dependency and records the
spike this issue re-measures; nothing here amends it (accepted ADRs are
not edited — the new numbers live in `docs/perf/inner-loop.md`, and the
ADR's "#110 re-measures it" sentence stays as the pointer). No
`/design-api`.

## Files to Touch

- `bin/bench-rebuild` — add the model-edit scenario (backup/restore of
  `Sources/CumulusFixtures/Models/Note.swift`, dirty pre-flight, a
  `== model edit ==` block after `== swift edit ==`, a `model edit`
  summary line), a `CUMULUS_BENCH_BUILD_FLAGS` knob passed to every
  `swift build`, and a footer line naming those flags. Header comment
  updated (scenario 5, the new knob, the manual-restore recipe, and the
  mtime note). No existing output line changes.
- `docs/perf/inner-loop.md` — new section `## M1 \`@Model\` macro cost
  (#110)` with the budget PROPOSAL, the with/without table, the
  prebuilt/from-source table, the +2 s verdict, raw outputs in
  `<details>`; § Budget's "Revisit when `@Model` macros land" paragraph
  gets a one-line pointer to the new section; § How to reproduce gains
  the two recipes (pair-of-commits, prebuilts off); § Method notes gains
  a "Model edit" bullet. No existing number changes.
- `docs/issues/m1/README.md` — tick line 97 (`#110`). If step 8 files the
  swift-syntax issue, add its box under "Follow-ups filed during M1".
- `Sources/cumulus/AppTemplate/.github/workflows/ci.yml` /
  `.github/workflows/ci.yml` — **not touched** (see Non-Goals).

## Order of Operations

0. `git fetch origin && git rebase origin/master`. Confirm
   `docs/issues/m1/README.md:97` is the `#110` line and
   `grep -c 'var pinned: Bool = false' Sources/CumulusFixtures/Models/Note.swift`
   prints `1`.

1. **Pre-flight the environment (stop-and-report gates).**
   `docker --version` and `docker image ls swift:6.2-noble` must succeed
   (both did on 2026-09-29: Docker 28.4.0, image present, VM 10 NCPU /
   11.42 GiB). **If Docker or the image is unavailable, stop and report —
   do not fabricate or extrapolate Linux numbers and do not leave the
   Linux cells blank-but-ticked.** Also confirm
   `ls ~/Library/Caches/org.swift.swiftpm/prebuilts/swift-syntax/` shows
   `602.0.0` (it does), so the macOS prebuilt path is warm and the
   "prebuilt download" outlier the ADR spike discarded cannot recur.

2. **Extend `bin/bench-rebuild`** (keep every existing line byte-identical;
   add, never reorder):
   - `MODEL_FILE=Sources/CumulusFixtures/Models/Note.swift`,
     `MODEL_FIELD_BEFORE='var pinned: Bool = false'`,
     `MODEL_FIELD_AFTER='var pinned: Bool = true'`. Pre-flight:
     `grep -q "$MODEL_FIELD_BEFORE" "$MODEL_FILE"` or exit 1 with
     `error: $MODEL_FILE no longer contains '$MODEL_FIELD_BEFORE'; update
     MODEL_FIELD_BEFORE/AFTER in this script` (the field is a defaulted
     `@Model` member — the one `@Model` shape whose expansion changes when
     its default changes, `?? false` → `?? true`; the `Note` doc comment
     already says the default is the point of the fixture).
   - Add `$MODEL_FILE` to the dirty pre-flight, to `cp … "$BACKUP"/`, and
     to `restore()`; the header's manual `git checkout --` recipe lists it
     too.
   - The edit is a semantic one-field change, not a byte append, and must
     stay portable: `sed "s/$MODEL_FIELD_BEFORE/$MODEL_FIELD_AFTER/"
     "$BACKUP/$(basename "$MODEL_FILE")" > "$MODEL_FILE"` (no `sed -i` —
     BSD/GNU differ; writing from the backup to the live path is
     portable). Restore is the existing `cp` from backup. Labels:
     `one-field model edit -> rebuilt [$i]` and
     `model restored -> rebuilt [$i]`, collected into `MODEL_SAMPLES`,
     summarized as `summarize "model edit" …` **after** `swift edit` in
     `== summary ==`.
   - `BUILD_FLAGS="${CUMULUS_BENCH_BUILD_FLAGS:-}"`, documented as
     "extra `swift build` flags, whitespace-separated, e.g.
     `--disable-experimental-prebuilts` or `--build-system native`";
     wrap the invocation in a `build()` function
     (`# shellcheck disable=SC2086` style comment; word-splitting is the
     documented contract) so all seven call sites read
     `build` and the flags cannot drift between them. Resolve does **not**
     take the flags (it has none of them).
   - Footer: after the `build system:` line print
     `build flags: ${BUILD_FLAGS:-none}`. (Footer growth is not an
     "output format change" in the sense #26's comparability needs — the
     numbers' lines are untouched — but say so in the PR body.)
   - Header comment: add scenario 5 ("a rebuild after flipping one
     defaulted `@Model` field in `Sources/CumulusFixtures/Models/Note.swift`,
     which re-runs the macro"), the knob, and keep the standing rule — the
     header states qualitative facts and points at
     `docs/perf/inner-loop.md § Baseline`; it must not quote a measured
     figure.
   - Smoke run: `CUMULUS_BENCH_RUNS=1 CUMULUS_BENCH_SCRATCH=/tmp/bench-smoke
     bin/bench-rebuild`, then `git status --porcelain
     Sources/CumulusFixtures` is empty (restore worked). Also
     `CUMULUS_BENCH_BUILD_FLAGS=--nonsense bin/bench-rebuild` must fail
     with the `error: build failed during 'clean build …'` line, proving
     the knob reaches `swift build`.

3. **Measure the with/without pair — `CumulusFixtures`, both platforms.**
   Settle the host first (memory rule: wait until the 1-minute load average
   is < 5; record `uptime` before and after each run, and inside the
   container `uptime` before and after — its clock is UTC, label it).
   For `SHA` in `f63c912` (without) and `bcbf938` (with), on macOS:
   ```
   d=/tmp/bench-$SHA && mkdir -p $d && git archive --format=tar $SHA | tar -x -C $d
   (cd $d && CUMULUS_BENCH_RUNS=1 bin/bench-rebuild) | tee /tmp/bench-$SHA-macos.txt
   ```
   Only the `clean build`, warm-up and steady-state lines are read from
   these two runs (their edit cases are the M0 script's; `RUNS=1` keeps it
   short). Linux, one container per SHA:
   ```
   git archive --format=tar $SHA | docker run --rm -i -w /tmp swift:6.2-noble bash -c '
     uptime && mkdir cumulus && tar -x -C cumulus && cd cumulus &&
     CUMULUS_BENCH_RUNS=1 bin/bench-rebuild; uptime' | tee /tmp/bench-$SHA-linux.txt
   ```
   The archive is of a *commit*, so the worktree `.git`-file problem the
   doc's § How to reproduce describes does not apply.

4. **Measure the with/without pair — generated app, both platforms.**
   In each `$d` from step 3 (same SHA, same platform), build that commit's
   own CLI and generate with it, so the app matches the framework it
   points at:
   ```
   (cd $d && swift build --scratch-path .build/cli --product cumulus)
   bin=$(cd $d && swift build --scratch-path .build/cli --product cumulus --show-bin-path)/cumulus
   (cd /tmp && $bin new app-$SHA --path $d)        # absolute --path is fine
   (cd /tmp/app-$SHA && swift package resolve && TIMEFORMAT=%R && time swift build)
   ```
   One clean build per (SHA, platform); record it with `swift --version`.
   On Linux run the same lines inside the step-3 container (append them to
   the `bash -c` script so the archive is extracted once). If `cumulus new`
   at `f63c912` fails on `/private/tmp` (the #84 flat-tree fix landed at
   `8194a6d`, before `f63c912`, so it should not), report rather than
   hand-copy the template.

5. **Measure the macro's current cost on this branch — prebuilt vs
   from-source, both platforms.** On the rebased branch (script from
   step 2), default `RUNS=3`:
   ```
   bin/bench-rebuild                                  | tee /tmp/bench-head-prebuilt-macos.txt
   CUMULUS_BENCH_BUILD_FLAGS=--disable-experimental-prebuilts \
     CUMULUS_BENCH_SCRATCH=.build/bench-src bin/bench-rebuild | tee /tmp/bench-head-source-macos.txt
   ```
   and the same two inside `swift:6.2-noble` via the `git archive HEAD`
   recipe (commit first — the archive is of HEAD). Evidence that prebuilts
   are honoured on each platform: `grep -c 'Compiling SwiftSyntax'` on the
   clean-build log is `0` for the default run and `> 0` for the
   `--disable` run (run one extra verbose clean build per platform with
   `CUMULUS_BENCH_KEEP=1` and `swift build -v` in the kept scratch, or grep
   the bench's own log by setting `CUMULUS_BENCH_KEEP=1` and re-running the
   clean build with `-v`). On Linux the prebuilt is fetched from
   `download.swift.org/prebuilts/swift-syntax/602.0.0/…noble_aarch64.tar.gz`
   during the *untimed* resolve, so it never enters the clean number —
   state that in the doc.

6. **Reproduce or refute the +2 s.** The spike's claim: with prebuilts,
   no-change and model-edit rebuilds run ≈ 6 s vs ≈ 4 s without the macro
   and ≈ 4 s from source (macOS, swiftbuild). The step-5 runs already give
   the decisive numbers: steady-state no-change (prebuilt) vs (source) vs
   the M0-close 3.025 s, and `model edit` vs `swift edit` within each run.
   Decision rule, stated in the doc: **reproduced** if the prebuilt run's
   steady-state no-change exceeds the from-source run's by ≥ 1.0 s
   (#26's min–median spreads are ~0.1 s, so 1.0 s is far outside noise);
   **refuted** if the two agree within 0.3 s; anything between is
   "inconclusive — re-run once more" (say so and re-run). If reproduced,
   name the cause with this recipe in the kept prebuilt scratch
   (`CUMULUS_BENCH_KEEP=1`):
   ```
   touch /tmp/stamp && sleep 1
   swift build --scratch-path .build/bench --target CumulusFixtures -v > /tmp/nochange-prebuilt.log 2>&1
   find .build/bench -type f -newer /tmp/stamp | head -50          # what a no-change build rewrote
   grep -n -i 'CumulusDataMacros\|swift-syntax\|MacroSupport\|ld ' /tmp/nochange-prebuilt.log | head
   ```
   and the same in the from-source scratch; `diff` the two grep outputs.
   The candidates worth checking, in order: (a) the macro plugin
   executable (`CumulusDataMacros-tool` / `CumulusDataMacros`) is re-linked
   on every build because the prebuilt `.a`/`.swiftmodule` inputs have no
   tracked timestamps; (b) swiftbuild re-validates the prebuilt
   `MacroSupport` modules each invocation; (c) it is a build-system effect
   — run one more macOS bench with
   `CUMULUS_BENCH_BUILD_FLAGS='--build-system native'` and see whether the
   gap survives (Linux's default is native, so the Linux pair from step 5
   already answers this on that platform). Only if the *model-edit* delta,
   not the no-change delta, is the anomaly, add
   `-Xswiftc -driver-time-compilation` (present in `swiftc -help-hidden`
   on 6.4) to `CUMULUS_BENCH_BUILD_FLAGS` for one run to see whether the
   time is in the `Note.swift` frontend job (macro expansion) or in the
   driver. Report which candidate the logs support, quoting the log lines
   in the doc's `<details>`.

7. **Write `docs/perf/inner-loop.md § M1 \`@Model\` macro cost (#110)`.**
   Contents, in this order:
   - **Budget (PROPOSAL — awaiting user confirmation in PR review).**
     Two numbers, both labelled as proposals with the sentence "The number
     is chosen by the user; the PR review confirms or replaces it":
     1. *Incremental:* **model-edit marginal cost ≤ 2.0 s median on the
        development Mac**, where marginal cost = (model-edit median −
        Swift-edit median) from the same `bin/bench-rebuild` run —
        mirroring #26's (template-edit − steady-state no-change)
        definition so the two budgets are the same kind of number.
        Grounding: #26's Swift-edit median is 3.43 s (M0 close), so a
        +2.0 s macro edit lands at ≈ 5.5 s, roughly half the 10 s
        context-switch threshold § Budget already uses for templates; the
        absolute model-edit median inherits that ≤ 10 s ceiling. The spike
        saw ≈ +2 s with prebuilts, so this proposal sits *at* the observed
        cost, not above it — breach means "revisit the design", per the
        issue.
     2. *Clean:* **the macro target's clean-build delta ≤ 10 s on the
        development Mac with prebuilt swift-syntax** (≈ 13% of the 72–77 s
        M0 clean build; the from-source spike's +16 s would breach it,
        which is the trigger criterion 5 wants). State the Linux figure as
        reported, not budgeted — Linux clean builds vary ±25% between
        settled runs (§ Baseline), so a Linux delta budget would be noise.
   - **With/without table** — rows: `CumulusFixtures` clean (macOS,
     Linux), generated app clean (macOS, Linux); columns: without
     (`f63c912`), with (`bcbf938`), delta, toolchain, build system, load
     before → after. Then the **prebuilt vs from-source table** on this
     branch: clean, warm-up, steady-state no-change, template edit,
     Swift edit, **model edit**, model-edit marginal, per platform.
   - **The +2 s verdict** — reproduced/refuted per the step-6 rule, cause
     named with the log evidence if reproduced, and whether it is
     swiftbuild-only.
   - **Budget check** — each proposed number against the measured value,
     and the criterion-5 decision (issue filed or not, with the number
     that decided it).
   - Raw script outputs for every run in `<details>` blocks (same style as
     § Baseline), including the container `uptime` lines.
   - Update § Budget's "Revisit when `@Model` macros land in M1" paragraph
     with "Done: see § M1 `@Model` macro cost (#110)" — leave the original
     sentence, append the pointer. Add the step-3/5 recipes to § How to
     reproduce and a "Model edit" bullet to § Method notes (why a field
     flip rather than a byte append: the byte append would recompile
     `Note.swift` and re-run the macro but leave the expansion identical;
     the flip changes the emitted `init(from:)`, which is the edit a
     developer actually makes). Note the confound plainly: the Swift-edit
     case is whitespace and the model-edit case is semantic, so the
     marginal figure includes any dependent-recompile inside the target
     that a semantic change causes; it is an upper bound on the macro's
     own cost.

8. **Criterion 5.** If the with-prebuilts clean delta breaches the clean
   budget on macOS, or either platform compiled `SwiftSyntax*` from source
   under the default flags (step-5 grep ≠ 0), file
   `Risk: evaluate prebuilt swift-syntax delivery before M2` with the
   numbers, label `kind:risk area:ci`, and add its box under
   `docs/issues/m1/README.md` → "Follow-ups filed during M1". Otherwise
   write "No issue filed: delta X s ≤ 10 s; prebuilts honoured on both
   platforms (0 SwiftSyntax modules compiled)" in the doc.

9. Tick `docs/issues/m1/README.md:97`. Run `swift format lint` (bin/check
   lints Sources/Tests/Plugins only; the script is bash — run
   `bash -n bin/bench-rebuild` and, if installed, `shellcheck
   bin/bench-rebuild`), then `bin/check`, and state its result in the PR
   body along with the per-run `uptime` readings and which runs were
   discarded and why.

## Test Strategy

The issue says "None beyond the bench script's own smoke run", and that
holds — nothing here changes a Swift target, so no Swift Testing suite,
golden, Mongo integration or generate-then-build test changes. What proves
it:

- **Script smoke run** (step 2): `CUMULUS_BENCH_RUNS=1` completes, prints
  the new `== model edit ==` block and `model edit` summary line, and
  leaves `git status --porcelain Sources/CumulusFixtures` empty; a
  deliberate `CUMULUS_BENCH_BUILD_FLAGS=--nonsense` run fails at the clean
  build with the script's own error line (the knob is live). Ctrl-C during
  the model-edit loop restores `Note.swift` (the existing EXIT trap; test
  it once by hand and say so in the PR body).
- **Output-format compatibility:** `diff <(grep -v 'model' old-run.txt |
  grep -v 'build flags') <(grep -v 'model' new-run.txt | grep -v 'build
  flags')` over two runs shows only the numbers differ — i.e. every line
  #26's tables read still exists with the same label and width. Paste
  that diff (or its emptiness) in the PR body.
- **Measurement validity:** every recorded row carries toolchain, build
  system, build flags, and load before → after; Linux rows carry the
  container `uptime` (UTC) and the host `uptime` (local). Runs started
  above the settled threshold are reported as discarded, not silently
  dropped (the M0-close section is the precedent).
- **bin/check** passes (it does not run the bench — `bin/check:8` says so
  — but it is the merge gate).

No existing test or golden changes. `CumulusFixtures` is edited only
transiently by the script and restored byte-for-byte; the fixture's
README inventory does not change.

## Non-Goals

- **Do not optimise the macro or the plugin** (issue's Out of scope; #10
  owns plugin incrementality). If step 6 names a cause that looks
  fixable, file it as an issue with the evidence; do not fix it here.
- **Do not create `docs/bench/`.** One doc owns the numbers.
- **Do not edit ADR 0013** to correct or refresh its spike table (accepted
  ADRs are not edited — `docs/adr/README.md`); the new section is the
  successor and the ADR's "#110 re-measures it" sentence is the pointer.
- **Do not change the existing scenarios, their labels, the sampling
  (append + restore, `RUNS` samples each), the summary line order for the
  existing cases, or the resolve/clean/no-change sequence.** #26's tables
  must stay directly comparable. Adding is fine; renaming is not.
- **Do not re-measure the M0 Baseline or M0-close rows.** The with/without
  pair is measured fresh at `f63c912`/`bcbf938` precisely so the comparison
  is same-session; the older tables stand.
- **Do not touch `.github/workflows/ci.yml`** (disabled; the non-gating
  bench step runs the script unchanged and gains the model case for free)
  or the generated app's `ci.yml`.
- **Do not add a `--build-system` knob of its own, a JSON/CSV output mode,
  a "compare two runs" script, or a generated-app mode to
  `bin/bench-rebuild`.** The generated-app pair is a one-off recipe in
  the doc, not a script feature — if the M2 dirty-tracking macro wants it
  scripted, that is a follow-up issue.
- **Do not grow `Sources/CumulusFixtures`** (README growth rule) — no
  second model "to make the macro cost visible". `Note` is the edit
  target.
- **Do not confirm the budget yourself.** Both numbers are PROPOSALs; the
  PR body asks the reviewer/user to confirm or replace them and the doc
  says "PROPOSAL" until they do.

## Risks

- **Docker or the `swift:6.2-noble` image unavailable, or the container's
  prebuilt download blocked.** Stop and report (step 1); the Linux
  criterion cannot be met without it, and a macOS-only PR must say so
  rather than tick the box.
- **Host contention.** The doc's history shows a 1.6× swing on the same
  machine under load and two ±25% Linux clean-build clusters with no
  isolated cause. Every run needs the settled-host ritual, sequential (never
  overlapping macOS and container runs), and the doc must record the
  readings — reviewers of #58/#80 checked exactly this.
- **Wall-clock cost.** Five clean builds per platform (fixtures ×2 commits,
  app ×2 commits, from-source on HEAD) plus two full `RUNS=3` benches per
  platform is roughly 1 h of builds on the Mac and 1.5–2 h in the
  container. Low thought, long clock; run the container work while the
  Mac is idle, not in parallel with a macOS measurement.
- **The +2 s may be swiftbuild-specific or may not reproduce at all.**
  Either outcome closes the criterion — the plan's decision rule says
  which word to write. What is not acceptable is a number without a
  verdict.
- **`cumulus new` at `f63c912` may differ in template shape from
  `bcbf938`** (#102 added `app/models/Note.swift` to `AppTemplate`), so the
  generated-app "with" build also compiles one `@Model` use in the app —
  that is the real app shape, and the doc should say the app-side delta
  includes it.
- **`Package.resolved` churn.** `swift package resolve` in the scratch
  copies may rewrite `Package.resolved` inside `/tmp/bench-$SHA`; those
  are throwaway trees, never the repo. In the repo, the bench's resolve
  uses `--scratch-path` and has not changed `Package.resolved` before —
  check `git status` after step 5 anyway.

## Complexity Assessment

**low** — agrees with `complexity:low`: the code change is ~40 lines of
bash following the script's existing edit/restore/summarize shape, and
everything else is running builds and writing the numbers down with the
discipline #26/#59/#80 already established; the only judgment call (the
budget) is explicitly a proposal for the user.

## Amendment — review fixes (PR #146, 2026-10-02)

Budget confirmed by the user in PR review: model-edit marginal ≤ 2.0 s
median and macro clean-build delta ≤ 10 s (dev Mac, prebuilt). Review
comment: https://github.com/nwwatson/cumulus/pull/146#issuecomment-5955497292

**Correction to step 2 / Understanding §3:** "Resolve does not take the
flags" is wrong on Swift 6.4 and 6.2.4 — `swift package resolve` accepts
`--disable-experimental-prebuilts` and `--build-system`, and SwiftPM
decides prebuilt use at resolve time. `bin/bench-rebuild` passes
`CUMULUS_BENCH_BUILD_FLAGS` to both resolve and build.

Fix-up steps (docs/memory only; no script behaviour change, no re-runs):
1. `docs/perf/inner-loop.md`: drop every PROPOSED / "awaiting
   confirmation" / "proposed ceiling" / "Proposed budget" wording in the
   M1 section; state the two budgets as confirmed by the user in PR #146
   review (2026-10-02). Keep the numbers unchanged.
2. `.claude/agent-memory/issue-planner/project_bench_and_timing_facts.md`
   and its `MEMORY.md` hook: correct the "build-only / never on resolve"
   claim to the resolve-time fact above.
3. `docs/perf/inner-loop.md` Method/settling bullet: add that Linux HEAD
   rows 2 and 4 started at container 1-min load 13.76 / 11.88.
4. `docs/perf/inner-loop.md`: give the residual +0.4–0.7 s prebuilt-over-
   source no-change gap an owner — one sentence pointing at #10
   (plugin/build incrementality), stating it is within budget and
   unexplained.
5. Nits: `bin/bench-rebuild` ALLOW_DIRTY help text names the files it now
   guards (comment/help text only); the "same commit ranged 139–229 s"
   sentence states the per-commit ranges (f63c912 146–229 s, bcbf938
   139–166 s).
