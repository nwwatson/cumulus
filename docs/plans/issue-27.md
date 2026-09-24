# Issue #27: M0 demo script: clone → bin/setup → cumulus new → cumulus dev → edit → rebuild

## Understanding

M0's exit ritual is a sentence in the epic (#17: "Clone → `bin/setup` →
`cumulus dev` → edit a template → it rebuilds and renders. `cumulus new
hello` builds and serves a compiled-template page with a layout and one
component."). This issue turns it into (a) a by-hand walkthrough,
`docs/demos/m0.md`, and (b) a script, `bin/demo-m0`, that automates the
non-interactive part in a temp dir and exits non-zero on the first failed
assertion, then links both from `docs/WORKFLOW.md` step 5 and the epic's
"Exit ritual". Nothing in the framework changes; every printed line the
script greps already exists and is frozen by `docs/cli/dev-output.md`.

Where the issue text and the codebase disagree (the plan follows the
code):

1. **The page is `app/views/pages/home.html`, not
   `app/views/home/index.html`.** #12's plan (line 128) flagged this for
   #27; the generated app (`Sources/cumulus/AppTemplate/app/views/`) has
   `layouts/application.html`, `pages/home.html`, `components/greeting.html`.
   The walkthrough names those three files.
2. **`cumulus` is not on `PATH` in M0** (#12's decision; the generated
   README says so). `cd hello && bin/setup && cumulus dev` in the issue's
   sketch becomes the README's real invocation:
   `"$(cd ../cumulus && swift build --show-bin-path)/cumulus" dev`.
3. **`swift run cumulus new hello --path .` creates `hello/` inside the
   framework checkout** (untracked, not gitignored). The walkthrough uses
   a sibling — `swift run cumulus new ../hello --path .` — which the
   generator accepts (`validate(name:)` takes the last path component;
   `relativePath` yields `../cumulus`). The epic line's `cumulus new
   hello` is still what runs; only the destination differs.
4. **`cumulus dev` has no port flag; the port is Vapor's default 8080**
   (`DevRunner` launches `App serve` with no arguments; the template's
   `configure.swift` sets nothing). The script therefore does not "pick a
   free port": it checks 8080 is free before starting and fails fast with
   a clear message if not. Adding `--port` is a Non-Goal (new CLI
   surface, needs its own issue).
5. **The first `built in` number is not a cold build.** The walkthrough's
   app `bin/setup` (and the script's `swift build --product App`) already
   compiled `App`, so `cumulus dev`'s first build is a near no-op and
   prints a few seconds. The rebuild number after the edit is the one
   worth pasting. Both docs say this so nobody compares the wrong figure
   against `docs/perf/inner-loop.md` § History.
6. **`curl` is not in the `swift:6.2-noble` image** (probed 2026-09-24:
   `curl`, `nc`, `lsof` missing; `pkill`, `ps`, `timeout`, `git`, `tar`
   present; bash 5.2). The Linux recipe installs it; the script refuses
   to start without it.
7. **CI is disabled** (CLAUDE.md, 2026-09-18). The issue's Tests section
   asks for a `workflow_dispatch` job; see ADR Coverage / Non-Goals for
   the decision: no workflow file, a `swift:6.2-noble` container recipe
   in the walkthrough instead.

Two acceptance boxes are partly human work: "run by hand once on macOS
and once on Linux; output pasted on the epic" and "the epic's Exit ritual
links the script". The split is stated in Order of Operations steps 9–11.

## Milestone

**M0 — Compiler + skeleton.** PRD §5: "Every milestone ends with a
running, deployable artifact and a demo script"; the M0 accept line is
"clone → bin/setup → cumulus dev → edited template rebuilds and renders".
`docs/WORKFLOW.md` step 5 closes a milestone by running that script, and
`docs/issues/m0/README.md` lists #27 as the last M0 issue before "Run the
demo end to end" and "Tick epic #17". The Prose need is the port itself:
the Prose port repo will be created with `cumulus new prose --path
../cumulus` and developed under `cumulus dev` (#12's plan, Milestone) —
this script is the first proof that loop works end to end on both
platforms. #57 (closed) already handed this issue the output contract it
greps.

## ADR Coverage

**No new API surface.** Two files under `bin/` and `docs/`, a line in
`docs/WORKFLOW.md`, a checklist tick, and a GitHub issue edit. No type,
command, flag, template syntax, or printed string is added or changed. The
strings asserted on are the four ASCII anchors `docs/cli/dev-output.md`
freezes.

**Decision: no `.github/workflows` `workflow_dispatch` job.** Reasons:

- The acceptance boxes (what the reviewer grades) do not mention it; only
  the Tests section does, and it was written before CI was switched off.
- `gh workflow disable CI` disabled the workflow *named* CI. A new
  dispatch-only workflow file would be live, not inert — runnable and
  billable — while being unverifiable from this repo until someone
  dispatches it. The YAML would also need `apt-get install curl` (item 6)
  that nothing here can test. Shipping untested YAML is exactly what the
  local-gate rule replaced.
- The repo's rule since 2026-09-18 is "probe Linux-only faults in a
  `swift:6.2-noble` container on its native filesystem"; every Linux
  number recorded since (#26, #59, #82) came from the
  `git archive | docker run` recipe in `docs/perf/inner-loop.md`, which
  the walkthrough reuses verbatim with `bin/demo-m0` in place of
  `bin/bench-rebuild`. The image is already pulled on the dev Mac.

If CI is re-enabled later, a follow-up can add the job with the recipe
from `docs/demos/m0.md` as its body; note that in the PR, do not add it
now.

## Files to Touch

- `bin/demo-m0` — **new, executable (mode 100755).** Bash 3.2-portable
  driver: builds `cumulus`, generates `hello` into a temp dir with `--path
  <repo>`, builds the app, starts `cumulus dev` into a log, waits on the
  `docs/cli/dev-output.md` anchors, `curl`s and asserts, edits
  `home.html`, waits for `rebuilt in `, asserts again, shuts down; EXIT
  trap always kills the children and removes the temp dir.
- `docs/demos/m0.md` — **new.** The by-hand walkthrough of the epic's
  acceptance line, step by step (command, expected output, what failure
  looks like), naming the three template files, citing
  `docs/cli/dev-output.md`, a section on `bin/demo-m0` and its knobs, and
  the Linux container recipe.
- `docs/WORKFLOW.md` — step 5 (line 75) links `bin/demo-m0` and
  `docs/demos/m0.md` as "the demo script" for M0.
- `docs/issues/m0/README.md` — tick line 112 (`#27`). Lines 113–114 ("Run
  the demo end to end", "Tick epic #17") stay unticked: they are the
  user's exit ritual.
