# Issue #60: Chore: tidy the rebuild bench's cosmetic loose ends

## Understanding

Six cosmetic items were declined during the two #26/#58 review rounds and
the #59/#80 round so the measurement PRs could land without churn. This
issue closes them. Two touch the script (`bin/bench-rebuild`: the footer's
`build system:` line, and an upper bound on `CUMULUS_BENCH_RUNS`); four
touch the doc (`docs/perf/inner-loop.md`: the CI scratch override in
§ How to reproduce, a worktree caveat on the Docker recipe, the stale
"Median of six" justification, and the `("#17")` typo).

Hard constraints from the acceptance criteria, restated so the implementer
does not have to re-derive them:

- **No number moves.** § Baseline (the table *and* its prose paragraph),
  both raw-output `<details>` blocks and § History come through
  byte-identical. The recorded footer lines
  (`build system: Specify the build system to use. (default: swiftbuild)`
  and `build system: (values: native, swiftbuild, xcode; default: native)`)
  stay exactly as they were produced; the format change is noted in
  § Method notes instead.
- **No benchmark is run.** Nothing here changes what is measured; the
  script edits are pre-flight validation and footer formatting only.
- `bash -n bin/bench-rebuild` and `bin/check` pass (the latter is
  unaffected by construction — it lints `Sources Tests Plugins` and never
  runs the bench, per its own header — but it is the gate and must be run
  and reported in the PR body).

Line numbers in the issue body have drifted since #59/#80 merged. Current
locations, verified against this worktree:

| Item | Issue says | Now |
|---|---|---|
| 1 | `bin/bench-rebuild:165-166` | `bin/bench-rebuild:165-166` (unchanged) |
| 2 | `inner-loop.md:189` | `inner-loop.md:215-216` (the "CI logs (when CI is enabled)" paragraph) |
| 3 | `inner-loop.md:176-181` | `inner-loop.md:201-206` (the `docker run` block) |
| 4 | pre-flight in `36a9da1` | `bin/bench-rebuild:58-67` |
| 5 | `inner-loop.md:208` | `inner-loop.md:234-246` (the "Median of six, min alongside" bullet) |
| 6 | `inner-loop.md:3` | `inner-loop.md:3` (unchanged) |

Issue #60 has no comments; nothing has been pre-closed by a sibling issue
(#59's plan and PR #80 explicitly left every one of these six alone —
`docs/reviews/pr-80.md:116`). All six are open and all six are fixable;
**none is recommended for decline.**

Ambiguity flagged: item 6 says the reference "should be a plain `#17`".
The plan reads that literally — drop both the quotes and the parentheses —
and rewrites the phrase as `the M0 epic #17's "measure rebuild time …"
task`. If the implementer prefers to keep the parentheses (`the M0 epic's
(#17) "measure …"`), that is also within the issue's wording; either way
the stray quotes go.

## Milestone

