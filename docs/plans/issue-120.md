# Issue #120: Port: create the prose-swift repo with `cumulus new prose --path ../cumulus`

## Understanding

Bootstrap the Prose port's repository: run `cumulus new` once to generate a
sibling directory `/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift`,
turn it into a git repo on `master` whose first commit is the generated tree
byte-for-byte, prove the generated app works (`bin/setup`, `bin/check`,
`cumulus dev` serving the home page), then add a `CLAUDE.md` in a second
commit. Back in cumulus, link the new repo from `docs/PLAN.md` and tick the
M1 ledger box. No port work, no framework code.

Almost all of the work happens **outside** this repository; the in-repo diff
is two documentation lines. This plan therefore spells out the out-of-repo
steps precisely enough that the implementer needs nothing else.

**Verified against the CLI (`Sources/cumulus/New.swift`,
`Sources/cumulus/AppGenerator.swift`, worktree at `origin/master`, 0/0 drift):**

- The command is `cumulus new <name> [--path <cumulus-checkout>]`. `name`
  is a *path* ("like `rails new path/to/app`"); the app name is its last
  component (`AppGenerator.validate(name:)`), allowed characters
  `[A-Za-z0-9_-]`. So the directory name and the app name cannot differ:
  **`cumulus new prose-swift` is the correct spelling**, giving directory
  `prose-swift`, `Package(name: "prose-swift")`, `<title>prose-swift</title>`
  on the home page, and database names `prose_swift_development` /
  `prose_swift_test` (`AppGenerator.databaseName(for:)` lowercases and maps
  `-` to `_`; `CumulusData/DatabaseURL.databaseName(for:)` derives the same
  from the directory name at boot). The issue title's and PLAN.md's
  `cumulus new prose` is shorthand from before the CLI existed (#12); the
  acceptance criteria and the "App-developer API" block both say
  `prose-swift`, and that is what this plan uses.
- `--path` exists (`@Option(name: .long)`), is validated by
  `AppGenerator.validate(cumulusPath:)` as "`<path>/Package.swift` is a
  regular file", **resolved against the process's current directory**, and
  is then *relativized from the destination* by
  `AppGenerator.relativePath(from:to:)` before being written into the
  generated `Package.swift`.
- Consequently the issue's exact command is wrong as written: from
  `cd /Users/nicholaswatson/Projects/full-stack-vapor`, `--path ../cumulus`
  resolves to `/Users/nicholaswatson/Projects/cumulus`, which does not
  exist, and the CLI refuses with
  `no Cumulus checkout at ../cumulus (Package.swift not found)`. The
  correct invocation from that directory is `--path cumulus` (or an
  absolute path); the generated manifest then reads
  `.package(name: "cumulus", path: "../cumulus")` — which is what the
  issue title *means*. This plan uses absolute paths throughout so the
  result does not depend on where the shell happens to be.
- `cumulus` is not on `PATH` (M0 README: "The `cumulus` binary is not
  installed on `PATH`"). The two documented invocations are
  `"$(cd <cumulus> && swift build --show-bin-path)/cumulus" …` and
  `swift run --package-path <cumulus> cumulus …`. `swift run
  --package-path` changes the working directory to the package before
  running, so every path argument must be absolute. `bin/demo-m0` (lines
  280–287) uses the `--show-bin-path` form; this plan does the same.
  `--show-bin-path` is `.build/out/Products/Debug` on macOS (swiftbuild),
  never assume `.build/debug`.
- The `--path` target must be the **main checkout**
  `/Users/nicholaswatson/Projects/full-stack-vapor/cumulus`, not this
  worktree: the relative path written into `Package.swift` is computed from
  whatever directory is passed, and a worktree path
  (`../cumulus/.claude/worktrees/issue-…`) is ephemeral. The main checkout
  is on `master`, clean, and at `origin/master`
  (`81374178…`) as of planning; re-verify before generating (step 2).
- The generated `bin/` scripts are `bin/setup` (toolchain check, `mongosh`
  ping with a warning, then `bin/check`) and `bin/check` (`swift format
  lint --strict --recursive app Tests`, `swift build --build-tests`,
  `swift test --skip-build`); both `chmod 0755` by the generator. The
  generated `.swift-format` is byte-identical to the framework's, and the
  framework's own gate lints `Sources/` recursively (so the template Swift
  is already lint-clean under the same rules).
- The generated app connects to MongoDB at boot (`app/config/configure.swift`,
  #103), so `bin/check`'s test step needs a reachable server:
  `mongosh` is at `/opt/homebrew/bin/mongosh` and `ping` answered `1` at
  planning time. The tests use `CUMULUS_TEST_MONGO_URL`, else
  `mongodb://localhost:27017/prose_swift_test`.
- `../prose-rails` exists at
  `/Users/nicholaswatson/Projects/full-stack-vapor/prose-rails` (Rails app
  with `CLAUDE.md`, `app/`, `config/`, `db/`, …). It is **not a git
  repository** (`git log` there: "fatal: not a git repository") — a plain
  copy. Harmless for this issue; the prose-swift `CLAUDE.md` should call it
  a read-only reference tree rather than a checkout.
- `git --version` is 2.54; no `init.defaultBranch` is configured, so plain
  `git init` would already produce `master` — use `git init -b master`
  anyway so the criterion holds regardless of machine config.
- The generated `.gitignore` covers `.build/`, `.swiftpm/`, `.DS_Store`,
  `public/tailwind.css`, `.env`, `.env.*`, `!.env.example`. It does **not**
  ignore `Package.resolved`, which the first `swift build` creates; the
  template's `.github/workflows/ci.yml` hashes it as a cache key, i.e. it
  is a lockfile the app is meant to commit. Interpretation used here: the
  first commit is made *before* `bin/setup` (so it is exactly the
  generated tree), and `Package.resolved` lands in the second commit with
  `CLAUDE.md`. Flagged as an interpretation, not a criterion.
- `cumulus dev` (`Sources/cumulus/Dev.swift`) takes an optional absolute
  app directory, serves on Vapor's default `127.0.0.1:8080` (no port flag),
  prints `built in <t>` after the first successful build
  (`DevLoop.swift:85`), and, because the template ships
  `app/assets/tailwind/application.css`, looks for `bin/tailwindcss` then
  `tailwindcss` on `PATH` (`Tailwind.locate`). On this machine `PATH` has
  `/Users/nicholaswatson/.rbenv/shims/tailwindcss`, an rbenv shim that is
  executable but exits non-zero without output; `DevRunner` reports
  `tailwind exited (status N); continuing without it` (`DevRunner.swift:89`)
  and keeps serving. That line is expected, not a defect.
- `bin/demo-m0` is the house recipe for driving `cumulus dev` from a
  script (port-free check via `curl` exit 7, `&` + `kill -TERM`, count-based
  `grep -c 'built in '` anchor, `curl` the body); step 6 reuses its shape
  by hand rather than running it (it generates its own throwaway `hello`
  app, which is not the deliverable).

**Interpretation of "links the new repo" (PLAN.md criterion):** the issue
creates a local git repository and never mentions GitHub. PRD.md line 9 and
the `/port` command both refer to the Rails source as the sibling path
`../prose-rails`; the same convention applies, so the link is the sibling
path `../prose-swift`. Creating a GitHub remote is a Non-Goal (see the
`ci.yml` note in Risks); if one is created later, the link is updated then.

## Milestone

**M1 — Public Prose, read-only** (PRD §5; epic #18). The pulling need is
the port itself: PRD §3 ("The Prose port lives in a separate repo created
by `cumulus new prose`, consuming Cumulus via a local path dependency")
and `docs/PLAN.md` § The Prose port. Issues #121–#127 all land in this
repo and are blocked on it (`docs/issues/m1/README.md` lists
`20-port-bootstrap-prose-swift` as a dependency of #121). It is the first
`- [ ]` box in the M1 progress list (line 129 of the ledger).

## ADR Coverage

**No new API surface.** Nothing is added to any framework target; the
`cumulus new` command, its `--path` option and the generated tree are #12's
work, already shipped. No ADR is needed and no `/design-api` runs.

## Files to Touch

Outside this repository (new):

- `/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift/` — the
  generated tree, verbatim, as commit 1 on `master`.
- `/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift/CLAUDE.md` —
  new file, commit 2 (text in step 8).
- `/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift/Package.resolved`
  — produced by `bin/setup`'s build; committed in commit 2 as the lockfile.

In this repository:

- `docs/PLAN.md` — § The Prose port (lines 81–85): link `../prose-swift`,
  correct the command to `cumulus new prose-swift --path <cumulus>`, and
  reword the "Until that repo exists" sentence now that it does.
- `docs/issues/m1/README.md` — tick line 129 (`- [ ] #120 —
  port-bootstrap-prose-swift`). Tick only; never add a box.
- `docs/plans/issue-120.md` — this file (already present).

Nothing under `Sources/`, `Tests/`, or `Plugins/` changes. If step 4, 5 or
6 exposes a generator defect, it is filed as a new `area:cli` issue and
**not** fixed here (acceptance criterion 5).

## Order of Operations

Every path below is absolute. `FSV=/Users/nicholaswatson/Projects/full-stack-vapor`
is used as shorthand in prose; spell it out in commands.

1. **Branch in cumulus.** From the implementation worktree: `git fetch
   origin`, confirm `git rev-list --left-right --count HEAD...origin/master`
   is `0 0` (rebase onto `origin/master` if not). Work on the automation
   branch as usual.

2. **Verify the main checkout is what the port will build against.**
   `git -C $FSV/cumulus status --short` shows nothing tracked as modified,
   `git -C $FSV/cumulus rev-parse HEAD origin/master` prints the same SHA,
   branch is `master`. If it is behind, `git -C $FSV/cumulus pull --ff-only`.
   Also confirm `[ ! -e $FSV/prose-swift ]` — the generator refuses a
   non-empty destination (`destinationNotEmpty`), and a stale partial
   directory must not be silently reused.

3. **Build the CLI and generate.**
   ```bash
   CUMULUS_BIN="$(swift build --package-path /Users/nicholaswatson/Projects/full-stack-vapor/cumulus --product cumulus --show-bin-path)/cumulus"
   swift build --package-path /Users/nicholaswatson/Projects/full-stack-vapor/cumulus --product cumulus
   "$CUMULUS_BIN" new /Users/nicholaswatson/Projects/full-stack-vapor/prose-swift \
       --path /Users/nicholaswatson/Projects/full-stack-vapor/cumulus
   ```
   Expected: 37 `create  …` lines (the template has 21 files and 16
   directories, both listed; recount with `find
   Sources/cumulus/AppTemplate -mindepth 1 | wc -l` if the template moved)
   and a tree matching
   `Sources/cumulus/AppTemplate` with substitutions. Independently
   verifiable checks before anything else runs:
   - `grep -n 'path:' $FSV/prose-swift/Package.swift` prints
     `.package(name: "cumulus", path: "../cumulus"),` — exactly
     `../cumulus`, nothing longer (a worktree path here means step 2's
     `--path` was wrong: delete the directory and redo).
   - `grep -n 'name:' $FSV/prose-swift/Package.swift | head -1` prints
     `name: "prose-swift"`.
   - `grep -c prose_swift $FSV/prose-swift/.env.example` is `1`
     (`MONGO_URL=mongodb://localhost:27017/prose_swift_development`).
   - `ls -l $FSV/prose-swift/bin` shows `check` and `setup` as `-rwxr-xr-x`.
   - `grep -rn '__APP_NAME__\|__DATABASE_NAME__\|__CUMULUS_PATH__' $FSV/prose-swift`
     prints nothing (no unreplaced placeholder).

4. **Commit 1 — the unmodified tree.** Before any build (so no
   `Package.resolved`, no `.build/`):
   ```bash
   cd /Users/nicholaswatson/Projects/full-stack-vapor/prose-swift
   git init -b master
   git add -A
   git status --short          # every generated file staged, incl. .env.example, .github/, .gitignore, .swift-format, public/.keep
   git commit -m "Generate prose-swift with cumulus new" \
     -m "Generated by \`cumulus new prose-swift --path ../cumulus\` from cumulus <SHA of step 2>; the tree is unmodified so later diffs show only port work. Serves M1 (cumulus #120)."
   ```
   Use `git add -A`, not a path list: dotfiles (`.env.example`, `.github/`,
   `.gitignore`, `.swift-format`) and `public/.keep` are part of the tree
   and must be in the first commit. Verify: `git -C $FSV/prose-swift
   status --porcelain` is empty and `git -C $FSV/prose-swift branch
   --show-current` is `master`. Include the cumulus SHA in the body — it is
   the only record of which template produced the tree, and the "updated by
   hand, never regenerated" rule (issue Out of scope) makes it the baseline
   for every later template diff.

5. **`bin/setup` (which runs `bin/check`).** Requires MongoDB on
   localhost: check `mongosh --quiet --eval 'db.runCommand({ping:1}).ok'`
   prints `1` first; if it does not, start the local server before
   continuing — a skipped test step does not satisfy "bin/check passes".
   ```bash
   cd /Users/nicholaswatson/Projects/full-stack-vapor/prose-swift && bin/setup
   ```
   Expected: `swift --version`, `MongoDB reachable on localhost.`, the
   three gate headers, `Gate passed.`, `Setup complete.`. Cold build is
   ~2 min 40 s on this machine (it compiles Vapor, MongoKitten and cumulus).
   Afterwards `git status --porcelain` shows exactly `?? Package.resolved`
   (`.build/` and `.swiftpm/` are ignored). Anything else untracked or
   modified is a generator defect (the build wrote into the tree): file it
   against `cumulus new` with `area:cli`, note it in the PR, do not fix it
   in prose-swift. If lint, build or test fails, same rule — file, do not
   patch — and stop; the issue cannot close until the generator is fixed.

6. **`cumulus dev` serves the home page.** Hand-drive it the way
   `bin/demo-m0` does (lines 78–86, 192–240, 312–347): port free, start in
   the background, wait on the anchor, curl, stop with TERM.
   ```bash
   cd /Users/nicholaswatson/Projects/full-stack-vapor/prose-swift
   curl -s -o /dev/null http://127.0.0.1:8080/; echo $?      # must print 7 (closed port)
   LOG=$(mktemp "${TMPDIR:-/tmp}/prose-swift-dev.XXXXXX")
   "$CUMULUS_BIN" dev "$PWD" >"$LOG" 2>&1 &
   DEV_PID=$!
   until [ "$(grep -c 'built in ' "$LOG" || true)" -ge 1 ]; do sleep 1; done   # bound this at ~5 min by hand
   curl -s http://127.0.0.1:8080/ | tee /dev/stderr | grep -c '<p class="greeting">Hello, world!</p>'   # 1
   curl -s http://127.0.0.1:8080/ | grep -c '<title>prose-swift</title>'                               # 1
   kill -TERM "$DEV_PID"; wait "$DEV_PID" || true
   curl -s -o /dev/null http://127.0.0.1:8080/; echo $?      # 7 again — server is down
   cat "$LOG"
   ```
   Expected log lines: `building App…`, one `built in <t>`, and — because
   the rbenv `tailwindcss` shim is on `PATH` — `tailwind exited (status N);
   continuing without it` (or `tailwind: watching …` if a real standalone
   binary is present). The tailwind line is documented behaviour, not a
   defect. Never `kill -INT` a `&` job (SIGINT is ignored in non-interactive
   background jobs); TERM is what `DevRunner` documents for scripts.
   Afterwards `git status --porcelain` is still only `?? Package.resolved`
   (`public/tailwind.css`, if it appeared, is ignored).

7. **Write `CLAUDE.md`** in prose-swift with this content (adjust nothing
   that is a path; the file must stand on its own for a fresh session
   opened in prose-swift):

   ````markdown
   # prose-swift — working agreement

   The Swift port of Prose, built on Cumulus. Generated by
   `cumulus new prose-swift --path ../cumulus` (cumulus #120) and consuming
   the framework as a local path dependency (`Package.swift`:
   `.package(name: "cumulus", path: "../cumulus")`), so both evolve in
   lockstep. The generated tree is never regenerated — when a cumulus
   template change matters here, it is applied by hand.

   ## Where the rules live

   - Framework rules, milestones and settled decisions:
     `../cumulus/CLAUDE.md`, `../cumulus/docs/PRD.md`, `../cumulus/docs/adr/`.
   - Idioms (template syntax, ODM, controllers, testing):
     `../cumulus/.claude/skills/cumulus-conventions/SKILL.md`.
   - Porting is done with `/port <prose-file> [survey|execute]`
     (`../cumulus/.claude/commands/port.md`) from a session in `../cumulus`;
     the Swift it writes lands here.
   - The source being ported is `../prose-rails` (a read-only reference
     copy of the Rails 8.1 app, not a git checkout). Port its actual
     behaviour — callbacks, validations, scopes — not a summary of it.

   ## The one rule

   **Framework gaps are filed in cumulus, never worked around here.** If a
   port needs something Cumulus does not do, stop, file the gap
   (`kind:gap`, `area:…`, `needs-adr` when it is new app-developer API) in
   `nwwatson/cumulus`, fix it there, then continue. App code never gets a
   framework workaround, and framework targets never get Prose-specific
   code. Out-of-milestone behaviour is dropped with a `TODO(M<n>)`, not
   hacked in.

   ## Commands

   - `bin/setup` — toolchain + MongoDB check, then `bin/check`.
   - `bin/check` — the gate: `swift format lint --strict`, build with
     tests, test. Run it before every commit.
   - `cumulus dev`: the binary is not on `PATH`; from this directory run
     `"$(swift build --package-path ../cumulus --show-bin-path)/cumulus" dev "$PWD"`
     (build the CLI first with `swift build --package-path ../cumulus --product cumulus`).
     Serves on http://localhost:8080 and rebuilds on save.
   - MongoDB must be running locally: development uses
     `mongodb://localhost:27017/prose_swift_development` (or `MONGO_URL`,
     see `.env.example`), tests use `CUMULUS_TEST_MONGO_URL` or
     `mongodb://localhost:27017/prose_swift_test`.

   ## Conventions

   - Swift 6 language mode, strict concurrency, Swift Testing (`@Test`,
     `#expect`, `@Suite`) — never XCTest; ODM tests hit a real MongoDB and
     skip cleanly when it is absent, never a mocked driver.
   - Formatting is swift-format with this repo's `.swift-format` (identical
     to cumulus's); run it, don't hand-align.
   - The app's own targets keep warnings as warnings (see the comment in
     `Package.swift`); cumulus's targets build here with its
     warnings-as-errors and that is intended.
   - Default branch is `master`; branch + PR for every change. The port
     ledger stays in `../cumulus/docs/issues/m1/README.md`; tick its box in
     the cumulus PR that closes the issue.
   ````

8. **Commit 2.**
   ```bash
   cd /Users/nicholaswatson/Projects/full-stack-vapor/prose-swift
   git add CLAUDE.md Package.resolved
   git commit -m "Add CLAUDE.md and the SwiftPM lockfile" \
     -m "CLAUDE.md points at cumulus's rules, the conventions skill, /port and ../prose-rails, and states that framework gaps are filed in cumulus. Package.resolved is the lockfile from the first bin/setup. Serves M1 (cumulus #120)."
   ```
   Verify `git log --oneline` shows exactly two commits and `git status
   --porcelain` is empty. Run `bin/check` once more after the commit so the
   PR body can say it passed on the committed tree.

9. **cumulus: `docs/PLAN.md`** § The Prose port. Replace the paragraph
   (lines 83–85) with one that (a) links the repo as `../prose-swift`
   (sibling path, same convention as PRD.md's `../prose-rails`), (b) names
   the real command `cumulus new prose-swift --path <cumulus checkout>`
   (keep the #12 link), (c) says port tasks are still indexed in
   `docs/issues/m1/README.md` and filed with `area:port` here (the issue's
   own "the ledger here stays the index"), and (d) keeps "App code never
   enters framework targets". Suggested text:

   > The port lives in its own repo, `../prose-swift` (a sibling of this
   > checkout, bootstrapped by
   > [#120](https://github.com/nwwatson/cumulus/issues/120) with
   > `cumulus new prose-swift --path <cumulus checkout>`,
   > [#12](https://github.com/nwwatson/cumulus/issues/12)), consuming Cumulus
   > as a local path dependency. Port tasks are filed here with `area:port`
   > and indexed in the milestone ledger (`docs/issues/m<n>/README.md`);
   > the port's own `CLAUDE.md` names this repo as the home of every
   > framework gap. App code never enters framework targets.

10. **cumulus: tick the ledger.** `docs/issues/m1/README.md` line 129:
    `- [ ] #120 — port-bootstrap-prose-swift` → `- [x] #120 —
    port-bootstrap-prose-swift`. Nothing else in the file changes.

11. **Gate and PR.** `bin/check` in cumulus (docs-only change; it will pass
    unchanged — state the result in the PR body). The PR body must also
    record: the cumulus SHA the port was generated from, the two prose-swift
    commit SHAs, the `bin/setup`/`bin/check` result in prose-swift, the
    `cumulus dev` curl result (quote the greeting line), the tailwind log
    line and why it is expected, and the list of any `area:cli` issues filed
    (or "none"). Milestone in the commit body: M1.

## Test Strategy

No new tests in cumulus — the issue says so and there is nothing in
`Sources/` to test. The proof is executed, not written:

- **Generation is already pinned** by `Tests/CumulusCLITests/NewCommandTests.swift`
  (`NewCommandTests`: name validation, `--path` validation, placeholder
  substitution, the relative-path computation, and the
  `CUMULUS_GENERATOR_BUILD=1`-gated `generatedAppBuildsAndServesThePage`
  nested build). Nothing there changes. Do not run the gated test for this
  issue — step 5 *is* that test, run against the real deliverable.
- **prose-swift's own gate**: `bin/check` (lint, `swift build --build-tests`,
  `swift test --skip-build`) passing on the committed tree, with MongoDB
  reachable so the three `AppTests` cases (`GET / renders the home page`,
  `GET /robots.txt is served from public/`, `unknown route is 404`)
  actually run rather than fail at boot. The generated `AppTests` boot
  through `configure`, which connects — without a server the test step
  fails, which is the correct signal, not a skip.
- **`cumulus dev` proof**: step 6's curl assertions
  (`<p class="greeting">Hello, world!</p>` and `<title>prose-swift</title>`,
  port closed again after TERM).
- **Commit-shape proof**: `git -C $FSV/prose-swift show --stat HEAD~1`
  lists only generated paths; `git diff HEAD~1 HEAD --stat` lists only
  `CLAUDE.md` and `Package.resolved`.
- **cumulus**: `bin/check` (unchanged behaviour; docs only). No golden
  files, no integration tests, no generators change.

Existing tests and goldens do not change. There is no regression surface.

## Non-Goals

- **No port work.** No Prose model, controller, view, importer or route
  enters prose-swift here (#121–#127 own those). No `TODO(M1)` markers, no
  placeholder files for future work.
- **Do not edit the generated tree** (routes, `configure.swift`, README,
  `Package.swift`, `.github/workflows/ci.yml`, the sample `Note` model or
  `greeting` component). Even an obviously improvable line is a generator
  defect to file under `area:cli`, not a local edit — criterion 5 and the
  "first commit is the unmodified tree" criterion both depend on it. The
  only post-generation additions are `CLAUDE.md` and `Package.resolved`.
- **Do not fix `cumulus new` in this PR** (e.g. to accept the issue's
  `--path ../cumulus` spelling, to gitignore `Package.resolved`, or to
  tolerate a broken `tailwindcss` shim). If any of those is judged a
  defect, file it; this issue's cumulus diff stays documentation-only.
- **Do not create a GitHub repository or remote** for prose-swift, and do
  not push. The issue asks for a local git repo on `master`; a remote is a
  separate decision (see Risks on `ci.yml`). Do not add a `.claude/`
  directory, agent memory, skills or commands to prose-swift — the
  `CLAUDE.md` points at cumulus's.
- **Do not add a `bin/tailwindcss` binary** or a `.env` file to
  prose-swift. Tailwind is #117's concern; `.env` is per-machine and
  ignored.
- **Do not regenerate** if the template changes between planning and
  implementation — generate once from the SHA recorded in commit 1. If the
  template has moved since this plan, the plan's expectations (file count,
  strings) are re-checked against `Sources/cumulus/AppTemplate` on master,
  not against this document.
- **Do not touch `docs/PRD.md`** to "correct" `cumulus new prose`; PRD
  edits are not in the criteria and the PLAN.md line is the one that is
  asked for. Do not modify the `/port` command text (its "until the
  prose-swift repo exists" clause is still accurate about where tasks are
  filed; if the user wants it reworded, that is a follow-up chore).
- **Do not add a cumulus-side test** that reaches into `../prose-swift`
  (a sibling directory that only exists on this machine); cross-repo
  tests are exactly what the sole-writer/fixture rules forbid.

## Risks

- **`--path` spelling.** The issue's literal command fails
  (`cumulusCheckoutMissing`). An implementer who "fixes" it by passing a
  worktree path gets a `Package.swift` whose dependency points into
  `.claude/worktrees/…` — a tree that is deleted when the branch is. Step 3
  greps for the exact `"../cumulus"` string to catch this.
- **MongoDB must be up.** `bin/setup` only *warns* when `mongosh` cannot
  ping, then runs `bin/check`, whose test step fails at boot without a
  server. Verify the ping before step 5. The database
  `prose_swift_test` is created on first use; no backfill.
- **Cold build time.** ~2 min 40 s for `bin/setup`. `cumulus dev` builds
  into the same `.build/`, so its first build is incremental and short.
  Bound the anchor wait rather than looping forever.
- **The rbenv `tailwindcss` shim.** `Tailwind.locate` picks the first
  executable named `tailwindcss` on `PATH`; on this machine that is a shim
  that exits non-zero. `cumulus dev` logs one line and continues. If a
  future session has a real standalone binary, `public/tailwind.css` is
  written (ignored). Neither case blocks the criterion.
- **Port 8080 already in use** (another `cumulus dev`, a stale `App serve`
  from `bin/demo-m0`). Step 6's `curl … ; echo $?` must print 7 first; if
  not, find and stop the holder (`ps -eo pid=,args= | grep -F 'App serve'`)
  rather than skipping the check. Never `pkill -f` a user string.
- **`.github/workflows/ci.yml` is in the generated tree.** With no remote
  it is inert. If prose-swift is ever pushed to GitHub, that workflow goes
  live and billable immediately — the opposite of cumulus's "CI disabled,
  `bin/check` is the gate" policy (CLAUDE.md § Workflow). Whoever creates
  the remote decides then; this plan records the hazard and does not edit
  the file (Non-Goals).
- **Path dependency drift.** From now on, every cumulus change is compiled
  by prose-swift with cumulus's `treatAllWarnings(as: .error)` intact
  (SE-0480 keeps the flag for `.package(path:)` deps). This is the intended
  lockstep, but it means a cumulus warning breaks the port's build, and the
  main checkout must be on `master` (not a feature branch) whenever
  prose-swift is built. Worth a sentence in the PR body; nothing to do
  here.
- **Later template changes are hand-applied.** The issue's Out-of-scope
  says routes-DSL (#112) and other template changes are applied to
  prose-swift by hand. Commit 1's body carrying the cumulus SHA is what
  makes `git -C cumulus diff <sha> master -- Sources/cumulus/AppTemplate`
  a usable recipe for that; omit it and the baseline is lost.

## Complexity Assessment

**low — agree with the `complexity:low` label.** The in-repo diff is two
documentation edits; the out-of-repo work is one generator run, two
commits, and two verification runs of scripts that already exist. The only
things that could bite are procedural (the `--path` spelling, committing
before the first build, MongoDB being up, TERM not INT), and this plan pins
each with a check. No ADR coverage is missing: no API surface is introduced.