- GitHub, not a file: `gh issue edit 17` appends one paragraph to the
  epic's "Exit ritual" linking `bin/demo-m0` / `docs/demos/m0.md`
  (step 10). After merge, `gh issue comment 17` with the macOS and Linux
  outputs (step 11).

Not touched, deliberately: `Sources/cumulus/**` (including
`AppTemplate/` — no generator change, so no `CUMULUS_GENERATOR_BUILD=1`
run is needed), `docs/cli/dev-output.md` (already says #27 greps it),
`docs/perf/inner-loop.md` (numbers from the demo go on the epic, not in
the perf tables — the demo measures a different thing than the bench),
`.github/workflows/ci.yml`, `bin/check`, `bin/setup`.

## Order of Operations

1. **Read the contract, not the code.** `docs/cli/dev-output.md` is the
   only source for the anchors: `built in `, `rebuilt in `,
   `still serving the previous build`, `nothing to serve yet`. Do not
   transcribe any other line from `DevLoop.swift`/`DevRunner.swift` into
   an assertion. (The informational lines — `building App…`, `server
   exited …`, `tailwind: …` — may appear in the walkthrough's "what you
   will see" prose, marked as not-contract, never in an assertion.)

2. **Write `bin/demo-m0`.** Same header shape as `bin/bench-rebuild`
   (purpose, knobs, portability note, "safe to Ctrl-C", manual cleanup if
   SIGKILLed). Structure:

   - `set -euo pipefail`; `cd "$(dirname "$0")/.."`; `REPO=$PWD`.
   - Pre-flight, each with a one-line `error:` and `exit 1`:
     `command -v swift`; `command -v curl` (message names
     `apt-get install -y curl` for the container); port free:
     `curl -s -o /dev/null http://127.0.0.1:8080/` must exit **7**
     (connection refused — verified on macOS curl; GNU curl documents the
     same); any other status means something is already listening, print
     "port 8080 is in use; `cumulus dev` serves on Vapor's default port
     and has no port flag".
   - Knobs (env, all optional): `CUMULUS_DEMO_TIMEOUT` seconds to wait for
     each build anchor (default `900`, validated by digit-count glob like
     `CUMULUS_BENCH_RUNS`), `CUMULUS_DEMO_KEEP=1` keep the temp dir
     (~3 GB `.build`), `CUMULUS_DEMO_DIR` use this directory instead of a
     fresh `mktemp -d` (must not exist or be empty — the generator
     refuses otherwise).
   - Temp dir: `mktemp -d "${TMPDIR:-/tmp}/cumulus-demo-m0.XXXXXX"` —
     the explicit-template form is the one that works on both BSD and
     GNU `mktemp` (`-t` differs). `APP="$TMP/hello"`; `LOG="$TMP/dev.log"`.
   - Traps: `trap cleanup EXIT` and `trap 'exit 130' INT TERM`, installed
     before anything is spawned. `cleanup` (see step 3) must be safe to
     run at any point — `${DEV_PID:-}` unset-safe.
   - Build the CLI (untimed): `swift build --product cumulus` in `$REPO`,
     then `CUMULUS_BIN="$(swift build --show-bin-path)/cumulus"`; assert
     it is executable. Never assume `.build/debug` (it is
     `.build/out/Products/Debug` under swiftbuild on macOS and
     `.build/<triple>/debug` on Linux).
   - Generate: `"$CUMULUS_BIN" new "$APP" --path "$REPO"`; print its
     `create  …` lines. Assert the three template files and
     `Package.swift` exist.
   - Build the app, timed with the `bash 3.2` `TIMEFORMAT=%R` idiom from
     `bin/bench-rebuild` (`timed` helper), command
     `swift build --product App` run with `--package-path "$APP"` — the
     same product `cumulus dev` builds, so dev's first build is a no-op
     and the demo does not wait minutes twice. Print
     `cold build (App): N.NNNs` — informational, for the epic paste.
   - Start dev: `"$CUMULUS_BIN" dev "$APP" >"$LOG" 2>&1 &`;
     `DEV_PID=$!`. Absolute app path because the CLI resolves relative
     paths against its own cwd. Everything the children print lands in
     the same log (the contract doc says so); the script never reads the
     terminal.
   - `wait_for_anchor <anchor> <count> <seconds>`: once per second,
     `grep -c -- "$anchor" "$LOG"` (note `grep -c` exits 1 on zero
     matches — use it inside `[ … ]`/`if` or append `|| true`) until the
     count is ≥ `<count>`; on each tick also fail fast if
     `nothing to serve yet` or `still serving the previous build` appears
     (the demo has no expected failure, so either anchor is a failed
     assertion, reported with `tail -n 40 "$LOG"`), or if
     `kill -0 "$DEV_PID"` fails (dev exited). Counts, not presence, so the
     rebuild wait cannot be satisfied by an earlier line; and
     `rebuilt in ` contains `built in `, which is why the first wait asks
     for `built in ` ≥ 1 *before* any edit, and the second for
     `rebuilt in ` ≥ 1.
     *(Superseded by Amendment 1 § Should Fix 2: the rationale is
     misstated and the second wait becomes n+1 over a snapshot taken
     before the edit.)*
   - `wait_for_page <needle> <seconds>`: once per second, `curl -s
     http://127.0.0.1:8080/` and succeed when the body contains
     `<needle>`; timeout 60 s. Polling, not a single request, because the
     anchor is printed *before* `.restartServer` — the old server can
     still answer for a few hundred ms, and Vapor's bind is not instant.
   - Assertions, first page: the component's markup
     `<p class="greeting">Hello, world!</p>` (the same string
     `AppTests` pins), the layout's `<title>hello</title>`, and the page's
     `<h1>Hello from Cumulus</h1>`; plus the marker below is **absent**.
   - Edit: append one line to `$APP/app/views/pages/home.html`:
     `<p class="demo-edit">Edited by bin/demo-m0</p>` (`printf … >>`;
     no `sed -i`). Then `wait_for_anchor 'rebuilt in ' 1 "$TIMEOUT"`,
     then `wait_for_page '<p class="demo-edit">Edited by bin/demo-m0</p>' 60`.
   - Shut down: `kill -TERM "$DEV_PID"`, then the bounded wait from
     step 3; assert dev exited and that the page is gone (`curl` exits 7
     again within 10 s) — that is the "always kills the child processes"
     proof for the success path.
   - Summary block (this is what gets pasted on the epic):
     `grep -E 'built in |rebuilt in ' "$LOG"`, the cold-build seconds, and
     the same footer as `bin/bench-rebuild` (toolchain line, build system
     from `swift build --help`, OS, hardware) — copy the footer code, do
     not invent a new shape. End with `Demo complete.`

3. **`cleanup` (EXIT trap).** In order: remember `$?`; if `DEV_PID` is set
   and alive, `kill -TERM` (SIGTERM is what `DevRunner` documents for "a
   script"; do **not** use SIGINT — a background job started with `&` in
   a non-interactive shell has SIGINT ignored by POSIX, and `cumulus dev`
   only acts on a signal it receives), wait up to 30 s with `kill -0`
   polling (a TERM that lands mid-`swift build` is acted on when the
   build returns — the loop is synchronous), then `kill -KILL` and
   `wait "$DEV_PID"`. Then an orphan sweep, best-effort:
   `pkill -f "$(basename "$TMP")" 2>/dev/null || true` — the temp dir's
   random leaf is unique and appears in the `App serve` binary path and
   in any `swift-build`/`swift-frontend` worker's arguments; guard with
   `command -v pkill` (present on macOS and in `swift:6.2-noble`).
   *(Superseded by Amendment 1 § Blocking: the leaf is not unique when
   `CUMULUS_DEMO_DIR` is set, and the pattern is a regex. The sweep
   becomes a fixed-string match on the canonical `"$APP/"`.)* Then
   `rm -rf "$TMP"` unless `CUMULUS_DEMO_KEEP=1` (on failure, print the
   log path first and keep the log even when deleting the `.build`: copy
   `dev.log` to `"${TMPDIR:-/tmp}/cumulus-demo-m0.log"` before the rm).
   Exit with the remembered status. Do not use `timeout(1)` anywhere
   (absent on macOS).

4. **Run it on macOS** from a clean worktree (`bin/demo-m0`; ~3–5 min:
   the temp app's `.build` is cold, so Vapor compiles once). Fix until it
   exits 0. Then run a forced failure to prove the trap: `CUMULUS_DEMO_TIMEOUT=1
   bin/demo-m0` must exit non-zero, print the log tail, and leave no
   `App serve` behind (`pgrep -f 'hello/.build'` empty). Also Ctrl-C it
   mid-wait once: exit 130, no orphans, temp dir gone.

5. **Write `docs/demos/m0.md`.** Sections, in this order:
   - *What this proves* — quote epic #17's acceptance line; note the last
     clause ("CI green …") is met by `bin/check` locally plus the Linux
     container run since CI is disabled (link CLAUDE.md).
   - *Prerequisites* — Swift 6.2+ (Xcode 26+ on macOS), `curl`, port
     8080 free, ~3 GB disk for the app's `.build`, MongoDB optional (both
     `bin/setup`s only warn).
   - *Output contract* — one paragraph: every asserted line comes from
     `docs/cli/dev-output.md`; list the four anchors; say the
     informational lines are not asserted on.
   - *Steps 1–6*, each with **Run** (the command), **Expect** (verbatim
     where stable), **Failure looks like**:
     1. `git clone git@github.com:nwwatson/cumulus.git && cd cumulus && bin/setup`
        — expect `Gate passed.` / `Setup complete.`; failure: the gate's
        own `error:` lines; the MongoDB `warning:` is not a failure.
     2. `swift run cumulus new ../hello --path .` — expect one
        `create  <path>` line per generated file (transcribe the real
        list from your run, do not pin an order); failure:
        `'…' is not a valid application name`, `… already exists and is
        not empty`, `no Cumulus checkout at …`.
     3. `cd ../hello && bin/setup` — expect `Gate passed.`; this is the
        cold build (minutes; cite § History of `docs/perf/inner-loop.md`
        for the shape of the number, do not quote a figure).
     4. `"$(cd ../cumulus && swift build --show-bin-path)/cumulus" dev`
        — expect `building App…` (informational), then `built in N.Ns`
        (contract; small, because step 3 already built), then Vapor's
        server line (informational). Open http://localhost:8080. Name the
        three files that produce the page — `app/views/layouts/application.html`
        (layout, `<title>` and `<main>`), `app/views/pages/home.html`
        (page, `@layout(...)`, `<h1>`, `<Greeting name="world" />`),
        `app/views/components/greeting.html` (component,
        `<p class="greeting">Hello, world!</p>`) — and the controller
        that renders it. A `tailwind:` line and a 404 for
        `/tailwind.css` are expected without the Tailwind binary
        (asset pipeline is M1). Failure: `nothing to serve yet` with
        compiler diagnostics above it pointing at an `.html:line`.
     5. Edit `app/views/pages/home.html` (add a line), save — expect
        `rebuilt in N.Ns`; reload shows it. Failure:
        `still serving the previous build` — the old page stays up, the
        diagnostic names the template line; fix it and it rebuilds.
     6. Ctrl-C — expect the prompt back and nothing listening on 8080.
   - *Automated: `bin/demo-m0`* — what it does (the step list), knobs,
     exit codes, where the log goes on failure, and that its summary
     block is what gets pasted on the epic.
   - *On Linux* — the `git archive` recipe from `docs/perf/inner-loop.md`
     with `apt-get update -qq && apt-get install -y -qq curl` before
     `bin/demo-m0`, and the note that it archives `HEAD` (commit first).
     Say explicitly it runs on the container's native filesystem, not a
     bind mount.
   - *Recording the result* — paste both summaries on epic #17; the perf
     tables are not updated by the demo.

6. **Edit `docs/WORKFLOW.md` step 5** to read: "…run the demo script
   (`bin/demo-m0`; the by-hand walkthrough is `docs/demos/m0.md`), paste
   its macOS and Linux output on the epic, tick the epic, and only then
   expand the next one."

7. **Tick `#27`** in `docs/issues/m0/README.md` (line 112).

8. **Gate and PR.** `bin/check` (nothing Swift changed, but the gate is
   the rule). Stage paths explicitly — never `git add -A`
   (`.claude/agent-memory/**` is versioned). Confirm `git ls-files -s
   bin/demo-m0` shows mode `100755`. Commit body names M0. PR body:
   `bin/check` result, the full macOS `bin/demo-m0` summary block, and
   the workflow_dispatch decision from ADR Coverage.

9. **Linux run (implementer, if Docker is available):**
   `git archive --format=tar HEAD | docker run --rm -i -w /tmp
   swift:6.2-noble bash -c 'apt-get update -qq && apt-get install -y -qq
   curl >/dev/null && mkdir cumulus && tar -x -C cumulus && cd cumulus &&
   bin/demo-m0'`. Budget 10–15 min (cold Vapor build in the container).
   Paste the summary in the PR body beside the macOS one. If Docker is not
   available, say so in the PR body; the user runs it.

10. **Epic "Exit ritual" link** (`gh issue edit 17 --body-file`): fetch
    the body with `gh issue view 17 --json body -q .body`, append after
    the `bin/bench-rebuild` paragraph: "Run `bin/demo-m0` once on the
    development Mac and once in `swift:6.2-noble` (`docs/demos/m0.md`
    § On Linux) and paste both summary blocks here before closing." Do
    not tick or otherwise edit the epic's task boxes.

11. **After merge:** `gh issue comment 17` with both summary blocks
    (macOS from step 4/8, Linux from step 9). This mechanically satisfies
    "output pasted on the epic"; whether the user re-runs at close time
    is their call and is what WORKFLOW step 5 now says.

## Test Strategy

`bin/demo-m0` **is** the test; no Swift test, golden, or Mongo test is
added or changed, and no existing test or golden changes (nothing under
`Sources/` or `Tests/` moves). The generator's gated nested-build test
(`NewCommandTests` "generated app builds and serves the page") stays the
unit-level proof that a `cumulus new` app builds; the demo is the
process-level proof that `cumulus dev` serves it and rebuilds on an
edit.

What the script must demonstrably do before the PR opens, all recorded in
the PR body:

- **Green path, macOS:** exits 0; the summary shows one `built in ` line
  and one `rebuilt in ` line; the three first-page assertions and the
  post-edit assertion passed; `curl` exits 7 after shutdown; temp dir
  removed; `pgrep -f 'hello/.build'` empty afterwards.
- **Green path, Linux** (`swift:6.2-noble`, native fs, via the recipe in
  step 9): same, with the summary footer showing `build system: native`.
- **Red path:** `CUMULUS_DEMO_TIMEOUT=1 bin/demo-m0` exits non-zero
  through the `wait_for_anchor` timeout, prints the log tail and the
  kept log path, and leaves no children. `Ctrl-C` during the first wait
  exits 130 with the same cleanup.
- **Pre-flight paths:** with something listening on 8080 (e.g. `python3
  -m http.server 8080` in another terminal) the script exits 1 before
  building anything; with `curl` shadowed (`PATH=/nonexistent:$PATH`
  won't do — use a temp dir containing a `curl` that `exit 1`s, or just
  trust the `command -v` guard and note it) it exits 1 naming `curl`.

Doc checks (reviewer-facing, no tooling): every backticked line in
`docs/demos/m0.md`'s **Expect** fields that is a contract line appears
verbatim in `docs/cli/dev-output.md`; the three file paths in step 4
exist under `Sources/cumulus/AppTemplate/app/views/`; the `create` list
matches a real run.

## Non-Goals

- **No `--port` (or any) flag on `cumulus dev`**, and no edit to the
  template's `configure.swift` to read `PORT`. New CLI/app surface; file
  an issue if a busy 8080 turns out to be common. The script fails fast
  instead.
- **No `.github/workflows` file** (see ADR Coverage). Do not re-enable CI
  either.
- **No breakage step in the script** (introduce a syntax error → expect
  `still serving the previous build` → fix). The AC lists the steps
  exactly; the walkthrough describes that outcome under "failure looks
  like" and #13's manual plan already exercised it. A follow-up if the
  user wants it asserted.
- **No Tailwind assertion** beyond nothing: do not assert on the
  `tailwind:` lines (informational per the contract) or on
  `/tailwind.css`; do not install the standalone binary. M1.
- **No MongoDB** anywhere in the demo; the generated app does not use it
  in M0.
- **No numbers in docs.** The demo's timings go on the epic comment (and
  the PR body). Do not add rows to `docs/perf/inner-loop.md`, do not
  quote figures in `docs/demos/m0.md` or in the script's header (standing
  rule from #82: scripts point at the doc, never quote figures).
- **No `bin/setup` in the script's app step** — `swift build --product
  App` only. `bin/setup` (lint + build-tests + test) is the walkthrough's
  step 3, where a human sees it; in the script it would double the
  runtime and test nothing the generator test does not already.
- **No shared shell library** between `bin/bench-rebuild` and
  `bin/demo-m0` (a `bin/lib.sh` for `timed`/footer). Copy the ~20 lines;
  two scripts is not a pattern yet.
- **No edits** to `docs/issues/m0/04-m0-demo-script.md` (a filed draft;
  `/expand-milestone` must not re-create it), to `docs/cli/dev-output.md`,
  to `Sources/cumulus/AppTemplate/README.md`, or to the epic's task
  checkboxes (several closed issues are unticked there; that is the
  user's exit ritual, not this PR's).
- **No Swift rewrite** of the driver (`cumulus demo`, a test target that
  spawns dev). A bash script is what the issue asks for and what
  `bin/bench-rebuild` established.

## Risks

- **Timing.** A cold Vapor build in the temp dir is ~2.5 min on an
  M-series Mac and longer in the arm64 container; the 900 s default and
  the "pre-build with the same command dev uses" step keep the anchor
  waits short. If `swift build --product App` and dev's own build ever
  diverge (dev gains flags), the first `built in ` becomes a full rebuild
  and the 900 s bound is what saves the script — keep the knob.
- **Orphans on SIGKILL of the script itself.** The EXIT trap cannot run;
  the header documents `pkill -f cumulus-demo-m0` as the manual sweep.
  The `pkill -f "$(basename "$TMP")"` sweep inside the trap is
  best-effort and matches on a random leaf, so it cannot hit unrelated
  processes. *(Wrong when `CUMULUS_DEMO_DIR` is set — PR #98 review,
  Blocking; superseded by Amendment 1.)*
- **Port 8080 races.** The pre-flight only proves the port was free at
  start. Acceptable for a demo; the fail-fast message tells the user what
  to look for.
- **`/var/folders` temp dirs on macOS** exercise the #84 path
  (symlinked `/var`): `cumulus new` canonicalises with `realpath`, and
  `AppGenerator.relativePath` computes `..` counts against the resolved
  ancestor, so the generated `Package.swift` points at the right
  checkout. If the script's generated app fails to resolve `cumulus`,
  that is a #84 regression, not a demo bug — check `Package.swift`'s
  `path:` first.
- **Log interleaving.** Child output shares the log; the anchors are
  unique fragments and counted, so interleaving cannot produce a false
  positive, but a *partial* line from a child buffered across a contract
  line is theoretically possible. Anchoring on fragments (not `^`) is the
  contract's own advice and is robust to that.
- **`curl` follows IPv6 first for `localhost` on macOS.** The script uses
  `127.0.0.1`, which is also what Vapor binds by default; the walkthrough
  tells the human to open `localhost:8080` (browser fallback is fine).

## Complexity Assessment

**low — agree with `complexity:low`.** The hard parts of this loop
(signal handling, child supervision, Linux `waitUntilExit`, output
contract) were solved and pinned by #13/#56/#57; the script only sends
one SIGTERM to one pid, greps four frozen strings, and polls `curl`. The
work is ~150 lines of careful bash 3.2 plus a walkthrough, and its
verification is a run on each platform rather than new Swift tests. The
one place an implementer can go wrong — ordering the pre-flight, trap,
spawn, and count-based waits — is spelled out in steps 2–3.

---

## Amendment 1 — PR #98 review

PR #98 implements the plan above; its review (posted as a comment on the
PR) found one blocking defect and three should-fixes in `bin/demo-m0` and
`docs/demos/m0.md`, plus nits. This amendment is the plan for the fix-up
commit on the same branch. It supersedes the marked sentences in Order of
Operations steps 2–3 and the "Orphans on SIGKILL" Risk; everything else
above stands. `docs/WORKFLOW.md` and `docs/issues/m0/README.md` are not
touched again.

### Decisions

**Blocking — orphan sweep.** `pkill -f "$(basename "$TMP")"` is replaced
by a fixed-string sweep on the canonical absolute app directory with a
trailing slash, `"$APP/"`. Facts established while planning (2026-09-24,
macOS 27 + `swift:6.2-noble`):

- `pkill`/`pgrep -f` patterns are **extended regexes on both platforms**.
  An unbalanced `(` in the pattern makes pgrep exit 2 on both (macOS:
  `Cannot compile regular expression`; procps: `regex error: Unmatched
  (`), which the current `2>/dev/null || true` would turn into a silently
  skipped sweep; `*`/`|`/`.` broaden the match. So escaping is not just a
  `.`-in-`cumulus-demo-m0.XXXXXX` nicety — a user-supplied
  `CUMULUS_DEMO_DIR` makes the pattern's validity and reach unpredictable.
  A regex is the wrong tool; the sweep matches with `awk`'s `index()`
  (fixed string) instead.
- **SwiftPM canonicalises the package path.** `swift build --show-bin-path
  --package-path /var/folders/…/T//cumulus-demo-m0.X/repo` (a symlink)
  printed the `/Users/…` real path. `DevRunner` launches `App` at
  `<show-bin-path>/App` and runs `swift build` with cwd = the app, so the
  `App serve` process and the swift-build workers carry the **realpath**
  (`/private/var/…` on macOS) in their argv, while `mktemp -d` returns the
  unresolved `/var/folders/…/T//…` form (the `//` is `TMPDIR`'s trailing
  slash). A sweep on `"$APP/"` therefore only matches if `TMP` is
  canonicalised (`cd … && pwd -P`) *before* `APP` is derived and passed to
  `cumulus new`/`cumulus dev`. Canonical in ⇒ canonical out; one needle
  suffices.
- `ps -eo pid=,args=` works on both platforms and does **not** truncate
  argv when piped (a 7109-character `swift-frontend` line on macOS, a
  705-character line in the container, identical with `-ww`). `awk`
  (`/usr/bin/awk`, mawk) is in the image; `ENVIRON` works on both.
  Passing the needle through the environment rather than as an `awk`
  argument keeps the needle out of `awk`'s own argv, so the sweep cannot
  match itself.

Shape (prose, not code — the implementer writes it): a `sweep_orphans`
function, called from `cleanup` after `stop_dev`, that pipes
`ps -eo pid=,args=` through `NEEDLE="$APP/" awk 'index($0, ENVIRON["NEEDLE"]) { print $1 }'`
and sends `kill -TERM` to each pid (`2>/dev/null || true` per kill; the
whole function `|| true` under `set -e`). No `pkill`, no `command -v
pkill` guard (`ps`/`awk` are POSIX and present everywhere the script
runs). The script's own argv (`bash bin/demo-m0`) never contains the app
path, so `$$` needs no exclusion. `"$APP/"` — not `"$TMP/"` — because
`hello/` is the most specific unique component and it is what the App
binary path and every worker path start with; the `cumulus dev "$APP"`
process itself has no trailing slash, but `stop_dev` (TERM → 30 s → KILL)
has already reaped it by the time the sweep runs.

`CUMULUS_DEMO_DIR` handling: capture `INVOKED_FROM="$PWD"` **before** the
`cd "$(dirname "$0")/.."` on line 41; a relative `CUMULUS_DEMO_DIR`
resolves against `INVOKED_FROM` (least surprising; today it silently
resolves against the repo root), the existence/empty checks and
`mkdir -p` run on that absolute value, and then
`TMP="$(cd "$CUMULUS_DEMO_DIR" && pwd -P)"`. The `mktemp` branch gets the
same `pwd -P` canonicalisation. Both happen before `trap cleanup EXIT`
(line 148), as the review asks. `pwd -P` also strips a trailing slash a
user may have typed, so `"$APP/"` never becomes `…//hello/`.

Header manual-cleanup hint (lines 22–24): keep `pkill -f cumulus-demo-m0`
for the default `mktemp` case (the leaf is fixed text; `.` matching any
character is harmless there), and add that with `CUMULUS_DEMO_DIR` set the
user should `pgrep -fl -- "<dir>/hello/"` to list and `kill` what it
shows — `pkill -f` on a short or metacharacter-laden path is exactly the
bug being fixed — then `rm -rf` the directory.

**Should Fix 1 — deferred `trap 'exit 130' INT TERM` during foreground
builds.** Decision: **narrow the doc sentence; do not forward TERM.**
Reasons: (a) the case the acceptance criteria name is Ctrl-C, and a
terminal delivers SIGINT to the whole foreground process group, so
`swift build` dies at once, bash's deferred trap then runs, and the
script exits 130 with cleanup — already correct; (b) forwarding would mean
backgrounding both builds, a second pid variable, and killing
`swift-build` on TERM — which does not reliably take its `swift-frontend`
workers with it, and for the **CLI** build those workers' paths are the
repo's own, which the orphan sweep can never target (it matches
`"$APP/"`); (c) the deferral is bounded by one build and affects only a
signal aimed at the script's pid alone (`kill -TERM <pid>` from another
shell). The smaller, verifiable change is one sentence in `m0.md` plus a
one-line comment above line 149 stating the same. Wording for m0.md
lines 240–241: `130` on Ctrl-C at any point; a `SIGTERM`/`SIGINT` sent to
the script's own pid (not the terminal's process group) is acted on
immediately while the script is waiting on `cumulus dev`, but only after
the current foreground `swift build` returns during the two builds that
precede it (the CLI build and the cold App build).

