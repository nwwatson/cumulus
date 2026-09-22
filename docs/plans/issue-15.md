# Issue #15: Chore: toolchain alignment, golden CI step, repo tidy-ups

## Understanding

Four small housekeeping items that all touch the merge gate. Blockers #9
(golden harness) and #24 (CI branch triggers) are both closed, so the
issue is unblocked. Audited criterion by criterion against `master`
(the issue was drafted 2026-09-08, before most of M0 landed):

| # | Criterion | State on master | Remaining |
|---|-----------|-----------------|-----------|
| 1 | `Package.swift` says `swift-tools-version:6.1`; CI/PRD §7 say Swift 6.2+ | Still 6.1 (`Package.swift:1`). `Sources/cumulus/AppTemplate/Package.swift:1` is also 6.1 while its own `Dockerfile` and `.github/workflows/ci.yml` build on `swift:6.2-noble`. Nothing in either manifest depends on 6.1 semantics (probe below). No reason for 6.1 is recorded anywhere. | Raise both to 6.2. |
| 2 | "CI gains a step that fails when golden files drift" | `Tests/CumulusTemplatesTests/GoldenTests.swift` runs every fixture in check mode by default and records an `Issue` on any mismatch; `Tests/CumulusViewTests/CompiledGoldenTests.swift` checks the `CompiledGoldens/` copies against the corpus. Both run under the plain `swift test` step in `bin/check` and in the dormant `ci.yml`. So drift already fails the gate. The one hole: `GoldenRunner.isUpdating` reads `CUMULUS_UPDATE_GOLDENS` from the environment, and `GoldenTests.fixture` returns early in update mode — a gate run in a shell where that variable is exported **rewrites the goldens and passes**. The harness comment says "CI never sets it" but nothing enforces that. | Make the gate refuse to run with `CUMULUS_UPDATE_GOLDENS` set; mirror the step in `ci.yml`; fix the comments that point only at `ci.yml`. |
| 3 | `docker-compose.yml` mounts `./init`, not in the repo | `init/.gitkeep` **is** tracked (`git ls-files init` → `init/.gitkeep`). Missing: the one-line README. | Add `init/README.md`. |
| 4 | `.claude/commands/preflight.md` and `bin/setup` agree on exact invocations | `bin/setup` calls `bin/check` (agrees by construction). `preflight.md` step 1 lists the three steps in prose and spells the last one `swift test`, while `bin/check` runs `swift test --skip-build`. After item 2 adds a step, the prose list is wrong again unless updated. | Make `preflight.md` list exactly what `bin/check` does, in order, with the real flags. |

**Interpretation adopted for criterion 2 (flagged, not silent).** The
criterion says "CI gains a step". GitHub Actions has been disabled since
2026-09-18 (CLAUDE.md, commit `9db140f`, `gh workflow list --all` →
`CI disabled_manually`), and CLAUDE.md names `bin/check` as the merge
gate in its place. `ci.yml`'s header and `bin/check`'s header each declare
the other their twin ("if you change a step here, change it there"). So
"CI" is read as **the merge gate**, which today is `bin/check` and, once
re-enabled, `ci.yml`. The plan puts the golden guard in both, keeping the
twin rule literal. It does **not** put the guard inside the harness
(e.g. `isUpdating` ignoring the variable when `CI=true`): that would
protect only GitHub, not `bin/check`, and it would change tested harness
behaviour for a policy that belongs to the gate. The drift *detection*
itself is not re-implemented — `GoldenTests` is the detector and #9
already landed it; a second `--filter "Golden files"` run would run the
corpus twice for no new information.

**Interpretation adopted for criterion 3.** With a README in `init/` the
`.gitkeep` is redundant (the README keeps the directory tracked). The
plan replaces `.gitkeep` with `README.md` rather than carrying both. If
the reviewer prefers the literal "a `.gitkeep` and a README", keep both —
it changes nothing else.

**Probe results for criterion 1 (2026-09-21).** Two `git archive` copies
of `HEAD`, one with the tools version edited to `6.2`:
- `swift package dump-package` on Swift 6.4 (Xcode 26): the JSON differs
  only in the package path and `"toolsVersion": "6.2.0"`. No platform,
  setting, language-mode or product change.