**M0** (docs/PRD.md §5 — templates compiled, build plugin, fixture app,
`cumulus new`/`cumulus dev`). The Prose need is the one #26 was pulled by:
PRD §6's "macro build cost / inner loop dies" risk for the Prose port's
edit → rebuild → reload cycle. `bin/bench-rebuild` and
`docs/perf/inner-loop.md` are the M0 artefacts that track that risk, and
the M1 `@Model` revisit re-runs them; this chore keeps the tool and its doc
honest for that re-run (a footer that reads like a bug, a knob that hangs
instead of erroring, and a reproduce recipe that fails from a worktree all
cost the next person time). It is listed as an open follow-up on
`docs/issues/m0/README.md` ("#60 — Chore: tidy the rebuild bench's
cosmetic loose ends").

## ADR Coverage

**No new API surface.** A shell script's stdout footer, an env-var range
check, and a Markdown doc touch nothing an app developer imports or calls.
No ADR is needed and none is touched.

## Files to Touch

- `bin/bench-rebuild` — item 1: replace the `grep -A1 | tail -n1 | xargs`
  footer scrape with an extraction of the default's *value*, printed as
  `build system: <value> (toolchain default)`; item 4: extend the
  `CUMULUS_BENCH_RUNS` pre-flight `case` glob with a digit-count arm so
  the accepted range is 1–999, and update both error messages and the
  header-comment knob description to say so.
- `docs/perf/inner-loop.md` — item 6 (line 3 typo); item 3 (worktree
  caveat + one working workaround under the Docker recipe in § How to
  reproduce); item 2 (name `CUMULUS_BENCH_SCRATCH: ${{ runner.temp }}/bench`
  in the "CI logs" paragraph); item 5 (rewrite the "Median of six" bullet's
  justification around spread across the six steady-state samples); item 1
  (a new § Method notes bullet recording the footer format change and that
  the raw blocks above show the old format). Also the § How to reproduce
  "Knobs" sentence gets the `1–999` range for `CUMULUS_BENCH_RUNS`.
- `docs/issues/m0/README.md` — tick the `#60` box under "Follow-ups filed
  during M0" (CLAUDE.md: tick in the same PR that closes the issue).

**Not touched:** `.github/workflows/ci.yml` (item 2 is about documenting
the override that is already there, not changing it); `bin/check`; every
recorded number in `inner-loop.md`; `docs/plans/issue-26.md` and
`docs/plans/issue-59.md` (plans are history, and #26's "leave the footer
nit" amendment is superseded by this issue, not edited); any ADR.

## Order of Operations

Do the two script items first (they are the only ones with a runtime to
probe), then the doc items in file order, then the ledger tick. Each step
names its own check.

1. **Item 4 — `CUMULUS_BENCH_RUNS` upper bound (`bin/bench-rebuild:58-67`).**
   The bound is **999**, enforced as a *digit-count* glob, not an
   arithmetic comparison. Why 999: the default is 3 and CI sets 1; 999
   runs is 1 998 timed builds — ~30 min at the Linux 0.9 s floor and
   ~2 h at the macOS 3.5 s figure — already far beyond any bench anyone
   would sit through, so nothing legitimate is excluded, and three digits
   is the smallest bound that leaves the default and CI values with
   obvious headroom. Why a glob and not `[ "$RUNS" -gt 999 ]`: verified
   on macOS `/bin/bash` 3.2.57 that `[ 99999999999999999999 -gt 999 ]`
   prints `integer expression expected` and **evaluates false**, exactly
   like the existing `-lt 1` check — an arithmetic upper bound would pass
   the same overflowing input straight through to `seq` and reproduce the
   hang. The glob rejects the value before any `[` sees it.

   Change the `case` to:

   ```bash
   case "$RUNS" in
     ''|*[!0-9]*|????*)
       echo "error: CUMULUS_BENCH_RUNS must be an integer from 1 to 999; got '$RUNS'" >&2
       exit 1
       ;;
   esac
   if [ "$RUNS" -lt 1 ]; then
     echo "error: CUMULUS_BENCH_RUNS must be an integer from 1 to 999; got '$RUNS'" >&2
     exit 1
   fi
   ```

   Keep the `-lt 1` check: it is what rejects `0`, `00`, `000` (all pass
   the glob). Verified outcomes of this exact `case` on bash 3.2:
   `3`/`999` accepted; `0`/`000` rejected by `-lt 1`; `1000`, `0003`,
   `-1`, `abc`, `''`, `9223372036854775807`, `99999999999999999999` all
   rejected by the glob. Note the one behaviour change beyond the hole:
   a leading-zero spelling with four or more characters (`0003`) is now
   rejected where it was previously accepted as 3 — acceptable, and the
   message ("an integer from 1 to 999") says so; `003` still works. The
   set-but-empty case is unchanged (`${CUMULUS_BENCH_RUNS:-3}` substitutes
   the default before validation; see the correction to Amendment 2 in
   `docs/plans/issue-26.md` — do not "fix" that).

   Update the header comment (`bin/bench-rebuild:21-22`) to
   `iterations per edit case, 1-999 (default 3 -> 6 samples each: append + restore)`
   or equivalent so the knob's range is stated where the knobs are listed.

   Check: `bash -n bin/bench-rebuild`; then the rejection paths through
   the real script — these exit at line ~62 before `rm -rf "$SCRATCH"`,
   before the backup, and before any `swift` invocation, so they are safe
   to run in the worktree:
   `CUMULUS_BENCH_RUNS=1000 bin/bench-rebuild; echo "exit=$?"` → the new
   message, `exit=1`, and it returns immediately (this is the hang case
   from the issue, now an error). Same for `99999999999999999999` and `0`.
   Do **not** run the script with a valid value — that starts a clean
   build. Prove the acceptance path with the probe in Test Strategy.

2. **Item 1 — footer `build system:` line (`bin/bench-rebuild:165-166`).**
   Replace the two lines with:

   ```bash
   BUILD_SYSTEM=$(swift build --help 2>&1 | grep -A2 -- '--build-system' | tr '\n' ' ' \
     | sed -n 's/.*default:[[:space:]]*\([[:alnum:]]*\).*/\1/p' || true)
   echo "build system: ${BUILD_SYSTEM:-unknown} (toolchain default)"
   ```

   Why this shape. The two help texts the issue quotes both carry the
   fact as `default: <word>` somewhere in the two lines after the
   `--build-system` header, but nowhere else in common:

   | Platform | `grep -A2 -- '--build-system'` yields | After `tr`+`sed` |
   |---|---|---|
   | macOS, Swift 6.4 | `  --build-system <build-system>` / `Specify the build system to use. (default: swiftbuild)` / `native - Native Build System (deprecated)` | `swiftbuild` |
   | Linux, `swift:6.2-noble` (6.2.4) | `  --build-system <build-system>` / `(values: native, swiftbuild, xcode; default: native)` / `-debug-info-format <debug-info-format>` | `native` |

   Both verified live on 2026-09-23 (macOS host and the container). The
   `tr '\n' ' '` join is deliberate: the Linux help wraps long option
   descriptions and *does* split `default:` from its value for a
   neighbouring option (`--explicit-target-dependency-import-check`:
   `default:` / `none` on the next line), so a single-line `sed` on
   `-A1 | tail -n1` — the issue's starting point — would print `unknown`
   the day `--build-system`'s description grows a word. Verified on a
   hand-made wrapped fixture that the joined form still yields `native`
   while the `-A1` form yields nothing. `-A2` rather than more so the
   greedy `.*default:` cannot reach the *next* option's `default:`
   (macOS's third line is `native - … (deprecated)`, Linux's is the next
   option header; neither contains `default:`). The `sed` is BRE with
   POSIX classes — BSD and GNU both accept it (memory: no `sed -i`, no
   GNU-only syntax in `bin/`). The parenthetical `(toolchain default)`
   states plainly what the table column already says — the script never
   passes `--build-system`, so this is the toolchain's default and the
   ~4× swiftbuild/native gap from PR #48 is why the line exists.

   Expected new output: `build system: swiftbuild (toolchain default)`
   on the dev Mac; `build system: native (toolchain default)` in the
   container. Fallback `unknown (toolchain default)` if the help changes
   shape entirely — still not a bug-looking line.

   Check: run just that pipeline (not the script) on macOS and, if Docker
   is available, in `swift:6.2-noble` — see Test Strategy for the exact
   commands. `bash -n bin/bench-rebuild` again.

3. **Item 6 — typo (`inner-loop.md:3`).** `the M0 epic's ("#17")` →
   `the M0 epic #17's` (the following `"measure rebuild time …" task`
   phrase is unchanged). Re-wrap the paragraph only if the line exceeds
   the doc's existing ~78-column wrapping; do not reflow neighbouring
   lines.

4. **Item 2 — CI scratch override (`inner-loop.md:215-216`).** Extend the
   "CI logs (when CI is enabled)" paragraph with a clause: both steps set
   `CUMULUS_BENCH_RUNS: "1"` and
   `CUMULUS_BENCH_SCRATCH: ${{ runner.temp }}/bench` (the scratch override
   keeps a cancelled or SIGKILLed run from stranding a few GB inside the
   cached `.build`), so reproducing CI's conditions locally means
   `CUMULUS_BENCH_RUNS=1 CUMULUS_BENCH_SCRATCH=/tmp/bench bin/bench-rebuild`
   or similar. Transcribe the env values from `.github/workflows/ci.yml:58-60`
   and `89-91`, not from the issue body.

5. **Item 3 — Docker recipe from a worktree (`inner-loop.md:201-206`).**
   Keep the existing `git clone` recipe as-is (it is right for a normal
   checkout). Add, directly under it, a short caveat and one workaround:
   from a *linked git worktree* the clone fails with
   `fatal: not a git repository` because the worktree's `.git` is a file
   whose `gitdir:` names a path outside the bind mount; use instead

   ```bash
   git archive --format=tar HEAD | docker run --rm -i -w /tmp swift:6.2-noble bash -c '
     mkdir cumulus && tar -x -C cumulus && cd cumulus && bin/bench-rebuild'
   ```

   This is the workaround #59's implementer used (verified 2026-09-23:
   exec bit survives `git archive`, no `.git` so the dirty-files
   pre-flight is skipped, which is fine because an archive of `HEAD` is
   clean by construction). Say that it archives `HEAD`, so uncommitted
   edits are not benched — that is the one behavioural difference from
   the clone recipe worth a clause. One workaround only; do not also
   document the read-only-mount variant.

6. **Item 5 — "Median of six" bullet (`inner-loop.md:234-246`).** Rewrite
   the *justification* sentences only. The bullet currently opens by
   arguing for the median from the first-warm-rebuild penalty and cites
   PR #48's 4.26/3.38 and 3.91/0.86 pairs; since `fe42295` that penalty
   is measured separately (the "Steady-state no-change" bullet at the end
   of the same list, and the warm-up column in the table), so all six
   edit samples are steady-state warm rebuilds. New opening, in
   substance: each edit case yields six steady-state samples (three
   appends, three restores — the warm-up penalty never enters them, it
   is reported on its own line; see the Steady-state no-change note
   below); the median is the baseline because one slow sample — a
   background process landing on one of the six — moves the min or max
   but not the median; the min is reported alongside so the spread is
   visible. Then keep the remainder of the bullet **verbatim** from "Run
   the bench with other heavy processes …" through "… rather than
   trusting a contended run as the canonical baseline." — that text is
   about spread and load and is still correct (its 3.491 s / 3.557 s and
   5.599 s figures are the table's own and must not be re-typed). Drop
   the PR #48 pairs from this bullet; § History already holds them.

7. **Item 1, doc half — § Method notes bullet.** Add a bullet (after
   "Steady-state no-change") stating that as of #60 the footer prints
   `build system: <value> (toolchain default)` — the value being the
   default parsed from `swift build --help` — and that the raw-output
   blocks above show the earlier format, which printed the help text's
   own line (`Specify the build system to use. (default: swiftbuild)` on
   macOS, `(values: …; default: native)` on Linux) and conveyed the same
   fact. This is the acceptance criterion's "note the format change in
   § Method notes instead" of retro-editing the blocks.

8. **Range in § How to reproduce "Knobs".** `CUMULUS_BENCH_RUNS (default
   3)` → `CUMULUS_BENCH_RUNS (1–999, default 3)`. Same paragraph as
   step 4's edit (`inner-loop.md:209-213`).

9. **Byte-identity check** (acceptance criterion 2) — run before the tick,
   and paste the result in the PR body:

   ```bash
   diff <(git show master:docs/perf/inner-loop.md | awk '/^## Baseline/,/^## How to reproduce/') \
        <(awk '/^## Baseline/,/^## How to reproduce/' docs/perf/inner-loop.md) && echo "baseline/raw/history: identical"
   ```

   That span is exactly § Baseline (table + prose), both `<details>`
   blocks and § History; it must print `identical`. Additionally
   `git diff master -- docs/perf/inner-loop.md` should show hunks only at
   line 3, § How to reproduce and § Method notes.

10. **Ledger.** Tick `#60` in `docs/issues/m0/README.md` ("Follow-ups filed
    during M0"). Then `bin/check`, `bash -n bin/bench-rebuild`, and open
    the PR with both results in the body. The PR body must also record
    the per-item disposition (all six fixed) since the acceptance
    criterion asks for fixed-or-declined per item.

## Test Strategy

There are no Swift tests for `bin/` scripts in this repo (`bin/check` is
the gate and never runs the bench; the bench is measurement, not code
under test), no goldens, no Mongo, no generator — so the proof is
shell-level and is recorded in the PR body rather than in a test target.
Nothing existing changes: no Swift test, golden, or fixture is touched, so
there is no regression question to answer.

**Syntax.** `bash -n bin/bench-rebuild` (acceptance criterion 3).

**Item 4 — rejection through the real script** (safe: the check runs
before the scratch `rm -rf`, the backup, and any `swift` call):

```bash
for v in 1000 0003 99999999999999999999 9223372036854775807 0 -1 abc; do
  CUMULUS_BENCH_RUNS="$v" bin/bench-rebuild; echo "$v -> exit=$?"
done
```

Every line must print the new "integer from 1 to 999" message and
`exit=1`, and the whole loop must return in well under a second —
`9223372036854775807` and the 20-digit value are the two inputs that hung
the reviewer's probes. **Acceptance through the extracted check** (never
run the script with a valid value — that starts a clean build):

```bash
for v in 1 3 999 003; do /bin/bash -c '
  RUNS="$1"; case "$RUNS" in ""|*[!0-9]*|????*) echo reject; exit;; esac
  if [ "$RUNS" -lt 1 ]; then echo reject; else echo ok; fi' _ "$v"; done
```

All four print `ok`. Run under `/bin/bash` (3.2 on macOS) — that is the
interpreter the shebang resolves to on the dev Mac; if Docker is present,
repeat the rejection loop in `swift:6.2-noble` (bash 5) via the `git
archive` recipe from step 5 with `bin/bench-rebuild` replaced by the loop.

**Item 1 — footer extraction on both platforms:**

```bash
# macOS host → expect: swiftbuild
swift build --help 2>&1 | grep -A2 -- '--build-system' | tr '\n' ' ' \
  | sed -n 's/.*default:[[:space:]]*\([[:alnum:]]*\).*/\1/p'
# Linux container → expect: native
docker run --rm swift:6.2-noble bash -c "swift build --help 2>&1 | grep -A2 -- '--build-system' | tr '\n' ' ' \
  | sed -n 's/.*default:[[:space:]]*\([[:alnum:]]*\).*/\1/p'"
```

Plus the wrapped-shape fixture (a three-line file whose second line ends
in `default:` and whose third is `native)`), which must also yield
`native`. If Docker is unavailable on the implementer's machine, say so in
the PR body and rely on the recorded Linux footer line in
`inner-loop.md:169` as the fixture — it is byte-for-byte the shape the
container produces.

**Byte identity** — the `diff <(awk …)` command in step 9; the PR body
quotes its `identical` output.

**Gate.** `bin/check` — unaffected by these files, but it is the merge
gate and CLAUDE.md requires its result in the PR body. The CLI generator
does not change, so `CUMULUS_GENERATOR_BUILD=1 swift test --filter
CumulusCLITests` is not required.

## Non-Goals

- **Running the benchmark**, on either platform, for any reason —
  including "to see the new footer in context". The footer line is
  proven by running its pipeline alone. Any re-run would produce new
  numbers and tempt a table edit, which the issue forbids.
- **Retro-editing the raw-output blocks** to the new footer format, or
  "tidying" anything else inside § Baseline / § History (e.g. the long
  load-average prose paragraph, the `(default)` suffix in the table's
  "Build system" column). Byte-identical means byte-identical.
- **Changing `.github/workflows/ci.yml`** — item 2 documents the override
  that already exists. Re-enabling CI is out of scope (CLAUDE.md).
- **Replacing the help-text scrape with a different source** (e.g.
  `swift build --verbose` output, `swift package describe`, or a
  toolchain-version table). The issue allows it ("or the line needs a
  different source entirely") but the parse above handles both real
  shapes plus wrapping; a new source is more script for no more truth.
- **A second worktree workaround** in the doc (the read-only mount of the
  main repo root). One is enough; two invites a comparison nobody needs.
- **Refactoring the pre-flight** into a function, normalising leading
  zeros (`$((10#$RUNS))` — silently wraps on overflow in bash, which is
  the very bug), collapsing the glob and `-lt 1` checks into one arm, or
  validating the other knobs (`CUMULUS_BENCH_KEEP`, `ALLOW_DIRTY` are
  compared as strings and cannot hang).
- **Touching `docs/plans/issue-26.md`** to retract its "footer nit is
  still not in scope" sentence, or any ADR. Plans are historical records.
- **Fixing other prose in `inner-loop.md`** that is not one of the six
  items (the Linux "stand-in" Method-notes bullet, the History wording).
  If the implementer spots something, file it; do not fold it in.
- **Ticking anything but the `#60` box** in the M0 ledger.

## Risks

- **Line-number drift again.** Master moved between the issue and this
  plan (#59/#80); if it moves again before implementation, re-locate by
  the anchors named in each step (heading text, the `docker run` block,
  the "Median of six" bullet), not by line number.
- **The byte-identity criterion is easy to break silently** with an
  editor that trims trailing whitespace or reflows Markdown tables. Run
  the step-9 `diff` before committing, and again after `swift format`
  (which does not touch `.md` or `bin/`, but the habit costs nothing).
- **Help-text shape is a moving target.** Swift 6.2 and 6.4 already
  differ; a future toolchain could rename the option or drop the
  `default:` token. The fallback prints `unknown (toolchain default)`
  rather than an empty or misleading value, and the M1 re-run will notice.
  Not a reason to build a version table now.
- **bash 3.2 vs 5 parity.** The glob arm and the `sed` BRE are POSIX;
  verified on 3.2 locally. The `tr '\n' ' '` leaves no trailing newline,
  which `$( … )` strips anyway — harmless, but do not "fix" by adding
  `echo` and thereby a stray space.
- **Docker may be absent or slow** for the Linux-side probes. They are
  confirmation, not the proof — the recorded Linux footer line is the
  authoritative fixture — so the PR is not blocked on a container.
- **Leading-zero regression** (`0003` now rejected) is intentional and
  documented in step 1; a reviewer may ask. The answer is that the glob
  is the only overflow-safe bound and that spelling was never documented.

## Complexity Assessment

**low** — two small, fully-probed shell edits with no build or test-target
impact plus four prose edits under a mechanical byte-identity check;
agrees with the issue's `complexity:low` label.