**Should Fix 2 — the substring rationale.** Both: make the rebuild wait
robust **and** correct the prose. `grep -c 'built in '` also counts
`rebuilt in ` lines, so "count-based so a later `rebuilt in ` can't
satisfy it" (m0.md 219–220) is the wrong direction and the comment on
`bin/demo-m0` 151–153 asserts a property the code does not have. Correct
statement: the first wait (`built in ` ≥ 1) runs on a fresh log before
any edit, so any line that satisfies it means one successful build has
happened; the rebuild wait snapshots `n=$(grep -c -- 'rebuilt in ' "$LOG" || true)`
immediately before the `printf … >>` edit and waits for `rebuilt in ` ≥
`n+1`, so a rebuild that happened to precede the edit cannot satisfy it.
(`wait_for_page` on the edit marker remains the assertion that the
rebuild was *this* edit's; the count only stops the wait returning early.)
The snapshot goes between line 275's banner and line 276's edit.

**Should Fix 3 — `CUMULUS_DEMO_DIR` is deleted.** Document, do not change
behaviour: the directory itself (`rm -rf "$TMP"`, not just its contents)
is removed at exit — including one the user created beforehand — unless
`CUMULUS_DEMO_KEEP=1`. Header lines 32–34 and m0.md lines 246–247 both
say so, and both say a relative value resolves against the directory the
script was run from.

**Nit — `cd ../cumulus`** (m0.md 143): add the aside "(`../cumulus` is the
directory step 1's `git clone` created, as seen from `../hello`; adjust if
you cloned under another name)".