- Same command inside `swift:6.2-noble`: identical to the local 6.2 dump
  except a null `defaultLocalization` key the 6.2 encoder omits.
- `swift package resolve` on the 6.2 copy: `Package.resolved` byte-identical.
- `platforms: [.macOS(.v15)]` stays — PRD §7 says macOS 15+. No
  `swiftLanguageModes` override exists; the default stays Swift 6 at
  both tools versions (`swiftLanguageVersions: null` in both dumps).
- What 6.2 *unlocks* and this plan does not use: `treatAllWarnings(as:)`
  / `treatWarning(_:as:)` (SE-0480) and `defaultIsolation` (SE-0466).
  `docs/plans/issue-4.md` declined `-warnings-as-errors` because 6.1
  lacked the setting; that decision is not reopened here (see Non-Goals).

## Milestone

**M0 — Compiler + skeleton** (PRD §5, epic #17). `docs/issues/m0/README.md`
lists `#15 — Chore: toolchain, golden CI, tidy` as the next unticked box
after #13, ahead of the demo script (#27) and the epic exit. The Prose
need is indirect but real: the M0 exit ritual and every later milestone
merge through this gate, and the port's generated app (`cumulus new`)
inherits the toolchain floor. PRD §7 locks the toolchain at Swift 6.2+;
this issue makes the manifests say so.

## ADR Coverage

**No new API surface.** Nothing here is app-developer-facing: no type,
signature, template syntax or CLI flag changes. No accepted ADR governs
the toolchain (that is PRD §7, "Toolchain (locked)") or the golden gate
(that is CLAUDE.md → Testing and the #9 harness). No dependency is added
and ADR 0002's template language is untouched, so no `/design-api` and no
ADR. If the implementer is tempted to use the 6.2-only manifest settings
(warnings-as-errors, default isolation), that is a separate decision —
see Non-Goals.

## Files to Touch

- `Package.swift` — line 1: `// swift-tools-version:6.1` → `6.2`. Nothing else.
- `Sources/cumulus/AppTemplate/Package.swift` — line 1: same bump, so the generated app's manifest agrees with its own `Dockerfile` (`FROM swift:6.2-noble`) and `ci.yml`. Counts as a CLI-generator change under CLAUDE.md → Workflow (the gated generator test must run).
- `bin/check` — new first step: exit non-zero with a one-line message if `CUMULUS_UPDATE_GOLDENS` is set in the environment; update the header comment ("three steps" → the guard plus the three steps; name `.github/workflows/ci.yml` as the twin).
- `.github/workflows/ci.yml` — in `test-linux` and `test-macos`, a step before "Run tests" named for what it guards (golden files are checked, never blessed) that runs the same refusal; update the header comment to match `bin/check`. Dormant until CI is re-enabled; kept in sync per the twin rule.
- `.claude/commands/preflight.md` — step 1 lists `bin/check`'s steps exactly: the golden-mode guard, `swift format lint --strict --recursive Sources Tests Plugins`, `swift build --build-tests`, `swift test --skip-build`. Step 3's report line gains "confirm the goldens ran in check mode".
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift` — doc comment on `isUpdating` (lines 7–8): "CI never sets it — see .github/workflows/ci.yml" → name `bin/check` as the gate that refuses it, with `ci.yml` as its twin. Comment only.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — line 230: same wording fix ("CI never sets it" → the gate refuses to run with it set; points at `bin/check`).
- `.claude/commands/golden.md` — line 20: same parenthetical.
- `init/README.md` — new, one line: files dropped here (`.js`/`.sh`) run once on the `mongodb` container's first start via `/docker-entrypoint-initdb.d`; empty on purpose; see `docker-compose.yml`.
- `init/.gitkeep` — delete (the README keeps the directory tracked). Judgment call; see Understanding.
- `docker-compose.yml` — the volume comment (lines 26–27) gains a pointer to `init/README.md`. Optional; one line.
- `docs/issues/m0/README.md` — tick `#15` in the same PR.

Not touched: `Package.resolved` (verified unchanged), `.swift-format`,
`bin/setup` (already delegates to `bin/check`; its "Install Swift 6.2+"
message already matches PRD §7), `CLAUDE.md` (its one-line summary of
`/preflight` is a summary, not the invocation list; the criterion names
`preflight.md` and `bin/setup`).

## Order of Operations

1. **Toolchain.** Bump `Package.swift` to `6.2`. Run `swift build
   --build-tests` locally (Swift 6.4). Confirm `git diff Package.resolved`
   is empty. Then bump `Sources/cumulus/AppTemplate/Package.swift`.
   Verifiable: both files' first line; a clean local build.
2. **Linux probe for step 1.** In a `swift:6.2-noble` container on its
   native filesystem (`git clone` the branch inside the container, not a
   bind mount — see `docs/perf/inner-loop.md` for the reason), run
   `swift package dump-package` and `swift build --build-tests`. This is
   the CLAUDE.md-prescribed substitute for the disabled `test-linux` job;
   6.2 is exactly the toolchain the bump must not exclude. Verifiable:
   both commands exit 0.
3. **Golden guard in `bin/check`.** Add the refusal as the first step,
   before lint, so it costs nothing. Suggested shape (bash 3.2-safe,
   matches the script's `set -euo pipefail`):
   ```bash
   echo "== golden files: check mode =="
   if [ -n "${CUMULUS_UPDATE_GOLDENS:-}" ]; then
     echo "error: CUMULUS_UPDATE_GOLDENS is set; the gate checks goldens, it never blesses them." >&2
     echo "hint: unset CUMULUS_UPDATE_GOLDENS, or run 'CUMULUS_UPDATE_GOLDENS=1 swift test' outside the gate and commit what it wrote." >&2
     exit 1
   fi
   ```
   Refuse rather than `unset`: an operator who exported the variable
   meant to bless something, and a gate that silently flips their intent
   is the same class of surprise as one that silently blesses. Update the
   header comment. Verifiable: `CUMULUS_UPDATE_GOLDENS=1 bin/check` exits
   1 in under a second with that message; `bin/check` proceeds.
4. **Twin step in `ci.yml`.** Add the same check as a named step in
   `test-linux` and `test-macos` before "Run tests"; update the header
   comment so the twin claim stays true. Verifiable: `yamllint`-free
   sanity — `gh workflow view` is not available while disabled, so read
   the diff against `bin/check` by hand. Do **not** re-enable CI to test
   it (Non-Goals).
5. **Comment/doc alignment.** `GoldenRunner.swift` doc comment,
   `Goldens/README.md`, `golden.md`, `preflight.md` (full invocation list
   with real flags, in `bin/check` order). Verifiable: `grep -rn "CI never
   sets it"` returns nothing; `preflight.md`'s list matches `bin/check`
   line for line.
6. **`init/`.** Add `init/README.md`, delete `init/.gitkeep`, add the
   pointer comment in `docker-compose.yml`. Verifiable: `git ls-files
   init` → `init/README.md`; `docker compose config` still parses (no
   Docker start needed).
7. **Ledger.** Tick `#15` in `docs/issues/m0/README.md`.
8. **Gate.** `bin/check` (all steps), then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
   (required because the AppTemplate manifest changed — ~3 minutes; it
   nests a full build of a generated app against this checkout, which is
   the real test that a 6.2 consumer manifest resolves a 6.2 cumulus).
   State both results in the PR body.

Steps 1–2, 3–5 and 6 are independent of each other; 8 depends on all.

## Test Strategy

- **Existing suites are the test for criterion 1.** `swift build
  --build-tests` + `swift test --skip-build` on macOS (Swift 6.4) and the
  step-2 container build on Swift 6.2. No test file changes; no golden
  moves — the tools version does not touch the compiler, the plugin, or
  `TemplateCompiler`'s naming (a golden that moves here is a false
  positive and a bug in the change, not a refresh).
- **`CumulusCLITests` with `CUMULUS_GENERATOR_BUILD=1`** proves the
  generated app still builds and tests against the bumped framework.
  `NewCommandTests` asserts on `name:` and the `.package(...)` line only,
  not the tools version, so no assertion changes.
- **Golden guard**: shell-level, not Swift Testing — the gate scripts
  have no test harness and adding one for a four-line guard is
  over-engineering. Manual verification is the two commands in step 3;
  record both outputs in the PR body. The harness's own `GoldenHarnessTests`
  ("update mode rewrites the expectation in place", etc.) are unchanged
  because `GoldenRunner`'s behaviour is unchanged — only a comment moves.
- **No golden or fixture files change.** If `bin/check` reports a golden
  diff after step 1, stop: that is a regression to investigate, not a
  refresh to bless.
- **`docker compose config`** for criterion 3 (parses the file; does not
  pull images).

## Non-Goals

- **Do not add `treatAllWarnings(as: .error)` / `treatWarning` or
  `.defaultIsolation` to `Package.swift`** just because 6.2 makes them
  available. `docs/plans/issue-4.md` chose to read warnings off the build
  log; turning them into errors is a policy change that needs its own
  issue (suggest filing "Package.swift: warnings-as-errors now that
  tools 6.2 allows it" as an M0 follow-up). Same for the AppTemplate.
- **Do not move the guard into `GoldenRunner`** (e.g. ignore
  `CUMULUS_UPDATE_GOLDENS` when `CI` is set). Reasoned in Understanding.
- **Do not re-implement drift detection** — no `git diff --exit-code`
  after tests, no second `swift test --filter "Golden files"` step. Check
  mode writes nothing, so a diff step would always pass; a filtered run
  would run the corpus twice.
- **Do not re-enable GitHub Actions** (`gh workflow enable CI`) to test
  the `ci.yml` step; it was disabled for billing reasons and re-enabling
  is the user's call, not this issue's. The `ci.yml` edit is kept in sync
  under the twin rule and verified by reading.
- **No new CI jobs** beyond lint / test-linux / test-macos / the two
  generator jobs that already exist; no SwiftLint (issue body, PRD §7).
- **Do not touch `bin/bench-rebuild`** or `docs/perf/inner-loop.md`; the
  bench is measurement, not the gate (#26), and its numbers were taken
  under 6.1 manifests but on 6.2/6.4 toolchains — the tools version does
  not change what compiles.
- **Do not add a `.env.example`** even though `docker-compose.yml`
  mentions `MONGODB_URI in .env`; nothing in the repo reads it yet and
  no criterion asks for it. Mention it in the PR body as a possible
  follow-up if it bothers the reviewer.
- **Do not rewrite `preflight.md`'s report format** or fold `bin/setup`
  into it; only the invocation list must agree.
- **Do not seed `init/` with anything** (no index bootstrap, no fixture
  data). It stays empty; the README says why.

## Risks

- **A 6.1-only toolchain can no longer build the package.** That is the
  point (PRD §7), but say it in the commit body so a `git bisect` reader
  understands the failure mode. Xcode 26 ships Swift 6.2, so the macOS
  runner in `ci.yml` (`Xcode_26.app`) is unaffected.
- **`ci.yml` is unverifiable until CI is re-enabled.** A YAML slip there
  will surface only when someone runs `gh workflow enable CI`. Mitigate by
  keeping the step trivially small and reading it against `bin/check`.
- **Exported `CUMULUS_UPDATE_GOLDENS` in a developer's shell** will now
  block `bin/check` where before it silently passed. That is the intended
  behaviour change; the error message names the fix.
- **The generator test takes ~3 minutes** and is required by CLAUDE.md
  for this PR; do not skip it because the change was "one line".
- **Worktree checkouts** need `.package(name: "cumulus", path:)` for the
  generator test's nested build; that is already how `NewCommandTests`
  spells it, no action.

## Complexity Assessment

**low** — agrees with the `complexity:low` label. Every edit is one line
or a four-line shell guard, the tools-version bump was probed on both
toolchains with no semantic change, `Package.resolved` does not move, no
test or golden changes, and the only time cost is the mandatory
generator build run.

## Addendum — review round 1 (PR #61)

Implemented as commit `efe0117` on `issue-15-toolchain-golden-tidy`
(PR #61). The review found no blocking findings: all four criteria met,
and the criterion-2 reinterpretation was verified empirically (a
perturbed golden fails `GoldenTests` under plain `swift test`;
`CUMULUS_UPDATE_GOLDENS=1 swift test` reports passed while writing 42
untracked files). The three items below are cleanups; nothing above this
line changes. The fix re-run does exactly these three things.

### A1. `GoldenRunner.swift` oversells the CI twin

`Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift:7-9`
currently reads:

```swift
    /// Set `CUMULUS_UPDATE_GOLDENS=1` to bless the current output. `bin/check`
    /// — the gate — refuses to run with it set; its twin `.github/workflows/ci.yml`
    /// does the same.
```

"does the same" is false as enforcement. In GitHub Actions the variable
can only reach a step's environment through an `env:` block in the same
workflow file (or a prior step writing `$GITHUB_ENV`); repository/org
variables are not auto-exported. The `ci.yml` step can therefore only
catch an edit to `ci.yml` itself — an edit that could delete the step in
the same hunk. It stays (twin-rule hygiene) but must be described as a
mirror, not equal protection. Replace the three lines with:

```swift
    /// Set `CUMULUS_UPDATE_GOLDENS=1` to bless the current output. `bin/check`
    /// — the gate — refuses to run with it set. `.github/workflows/ci.yml`
    /// carries a mirror of that step for the twin rule only: on GitHub the
    /// variable can reach a job solely through the workflow file itself, so
    /// the mirror documents the policy rather than enforcing it.
```

Doc comment only; `isUpdating`'s body is unchanged. Do not remove the
`ci.yml` step (lines 47–52 and 78–83), and do not touch
`Goldens/README.md` or `golden.md` — both already say "the gate
(`bin/check`) refuses" without claiming CI equivalence.

### A2. `bin/check:17` still says "same three steps"

`bin/check:4-6` was updated to "the guard plus the same three steps",
but the tail of the generator paragraph (`bin/check:15-17`) still reads:

```
# --filter CumulusCLITests`, ~3 minutes) — skipped here and in the three
# steps below, and run instead as CI's own generator-linux/generator-macos
# jobs, so this file's "same three steps" stays literally true.
```

That is the stale-comment defect this PR exists to fix. Replace those
three lines with:

```
# --filter CumulusCLITests`, ~3 minutes) — skipped here and in the steps
# below, and run instead as CI's own generator-linux/generator-macos
# jobs, so this file's "the guard plus the same three steps" stays
# literally true.
```

No behaviour change; `bin/check` still exits 1 with
`CUMULUS_UPDATE_GOLDENS` set and proceeds without it.

### A3. File the follow-up issue the PR body promised

The PR body says the Swift 6.2-only manifest settings are "worth a
follow-up issue"; none exists. File it with `gh issue create` and add
its box to `docs/issues/m0/README.md` in the same commit (CLAUDE.md →
Workflow).

**Title:** `Package.swift: warnings-as-errors now that tools 6.2 allows it`

**Labels:** `area:ci`, `kind:chore`, `complexity:low` — the set the
other M0 follow-ups of this shape use (#60 is the model). No `blocked`,
no `needs-adr`: a `SwiftSetting` is not app-developer-facing API.

**Body** (use the M0 follow-up shape: `## Milestone & why now`, the
decision, `## Acceptance Criteria`, `## Out of scope`):

> ## Milestone & why now
>
> M0 follow-up from #61 (issue #15). #15 raised `swift-tools-version`
> to 6.2, which unlocks `SwiftSetting.treatAllWarnings(as:)` /
> `treatWarning(_:as:)` (SE-0480) and `defaultIsolation` (SE-0466).
> #15's plan listed adopting them as a Non-Goal: `docs/plans/issue-4.md`
> chose to read warnings off the build log because 6.1 had no setting,
> and turning warnings into errors is a policy decision, not a side
> effect of a tools-version bump. CLAUDE.md already treats warnings as
> debt ("list them, don't hide them"); this issue decides whether the
> compiler should enforce that.
>
> ## Acceptance Criteria
> - [ ] Inventory the warnings a clean `swift build --build-tests`
>       prints today on macOS (Swift 6.4) and in `swift:6.2-noble`;
>       record them in the PR body. Zero is the expected answer — if
>       not, fix or justify each before flipping the switch.
> - [ ] Decide `treatAllWarnings(as: .error)` per target vs. a package
>       default, and whether `Sources/cumulus/AppTemplate/Package.swift`
>       (the generated app) gets the same — an app developer's first
>       warning becoming a build failure is a DX choice; state it.
> - [ ] `defaultIsolation`: decide and record "not adopted" unless a
>       named M1 need pulls it (no speculative settings).
> - [ ] `bin/check` and the container probe stay green; the generator
>       test (`CUMULUS_GENERATOR_BUILD=1 swift test --filter
>       CumulusCLITests`) runs if the AppTemplate manifest changes.
>
> ## Out of scope
> Any other 6.2 manifest feature; SwiftLint (PRD §7); changing the
> toolchain floor again.

**Ledger box** — append under "Follow-ups filed during M0" in
`docs/issues/m0/README.md`, following the existing pattern
(`- [ ] #<n> — <title> (from #<source>; <note>)`), with `<n>` filled in
once `gh issue create` returns the number:

```
- [ ] #<n> — Package.swift: warnings-as-errors now that tools 6.2 allows it (from #15; deferred Non-Goal)
```

### Deliberately left alone (raised in review; do not reopen)

- **`init/.gitkeep` is not restored.** Reviewer's verdict: README-only
  is acceptable; the criterion's two-file wording was a recipe written
  before the directory existed. The Understanding section's judgment
  call stands.
- **The guard's predicate stays `-n "${CUMULUS_UPDATE_GOLDENS:-}"`**,
  not `== "1"` to match `GoldenRunner.isUpdating`. Refusing the wider
  set (`=0`, `=yes`, empty-but-exported is not refused since `-n` is
  false) is the safer side of the mismatch; an operator who exported
  any value meant something by it.
- **`init/README.md`'s `.sh` claim is not hedged.** Whether
  `mongodb-atlas-local` runs `.sh` as well as `.js` from
  `/docker-entrypoint-initdb.d` is pre-existing wording carried from
  `docker-compose.yml`'s comment, not introduced by this PR.

## Addendum — review round 2 (PR #61)

Round 1's fixes landed as `ccb0408`. Round 2 was a fresh reviewer: no
blocking findings, all four criteria re-verified independently
(including its own perturbed golden). It endorsed two of round 1's three
declines and overturned the third. Three items; nothing above this line
changes except where an item says so.

### B1. `init/README.md` (and `docker-compose.yml:26`): the `.js`/`.sh` claim was asserted, not verified

Round 1 declined hedging this as "pre-existing wording carried from
`docker-compose.yml`". That reasoning was wrong: this PR *created*
`init/README.md`, so copying the claim into it is making the claim, and
this branch's thesis is that comments assert no more than is verified.
Round 2 established the compose image `mongodb/mongodb-atlas-local:8.0`
boots via `/usr/local/bin/runner server` (a Go binary), not the stock
`docker-entrypoint.sh`, and that a grep of the binary supports `.js` at
best and `.sh` not at all.

**Planner verification (2026-09-22, image present locally).** Rather
than trade one unverified enumeration for another, the behaviour was
probed directly: a scratch directory holding `a.js` (inserts one
document into `probe.markers`) and `b.sh` (writes `/out/sh-marker` to a
second bind mount) was mounted at `/docker-entrypoint-initdb.d` on
`mongodb/mongodb-atlas-local:8.0`, run with `docker run -d` and the same
`runner server` entrypoint the compose file uses.
- First start: `markers.countDocuments()` → `1` (~15 s after boot) and
  `sh-marker` exists. **Both `.js` and `.sh` run.**
- `docker restart` of the same container (marker file removed first):
  count still `1`, no new `sh-marker`. **Neither re-runs.**
So the enumeration and the "once" are true for this image tag. The
defect is provenance, not content; the fix states what was verified and
against what, so the next reader does not have to redo the probe or
distrust it.

Replace the whole of `init/README.md` (one line) with:

```
Scripts dropped here (`.js` or `.sh`) run once, on the `mongodb` container's first start, via its `/docker-entrypoint-initdb.d` mount — verified 2026-09-22 on `mongodb/mongodb-atlas-local:8.0` (both extensions run; neither re-runs on restart). Empty on purpose; see `docker-compose.yml`.
```

Replace `docker-compose.yml:26-27` (the two comment lines above the
`./init` mount) with:

```
      # Optional: .js/.sh scripts in ./init run once on first start (e.g. seed
      # data or index bootstrap). Verified on this image tag — see init/README.md.
```

Keep the two in sync: the README carries the date and the probe result,
the compose comment points at it. If the image tag ever moves, the
README's "verified on" line is the thing to re-run and re-date.

### B2. `GoldenRunner.swift:9-11` now understates in the other direction

Round 1's replacement says the `ci.yml` mirror "documents the policy
rather than enforcing it". Round 2 re-checked every route by which a
bare `CUMULUS_UPDATE_GOLDENS` could reach a step (`env:` at
workflow/job/step level, `$GITHUB_ENV` from a prior step, `vars.*` and
secrets, container `ENV`, self-hosted runner environment) and confirmed
there is no ambient route on this repo's hosted runners — but the mirror
*does* enforce one thing: a future `env: CUMULUS_UPDATE_GOLDENS` added to
`ci.yml` fails the job unless the guard is deleted in the same edit.
"Rather than enforcing it" is therefore inaccurate in the inverted
direction. Replace lines 7–11 with:

```swift
    /// Set `CUMULUS_UPDATE_GOLDENS=1` to bless the current output. `bin/check`
    /// — the gate — refuses to run with it set. `.github/workflows/ci.yml`
    /// mirrors that step for the twin rule: GitHub gives a job no ambient
    /// environment for the variable to arrive through, so the mirror guards
    /// against exactly one thing — a future `env:` edit to the workflow itself.
```

Doc comment only; `isUpdating`'s body is unchanged. No other file
repeats the "documents rather than enforces" phrasing (round 1 confined
it to this comment), so nothing else moves.

### B3. Guard ordering in `ci.yml`: move it first, in both jobs

`bin/check` runs the guard as its first step; `ci.yml` runs it after
"Build (tests included)" in `test-linux` (lines 47–52) and `test-macos`
(lines 78–83). The twin rule is the mirror's only reason to exist, so the
mirror runs at the same point. There is no argument for the current
placement: the guard is a shell `if` costing nothing, and failing before
a multi-minute build is strictly better than after it. Move the
`Golden files are checked, never blessed` step, unchanged, to directly
after `actions/checkout@v4` in both jobs (before "Cache SwiftPM" —
`bin/check` has no cache step, and "first" means first). The step text
itself does not change. No other job gets the step: `lint`,
`generator-linux` and `generator-macos` do not run the golden corpus.

Verifiable by reading: in each of the two jobs the step order is
checkout → guard → cache → build → test → bench.

### Not acted on this round (recorded so they are not raised again)

- **`ccb0408`'s commit message says "6 skips"; the gate reports 2.** The
  6 came from `grep -c "skipped"` matching substrings in test names such
  as "codegen is skipped". The commit is pushed; rewriting its message
  needs a force-push and is not worth it. The round-2 commit message
  carries the correction explicitly: the true figure is **2 skips** —
  MongoDB unreachable, and the gated generator build.
- **Both commits are authored `nwwatson@hey.co`, not `hey.com`,** from
  this worktree's git config. Pre-existing; `master` already mixes both;
  fixing it would rewrite both commits. Not this PR's to fix.
- **Round-1 declines a fresh reviewer independently endorsed are
  settled:** `init/.gitkeep` is not restored (README-only), and the
  guard's `-n "${CUMULUS_UPDATE_GOLDENS:-}"` predicate is not narrowed to
  `== "1"` (the wider refusal is the safer side).
