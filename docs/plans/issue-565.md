# Issue #565: Chore: docs-only fast path for bin/check

## Understanding

`bin/check` is the local merge gate (CI is disabled). Today it always runs
five things in order: the golden-env guard, `swift format lint`, `swift build
--build-tests`, `swift test --skip-build`, and the queue soak. A branch that
only edits ledgers, ADRs, plans or skills (the #473 ledger PRs #552/#553 are
the issue's example) pays for all of it and proves nothing, because none of
those files reach the compiler or a test.

The issue asks for a fast path: when every path the branch changes against
`origin/master` is docs-only, `bin/check` skips lint, build, test and soak,
says so, and lists the paths. Everything else, and every case where the
answer is uncertain, runs the full gate exactly as now. `CUMULUS_FULL_GATE=1`
forces the full gate. CLAUDE.md records the rule.

Interpretations this plan is written against (each is a decision the issue
leaves open; flagging them so a reviewer can object):

1. **"Docs-only" is an allowlist, and it is narrower than the issue's
   prose.** The issue says "`docs/`, `.claude/`, Markdown and other
   non-Swift, non-build paths". "Any Markdown" is unsafe here:
   `Sources/cumulus/AppTemplate/README.md` is a bundled resource whose text
   the generator tests pin, and `Tests/**/README.md` sit beside goldens. The
   allowlist is exactly: `docs/**` (minus the carve-out in 2), `.claude/**`,
   and the two root files `CLAUDE.md` and `README.md`. Anything else,
   including `.github/`, `tools/`, `init/`, `docker-compose.yml`,
   `.gitignore`, `.swift-format` and any path nobody thought of, runs the
   full gate. That satisfies "any non-docs path (including an unknown one)
   runs the full gate".
2. **`docs/cli/**` is carved out of the allowlist.** Surveyed: the test
   suite reads two files under `docs/`, both in
   `Tests/CumulusCLITests/NewCommandTests.swift`
   (`docs/cli/db-prepare-output.md` at the `readmeDocPointerNamesASectionThatExists`
   test, `docs/cli/dev-output.md` in the stop-grace test). An edit there can
   fail a test, so it is not docs-only. The whole directory is carved out
   (three files today), not the two names. No test reads anything under
   `.claude/`, nor root `README.md` or `CLAUDE.md` (grepped `Tests/**/*.swift`
   for `"docs/`, `".claude/`, `"docs"`, `".claude"`, `"CLAUDE.md"`: only the
   `docs/cli` hits).
3. **"Whatever docs checks exist": none exist.** Surveyed: no markdown
   lint, link checker or docs script in the repo (`bin/` holds `check`,
   `check-docker`, `setup`, `bench-rebuild`, `demo-m0`; no `markdownlint`,
   `lychee`, `vale` configuration anywhere). The fast path therefore runs
   the golden-env guard and nothing else. Do not invent a docs check.
4. **`swift format lint` is skipped on the fast path.** It lints `Sources
   Tests Plugins` only; no allowlisted path is under those.
5. **An empty change set runs the full gate.** A checkout with no diff
   against `origin/master` (fresh clone, `master` itself, `bin/setup`) is
   not evidence of a docs-only change; it is somebody asking "does this tree
   pass". Full gate.
6. **`CUMULUS_FULL_GATE` forces the full gate when set to any non-empty
   value**, not only `1`. The variable only ever moves towards the safe
   side, so `CUMULUS_FULL_GATE=true` should not silently take the fast path.
   The documented spelling stays `CUMULUS_FULL_GATE=1`.
7. **The base is `git merge-base origin/master HEAD`**, not the
   `origin/master` tip, so a branch that is behind master is judged on its
   own changes and master's later Swift commits do not count against it. No
   `git fetch` in the gate (the gate stays offline); a stale `origin/master`
   can only make the diff larger, which fails closed.

The issue can be implemented as written; nothing in the codebase contradicts
the acceptance criteria.

## Milestone

M5 (the port of Prose to production). There is no Prose feature behind this;
it is repo tooling. The pull is M5's working rhythm: every port issue ends in
one or more ledger-only PRs against `docs/issues/m5/README.md` (the #473
ledger PRs #552 and #553 are the named cases), and each one holds a gate slot
for a full build, test run and soak. The owner approved the rule on
2026-12-17, which is why CLAUDE.md is to carry that date.

## ADR Coverage

No new API surface. `bin/check` is this repository's own gate; app developers
never run it. The generated app's gate
(`Sources/cumulus/AppTemplate/bin/check`) is a different file and is not
touched (see Non-Goals). No dependency is added.

## Files to Touch

- `bin/check` — add the classification function and the fast-path branch
  between the golden-env guard and the lint step; extend the header comment
  (what the fast path is, the allowlist, the carve-out and why, the escape
  hatch, that CI has no equivalent).
- `bin/setup` — call the gate as `CUMULUS_FULL_GATE=1 bin/check`. `bin/setup`
  verifies a machine; run on a docs-only branch it would otherwise take the
  fast path and verify nothing.
- `Tests/CumulusCLITests/GateScriptTests.swift` — new Swift Testing suite
  that runs a copy of the real `bin/check` in throwaway git repositories with
  a stub `swift` first on `PATH` (see Test Strategy).
- `CLAUDE.md` — Workflow section: one new bullet recording the rule, dated
  2026-12-17.
- `.claude/commands/preflight.md` — step 1 lists what `bin/check` runs and
  step 3 asks for pass/fail per step; add that a docs-only diff takes the
  fast path, that the report must say so and name the paths, and the escape
  hatch.
- `.claude/agents/issue-implementer.md` — step 6's parenthetical ("format
  lint, build with tests, test"): one clause, "or the docs-only fast path,
  which the report must name".
- `.claude/commands/implement-issue.md` — the build stage's step 4
  parenthetical: the same one clause.
- `docs/issues/m5/README.md` — insert the ticked box (exact text and
  placement in Order of Operations step 7).

Not touched, on purpose: `.github/workflows/ci.yml` (Non-Goals),
`Package.swift` (the new test file joins the existing `CumulusCLITests`
target, which already depends on `CumulusTestSubprocess`),
`Sources/cumulus/AppTemplate/bin/check`.

## Order of Operations

0. **Start from current master.** At planning time this checkout's `HEAD`
   (`73db545`) was four commits behind `origin/master` (`83f6d4e`); the
   commits touch only `docs/issues/m5/README.md` and `docs/plans/issue-449.md`.
   `git fetch origin master`, branch from `origin/master` (or rebase onto
   it), and locate every line below by content, not by line number.

1. **`bin/check`: the classification function.** Add it after the golden-env
   guard block and before `echo "== swift format lint =="`. The guard stays
   first and runs on both paths. The sketch below was run at planning time on
   macOS `/bin/bash` 3.2.57 and on bash 5.2.21 / git 2.43.0 in
   `swift:6.2-noble`, with the results in the table under Test Strategy. Keep
   it bash 3.2-safe: no `mapfile`, no associative arrays, no `"${array[@]}"`
   on a possibly empty array under `set -u`.

   ```bash
   gate_changed=""
   gate_reason=""
   docs_only() {
     if [ -n "${CUMULUS_FULL_GATE:-}" ]; then
       gate_reason="CUMULUS_FULL_GATE is set"
       return 1
     fi
     local base
     base=$(git merge-base origin/master HEAD 2>/dev/null) || {
       gate_reason="no merge base with origin/master"
       return 1
     }
     gate_changed=$(
       {
         git diff --name-only --no-renames "$base" &&
           git diff --name-only --no-renames --cached "$base" &&
           git ls-files --others --exclude-standard
       } 2>/dev/null | LC_ALL=C sort -u
     ) || {
       gate_reason="the changed paths could not be computed"
       return 1
     }
     if [ -z "$gate_changed" ]; then
       gate_reason="no changed paths against origin/master"
       return 1
     fi
     local path
     while IFS= read -r path; do
       case "$path" in
         docs/cli/*)
           gate_reason="$path is read by the test suite"
           return 1
           ;;
         docs/* | .claude/* | CLAUDE.md | README.md) ;;
         *)
           gate_reason="$path is not a docs-only path"
           return 1
           ;;
       esac
     done <<LIST
   $gate_changed
   LIST
     return 0
   }
   ```

   Why each piece is the way it is (do not "simplify" these away):
   - `git diff "$base"` (no `HEAD`) compares the merge base with the working
     tree: committed, staged and unstaged tracked changes in one call.
   - `git diff --cached "$base"` adds paths that are staged but reverted in
     the working tree. They would be in the next commit, so they count.
   - `git ls-files --others --exclude-standard` adds untracked files and
     leaves out ignored ones (`.build/`, `.env`, `.claude/worktrees/`).
   - `--no-renames` lists both sides of a rename, so `Sources/x.swift` moved
     to `docs/x.md` still shows the `Sources/` path.
   - The `&&` chain inside `{ }` plus the script's `pipefail` makes any
     failing git call fail the assignment (probed with a stub `git` that
     exits 128 on `ls-files`: full gate, reason "the changed paths could not
     be computed").
   - git's default path quoting is left on deliberately. A path with
     non-ASCII bytes or control characters is printed in double quotes, so it
     starts with `"`, matches no allowlist pattern, and runs the full gate. A
     file name containing a newline therefore cannot smuggle a second "path"
     into the list. No tracked file under `docs/` or `.claude/` has a
     non-ASCII name today.
   - In a `case` pattern `*` matches `/`, so `docs/*` covers every depth. The
     `docs/cli/*` arm must stay above it.

2. **`bin/check`: the branch.** Directly after the function:

   ```bash
   if docs_only; then
     echo "== docs-only fast path (#565) =="
     echo "Every changed path against origin/master is docs-only:"
     printf '%s\n' "$gate_changed" | sed 's/^/  /'
     echo "skipped: swift format lint, build, test, queue soak"
     echo "hint: CUMULUS_FULL_GATE=1 bin/check runs the full gate."
     echo "Gate passed (docs-only fast path; nothing was built or tested)."
     exit 0
   fi
   echo "== full gate: $gate_reason =="
   ```

   The rest of the script (lint, build, test, soak, the final `Gate
   passed.`) is unchanged, byte for byte. The fast path's last line is
   deliberately not the bare `Gate passed.`, so a pasted result cannot be
   mistaken for a full run. The `== full gate: … ==` line is new output on
   the ordinary path; nothing parses the gate's output (grepped `Gate
   passed`: only prose in `docs/demos/` and `docs/reviews/`).

3. **`bin/check`: the header comment.** Add a paragraph that states: the
   fast path and its three conditions for the full gate (escape hatch, no
   computable diff, any path off the allowlist, empty diff); the allowlist;
   that `docs/cli/` is carved out because `NewCommandTests` reads it, and
   that a test which starts reading another file under `docs/` or `.claude/`
   must add its directory to the carve-out in the same change; that the base
   is the merge base and the gate never fetches; and that the fast path is
   local only — `ci.yml` (disabled) has no equivalent, so "the guard plus the
   same four steps" still describes the full gate. Verify: `bash -n
   bin/check`.

4. **`bin/setup`.** Change the gate call to `CUMULUS_FULL_GATE=1 bin/check`
   with a one-line comment saying why. Verify: `bash -n bin/setup`.

5. **`Tests/CumulusCLITests/GateScriptTests.swift`.** Write the suite
   described under Test Strategy. Verify:
   `swift test --filter GateScriptTests`.

6. **Docs.**
   - `CLAUDE.md`, Workflow section: add a bullet directly after the "GitHub
     Actions CI is disabled …" bullet. Suggested text (adjust wording, keep
     every fact):

     > Docs-only fast path (2026-12-17, #565): when every path changed
     > against `origin/master` (committed since the merge base, staged,
     > unstaged and untracked) is under `docs/` or `.claude/`, or is the root
     > `CLAUDE.md` or `README.md`, `bin/check` skips lint, build, tests and
     > the soak, and prints the paths. `docs/cli/` is not docs-only (tests
     > read it). Any other path, an empty diff, a missing `origin/master` or
     > a diff git cannot compute runs the full gate; `CUMULUS_FULL_GATE=1`
     > forces it. A PR body that reports a fast-path run says so. A test that
     > starts reading a file under `docs/` or `.claude/` adds that directory
     > to the carve-out in `bin/check`.

   - `.claude/commands/preflight.md`, `.claude/agents/issue-implementer.md`,
     `.claude/commands/implement-issue.md`: the edits named in Files to
     Touch.

7. **Ledger.** In `docs/issues/m5/README.md`, insert this line on its own
   line directly after the line that starts `- [ ] #479 (53-m5-demo`:

   ```
   - [x] #565 — docs-only fast path for bin/check
   ```

   Keep exactly that placement. Two sibling PRs insert lines elsewhere in
   the same file; a different position makes a conflict.

8. **Gate.** Run `bin/check`. This change touches `bin/` and `Tests/`, so it
   must print `== full gate: bin/check is not a docs-only path ==` (or
   another non-docs path, whichever sorts first) and run everything. That
   line in the output is itself the first live proof; quote it in the PR
   body. The generator-build run (`CUMULUS_GENERATOR_BUILD=1 …`) is not
   needed: no generator file changes.

## Test Strategy

**One new Swift Testing suite, `GateScriptTests`, in
`Tests/CumulusCLITests/GateScriptTests.swift`.** It tests the real script
end to end; there is no dry-run flag and no sourced helper, so there is no
second code path that could drift from the one the gate runs.

Method (each case builds its own repository, so the suite needs no
`.serialized`):

- Make a temp directory (`FileManager.default.temporaryDirectory`, outside
  any git repository). Inside it create `repo/` and `stub/`.
- Copy the checkout's `bin/check` (`GeneratorTestSupport.repoRoot`) to
  `repo/bin/check`.
- Write `stub/swift`: a two-line `/bin/sh` script that appends `"$@"` to
  `swiftlog` in the current directory and exits 0. Mark it executable. The
  stub is what makes the test cheap and is how "nothing was built" is
  observed: no `swiftlog` means `swift` was never called.
- Seed `repo/` with `docs/a.md`, `Sources/a.swift`, `README.md` and a
  `.gitignore` holding `swiftlog` and `.build/` (otherwise the stub's log is
  itself an untracked, non-docs path). `git init -q -b master`, commit, then
  `git update-ref refs/remotes/origin/master HEAD` (a remote is not needed;
  the script only reads the ref), then `git checkout -q -b work`.
- Run every child through `GeneratorTestSupport.run` /
  `TestSubprocess.run` (the suspend-not-block helper; never
  `Process.waitUntilExit` in a test body). Invoke the script as
  `["bash", "<repo>/bin/check"]` so the exec bit of the copy does not matter.
- **Environment hygiene is load-bearing.** Build the child environment from
  the inherited one, then: prefix `PATH` with `stub/`; remove
  `CUMULUS_FULL_GATE`, `CUMULUS_UPDATE_GOLDENS` and `CUMULUS_SKIP_SOAK` (the
  outer gate may be running with the escape hatch set, which would turn
  every fast-path case red); remove `GIT_DIR`, `GIT_WORK_TREE` and
  `GIT_INDEX_FILE`; set `GIT_CONFIG_GLOBAL=/dev/null` and
  `GIT_CONFIG_NOSYSTEM=1`. Pass `-c user.name=t -c
  user.email=t@example.invalid -c commit.gpgsign=false` on every `git
  commit`.

Cases (name them for the behaviour; a parameterised `@Test(arguments:)` over
"setup → expected verdict" is fine for the full-gate rows). "Fast" means:
exit 0, output contains `== docs-only fast path (#565) ==`, contains each
changed path on its own indented line, ends with the fast-path `Gate passed
(…)` line, and `swiftlog` does not exist. "Full" means: exit 0, output
contains `== full gate: <reason> ==` with the reason shown, does not contain
`docs-only fast path`, and `swiftlog` holds exactly the four invocations in
order (`format lint --strict --recursive Sources Tests Plugins`, `build
--build-tests`, `test --skip-build`, `test --skip-build --filter
QueueSoakTests`) — that last check pins that the full gate is unchanged.

| Case | Setup after the seed | Expected (observed in the planning probe) |
|---|---|---|
| committed docs | edit `docs/a.md`, commit | Fast; lists `docs/a.md` |
| unstaged docs | edit `docs/a.md` | Fast |
| untracked docs, `.claude/`, root README | new `docs/new.md`, new `.claude/x.json`, edit `README.md` | Fast; lists all three |
| staged deletion of a doc | `git rm docs/a.md` | Fast |
| ignored file present | edit `docs/a.md`, create `.build/x.o` | Fast; `.build/x.o` not listed |
| branch behind master | commit a docs edit on `work`; commit a Swift edit on `master`; move `refs/remotes/origin/master` to it | Fast (merge base, not tip) |
| committed docs plus untracked Swift | commit docs edit, create `Sources/new.swift` | Full: `Sources/new.swift is not a docs-only path` |
| staged Swift reverted in the working tree | edit and `git add Sources/a.swift`, restore its content | Full: `Sources/a.swift is not a docs-only path` |
| unknown path | create `Other.txt` | Full: `Other.txt is not a docs-only path` |
| Markdown outside the allowlist | create `Sources/T/README.md` | Full |
| rename out of `Sources/` | `git mv Sources/a.swift docs/a.swift.md`, commit | Full: `Sources/a.swift …` |
| `docs/cli/` | create `docs/cli/x.md` | Full: `docs/cli/x.md is read by the test suite` |
| non-ASCII docs name | create `docs/é.md` | Full (git quotes the path) |
| no change | nothing | Full: `no changed paths against origin/master` |
| no `origin/master` | edit docs, `git update-ref -d refs/remotes/origin/master` | Full: `no merge base with origin/master` |
| diff cannot be computed | edit docs; add a second stub dir first on `PATH` whose `git` exits 128 for `ls-files` and `exec`s the real git otherwise (resolve the real path in the test) | Full: `the changed paths could not be computed` |
| escape hatch | edit docs, `CUMULUS_FULL_GATE=1` | Full: `CUMULUS_FULL_GATE is set` |
| guard still first | edit docs, `CUMULUS_UPDATE_GOLDENS=1` | exit 1, the existing error text, no `swiftlog`, no fast-path line |

Mapping to the acceptance criteria: rows 1–6 prove criterion 1; rows 7–13
criterion 2; rows 14–16 criterion 3; row 17 criterion 4. Criterion 5 is a
docs edit, checked by reading the diff.

**One tripwire case in the same suite** for the carve-out, because the
carve-out is the one place this design can fail open: scan every
`Tests/**/*.swift` file except `GateScriptTests.swift` itself (it holds
`"docs/…"` fixture paths) and expect that every occurrence of `"docs/` is
followed by `cli/` and that `".claude/` does not occur. It passes on master
today (three hits, all `docs/cli/`). State its limit in the test's doc
comment: it sees only literals that start with the directory name, so a path
assembled from components gets past it; the CLAUDE.md sentence covers that
case by convention. Keep it to a plain substring scan, about twenty lines;
do not build a parser.

**Existing tests and goldens:** none change. No golden is involved. No
MongoDB is needed by the new suite. `git` and `bash` are present on macOS
and in `swift:6.2-noble` (both probed), so the suite needs no skip.

**Linux:** `CumulusCLITests` runs on Linux. The script and the driver were
probed in a `swift:6.2-noble` container with the same verdicts as macOS. If
the implementer wants the Swift suite itself proven there, run `swift test
--filter GateScriptTests` in the container from a copy on its native
filesystem.

**Manual check for the PR body:** after committing, make a scratch docs-only
edit (for example a blank line in `docs/plans/issue-565.md`) on a branch
whose only other difference from `origin/master` is docs — or simply note
that the next ledger-only PR will exercise it — and do not claim a live
fast-path run that did not happen. This PR's own run is a full gate.

## Non-Goals

- **No docs check.** No markdown lint, link checker, spell checker or
  ledger validator. None exists; the issue says to run what exists.
- **No dry-run flag, no `bin/lib/`, no sourced helper file.** The stub-`swift`
  test covers the real script.
- **No change to `.github/workflows/ci.yml`.** CI is disabled; `.github/` is
  not on the allowlist anyway. If CI is re-enabled, a `paths-ignore` twin is
  a follow-up issue, not this one.
- **No change to `Sources/cumulus/AppTemplate/bin/check`** (the generated
  app's gate) and no generator golden changes. Generated apps have no ledger
  problem.
- **No partial gates.** Not "lint only when only Swift comments changed",
  not "skip the soak when `Sources/CumulusQueue` is untouched", not
  per-target test selection. Two outcomes only: fast path or full gate.
- **No widening of the allowlist** to "any `*.md`", `tools/`, `init/`,
  `.github/`, `docker-compose.yml` or dotfiles. Each needs its own argument
  that nothing in the gate reads it.
- **No `git fetch`** and no network use in the gate.
- **No change to `/implement-issue`'s or the reviewer's process** beyond the
  one-clause wording edits; in particular the review stage is not skipped
  for docs-only PRs.
- **No new test target** and no `Package.swift` edit.
- **Do not edit accepted ADRs** to mention the fast path.

## Risks

- **A future test reads a new docs path.** Then a docs-only edit could
  break master through the fast path. Mitigations: the tripwire test, the
  CLAUDE.md sentence, the header comment. Residual gap: paths built from
  components.
- **The escape hatch leaking into the suite.** If the child environment is
  not scrubbed, running `CUMULUS_FULL_GATE=1 bin/check` (which `bin/setup`
  now does) fails every fast-path case. The scrub list in Test Strategy is
  required, not optional.
- **Inherited git state.** `GIT_DIR` and friends, a global `commit.gpgsign`,
  or `init.defaultBranch` on the developer's machine would break the
  throwaway repositories; hence the explicit `-b master`, the `-c` flags and
  the two `GIT_CONFIG_*` variables.
- **bash 3.2.** macOS runs `/usr/bin/env bash` as 3.2.57 unless Homebrew's
  is first on `PATH`. The sketch is verified there; edits to it need the
  same care (see step 1).
- **Stale `origin/master`.** The gate judges against whatever the local ref
  says. A stale ref makes the diff bigger (full gate), never smaller, as
  long as the branch was cut from a commit at or after that ref. A branch
  cut from an older commit than the local `origin/master` is handled by the
  merge base.
- **Shared ledger file.** Two sibling PRs edit `docs/issues/m5/README.md`;
  the placement in step 7 is fixed to avoid a conflict.
- **Trust in the printed result.** A fast-path "pass" says nothing about
  the Swift tree. The distinct last line and the CLAUDE.md rule ("a PR body
  that reports a fast-path run says so") are what keep that honest.

## Complexity Assessment

low — about forty lines of bash that were prototyped and probed on both
platforms, one test file in an existing target using existing subprocess
helpers, and wording edits; no API, no dependency, no golden.