**Nit — Linux run with the literal recipe.** See Test Strategy: the
implementer runs the recipe with the only permissible deviation being the
tree-ish (`$(git write-tree)` after staging the touched files — `git
archive` of that tree yields the same 712 entries as `HEAD`; staging is
not committing), and the literal `HEAD` run happens after the
orchestrator commits, before anything is pasted on the epic.

### Files to Touch

- `bin/demo-m0` — capture `INVOKED_FROM` before the `cd` (line 41);
  resolve/canonicalise `CUMULUS_DEMO_DIR` and the `mktemp` result with
  `pwd -P` (lines 79–95); replace the `pkill` sweep (lines 132–137) with
  a fixed-string `sweep_orphans`; snapshot the `rebuilt in ` count before
  the edit and wait for `n+1` (lines 275–277); rewrite the comment at
  lines 151–153; one comment line above line 149 on the deferred trap;
  header: manual-cleanup hint (22–24) and the `CUMULUS_DEMO_DIR` knob
  text (32–34: relative-path rule, deleted unless `CUMULUS_DEMO_KEEP=1`).
- `docs/demos/m0.md` — line 143 aside; lines 219–220 (correct the
  count rationale, state the snapshot); lines 238–241 (narrow the exit-code
  sentence); lines 243–247 (knob text: relative-path rule, deletion
  unless `KEEP=1`).
- `docs/plans/issue-27.md` — this amendment (already written).

Not touched: `docs/WORKFLOW.md`, `docs/issues/m0/README.md`,
`docs/cli/dev-output.md`, anything under `Sources/` or `Tests/`, the
`${TMPDIR:-/tmp}/cumulus-demo-m0.log` kept-log path (its `T//` cosmetic
double slash is harmless and out of scope).

### Order of Operations

1. **`bin/demo-m0` — path handling.** `INVOKED_FROM="$PWD"` before line
   41; in the `CUMULUS_DEMO_DIR` branch, `case` on a leading `/` to
   absolutise against `INVOKED_FROM`, keep the exists/not-a-dir/not-empty
   checks and `mkdir -p`, then `TMP="$(cd "$CUMULUS_DEMO_DIR" && pwd -P)"`;
   in the `mktemp` branch, `TMP="$(cd "$(mktemp -d …)" && pwd -P)"`.
   Verify: `CUMULUS_DEMO_DIR=demo-x bin/demo-m0` from `/tmp` creates
   `/private/tmp/demo-x` (macOS), not `<repo>/demo-x`; an `echo "$APP"`
   under a temporary `CUMULUS_DEMO_TIMEOUT=1` run shows `/private/var/…`
   with no `//`.
2. **`bin/demo-m0` — sweep.** Add `sweep_orphans` (shape above), call it
   from `cleanup` in place of the `pkill` block. Verify per Test
   Strategy "sweep probe".
3. **`bin/demo-m0` — rebuild wait.** Snapshot before the edit; second
   `wait_for_anchor 'rebuilt in ' $((n + 1)) "$TIMEOUT"`; rewrite the
   comment at 151–153 to the correct statement (first wait: fresh log,
   pre-edit; second: n+1 over the snapshot; `rebuilt in ` ⊃ `built in `
   is why the *first* anchor cannot be used for the second wait).
4. **`bin/demo-m0` — header + trap comment.** Manual-cleanup hint,
   `CUMULUS_DEMO_DIR` knob text, one comment line above the
   `trap 'exit 130' INT TERM` line stating the deferral during foreground
   builds and why it is accepted.
5. **`docs/demos/m0.md`.** The four edits listed in Files to Touch.
   Re-read the *Automated* section top to bottom afterwards: it must not
   still claim anything about `basename` or "cannot hit unrelated
   processes".
6. **Gate.** `bin/check`; `shellcheck bin/demo-m0` (0.11.0 on the dev
   Mac) must report nothing beyond SC1091 on the `. /etc/os-release` line.
7. **Runs** per Test Strategy; results go in a PR #98 comment (and the PR
   body is updated to link it). No commit — the orchestrator commits;
   stage nothing but the three files above, never `git add -A`.

### Test Strategy

`bin/demo-m0` is still the test; nothing under `Tests/` changes. All of
the following are recorded (command + result) on PR #98:

- **Green path, macOS:** `bin/demo-m0` exits 0; summary shows one
  `built in ` and one `rebuilt in ` line; afterwards
  `pgrep -fl 'hello/.build'` is empty and the temp dir is gone.
- **Sweep probe (the Blocking fix), macOS:** run
  `CUMULUS_DEMO_DIR=/tmp/x CUMULUS_DEMO_TIMEOUT=1 bin/demo-m0` — the
  review's own scenario — with two decoys started first in another shell:
  `sh -c 'sleep 3000' /private/tmp/x/hello/` (argv carries the canonical
  needle; must be **killed**) and `sh -c 'sleep 3000' x-not-me` (must
  **survive**; under the old `basename` sweep it died). Record
  `pgrep -fc x` before and after — the count must drop by exactly the
  decoy that carried the needle. Repeat the survive-decoy with a
  metacharacter path, `CUMULUS_DEMO_DIR='/tmp/x(1)'` — the old sweep
  would have skipped silently (pgrep exit 2); the new one still finds
  `sh -c 'sleep 3000' '/private/tmp/x(1)/hello/'`. If `cumulus new` or
  SwiftPM rejects the parenthesised path, record that and drop this
  variant — the awk `index()` match is metacharacter-blind by
  construction and the first variant already proves the fixed-string
  claim.
- **Relative `CUMULUS_DEMO_DIR`:** from `/tmp`,
  `CUMULUS_DEMO_DIR=demo-rel CUMULUS_DEMO_TIMEOUT=1 bin/demo-m0`
  creates and removes `/tmp/demo-rel`, leaving nothing under the repo.
- **Red path:** `CUMULUS_DEMO_TIMEOUT=1 bin/demo-m0` exits non-zero,
  prints the log tail and kept-log path, leaves no children.
- **Ctrl-C during the cold App build** (the Should Fix 1 claim): exit
  130 promptly, temp dir gone, no `swift-build` left
  (`pgrep -fl swift-build` empty). Also Ctrl-C mid-wait once, as before.
- **Rebuild wait (Should Fix 2):** the green run's log shows the second
  wait returned on the `rebuilt in ` line that follows the edit; a
  one-off mutant probe — temporarily wait for `n` instead of `n+1` and
  observe `wait_for_anchor` returning immediately, then
  `wait_for_page` catching it within 60 s — confirms the count is what
  stops the early return. Revert the mutant before staging.
- **Green path, Linux:** the walkthrough's recipe with `HEAD` replaced
  by `$(git write-tree)` after `git add bin/demo-m0 docs/demos/m0.md
  docs/plans/issue-27.md` (verified: `git archive` accepts the tree id
  and lists the same entries as `HEAD`); the PR comment states that
  deviation. After the orchestrator commits, one run with the **literal**
  `git archive --format=tar HEAD | …` recipe from `docs/demos/m0.md` is
  required before its summary is pasted on epic #17 — that run, not the
  write-tree one, is the epic paste. Budget 10–15 min for each.
- **Doc check:** `docs/demos/m0.md` no longer contains `basename`,
  "cannot hit unrelated", or "at any point, including mid-wait" without
  the foreground-build qualifier; `grep -n 'pkill' bin/demo-m0` shows only
  the header hint.

No existing test or golden changes.

### Non-Goals (amendment)

- **No forwarding of TERM to the foreground builds** (decided above); no
  backgrounding of `swift build`, no second pid variable.
- **No `-ww` on `ps`** — probed unnecessary on both platforms; adding
  flags nobody verified is how portability bugs start.
- **No auto-`KEEP` when `CUMULUS_DEMO_DIR` is set.** Documented, not
  changed; changing it would make the knob's cleanup behaviour depend on
  another knob.
- **SC1091 stays.** `. /etc/os-release` inside the footer's fallback is
  the same line `bin/bench-rebuild` carries; shellcheck's info-level
  "not following" is expected and is not silenced with a directive.
- **No shared `bin/lib.sh`** for the footer/sweep (still two scripts).
- **No change to the kept-log path's `T//`** or to any Swift source.

### Risks (amendment)

- **Canonical path vs `cumulus dev`'s own `standardizedFileURL`.**
  `Dev.swift:25` standardises but does not resolve symlinks; the sweep
  relies on SwiftPM (bin path) and the kernel (`getcwd` of the workers)
  producing the realpath, which the probe showed for `show-bin-path`. If
  a future `DevRunner` launched `App` by a path it composed itself from
  the unresolved argument, the sweep would stop matching on macOS — the
  sweep probe above is the tripwire.
- **`pwd -P` under `set -e` on a vanished dir** fails the script early
  with bash's own message; acceptable (the dir was just created).

### Complexity Assessment (amendment)

**low.** ~30 lines of bash and four doc paragraphs; the only design
choice (fixed-string sweep on a canonical path) is settled by the probes
recorded above, and every change has a shell-level verification.
