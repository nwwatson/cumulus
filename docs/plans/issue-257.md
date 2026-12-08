# Issue #257: Gap: a failed db prepare at container start is silent to docker compose up -d, and the generated README says nothing about it

## Understanding

The generated app's container entrypoint runs `./App db prepare` before
`./App serve`. When prepare exits 1 the container exits 1 and the site is
down, but a detached `docker compose up -d` still exits 0. The generated
README does not say any of this, nor how to see it or recover. The fix is
documentation plus tests: a new README section, a refreshed section of
`docs/cli/db-prepare-output.md`, and file-content pins. No framework or
CLI behaviour changes.

This is a `kind:gap` issue found by a probe, not by a port, so it names no
Prose source file. The source of truth is the probe transcript,
`docs/demos/m2/index-migrations/transcript.txt`. That is flagged here and
accepted; the plan below is checked against the transcript and against the
template files, not against the issue's summary.

### What was verified (read on this branch)

- `Sources/cumulus/AppTemplate/bin/docker-entrypoint` is `set -e`, runs
  `./App db prepare` only when argv is exactly `./App serve …`, then
  `exec "$@"`. So a prepare that exits 1 ends the container before `serve`.
- `Sources/cumulus/AppTemplate/Dockerfile` ends with
  `ENTRYPOINT ["./bin/docker-entrypoint"]` and
  `CMD ["./App", "serve", …]`. `docs/cli/db-prepare-output.md` "Container
  start (#119)" still says "The generated `Dockerfile` has no entrypoint
  yet": stale, as the issue says.
- `Sources/cumulus/AppTemplate/compose.yaml`: `app` has no healthcheck and
  no `restart:`; only `mongo` has a healthcheck.
- The README template **is** token-substituted. `AppGenerator.substitute`
  runs over every template file and replaces `__APP_NAME__` and
  `__DATABASE_NAME__` (the README uses both). Tests read the generated
  copy (app name `hello`), never the template file.
- Transcript S2b (option conflict) and S3 (duplicate emails): `up -d
  --no-build` prints `[exit status 0]`; `docker compose ps` lists only
  `mongo`; `ps -a` shows `app  exited  Exited (1)`; `GET /up: no answer`;
  `docker compose logs … app` holds the `conflict` / `error` lines. In S2b
  the two indexes that did not conflict were created before the exit
  (`created 2 indexes`), and they stay.
- Transcript S2b recovery: `docker compose run --rm app ./App db prepare
  --check` prints the conflict and exits 1; `… --force` exits 0; the next
  `up -d` logs `nothing to do` and `/up` answers 200. Each one-off ran
  prepare once (the entrypoint skips it for any argv but `./App serve`).
- Transcript S3 recovery was a data fix (`deleteOne`) and a redeploy, not
  `--force`.

### Three things the issue body gets wrong or leaves out

1. **`--wait` is not a reliable check, and must not be documented alone.**
   The issue's owner said so in a comment on #257 (from the PR #259
   review), asking for the slow case to be probed. Probed while planning
   (Docker 29.8.2, compose v5.6.0, busybox services, no healthcheck):
   - a service that exits 1 at once: `up -d --wait` prints
     `container … exited (1)` and exits 1 (matches transcript S2b);
   - a service that runs 6 seconds then exits 1: `up -d --wait` prints
     `Waiting`, then `Healthy`, and **exits 0 after 1 second**. Eight
     seconds later `ps -a` shows `Exited (1)`.

   So `--wait` catches only an instant failure. A unique index build that
   takes seconds to fail, or a connection attempt that takes seconds to
   time out, passes it. The README must say that, and name the check that
   is reliable: `GET /up` answers only after prepare succeeded and the
   server is listening.
2. **The silent case is the detached form.** The README's Deploy section
   documents attached `docker compose up`. Probed while planning (same
   setup, a failing `app` beside a long-running `mongo`): attached, the
   service's lines print in the terminal, then `app-1 exited with code 1`,
   and `docker compose up` keeps running with the other service. The new
   section must name `docker compose up -d` as the form that hides the
   failure.
3. **The first acceptance criterion contradicts an existing test.**
   `NewCommandTests.generatedFilesNeverPassPruneOrForce` scans every
   generated file, the README included, and fails on the substring
   `--force`. The criterion requires the README to cover `--force`. Both
   cannot hold as written.

   Interpretation planned against: the test guards generated **startup
   paths** (its doc comment: "a generated startup path … runs plain `db
   prepare`"). A README paragraph telling an operator to run `--force` by
   hand is not a startup path. So the scan is narrowed by the smallest
   amount: in `README.md` only, the new section is cut out before the
   scan. Everything else, including the rest of the README, is scanned as
   before, and `--prune` stays forbidden everywhere (the new section does
   not mention it). **This is a decision the reviewer should confirm.**
   The alternative, a README that sends the reader to `db prepare --help`
   without spelling the flag, fails the acceptance criterion.

### What `--check` does and does not show

`--check` shows a conflict (S2b). For duplicate data it shows only `would
create  users.email_1 …` and `--check: 1 change pending`: it cannot foresee
a refusal (`docs/cli/db-prepare-output.md`, and the `--force` help text).
The duplicated value is in the `error` line of `docker compose logs app`.
The README must not imply `--check` diagnoses duplicates.

### Consistency with #258 (this branch is stacked on PR #265)

Transcript S2c shows `--force` leaving a collection with no index after a
refused rebuild. #258 changed that: the declared index is proved first, or
the dropped one is put back. The README must not repeat S2c. It says
`--force` is data-affecting and run by hand, and points to the "How
`--force` replaces an index" section of `docs/cli/db-prepare-output.md`
for the rest. It does not restate that section.

## Milestone

M2 (admin CRUD and auth; `docs/issues/m2/README.md`, under #214). The
Prose need: deploying the M2 prose-swift image over a database an M1
image created. #214's probe did exactly that, and M2's two new unique
indexes (`users.email_1`, `sessions.token_1`) are the ones whose build can
be refused. An operator of the port needs to know what a failed prepare
looks like and how to recover.

## ADR Coverage

No new API surface. The change is a generated README, a CLI output doc and
tests. Generated deploy files have no ADR and need none.

## Files to Touch

- `Sources/cumulus/AppTemplate/README.md` — add `### When `db prepare`
  fails at start` inside "Deploy", directly after the paragraph that
  begins "The image's entrypoint (`bin/docker-entrypoint`) runs"; add one
  clause to that paragraph saying a failed prepare stops the container
  (see below).
- `Tests/CumulusCLITests/NewCommandTests.swift` — one new test pinning the
  section; narrow `generatedFilesNeverPassPruneOrForce` for that section
  only; add a failing-prepare case to
  `entrypointPreparesTheDatabaseOnlyForServe`; one test that the doc
  section the README names exists.
- `docs/cli/db-prepare-output.md` — rewrite "Container start (#119)" to
  match the entrypoint; correct the sentence under "Flags" that says the
  scan covers every generated file for both flags, and its "#119's
  container entrypoint" wording.
- `docs/issues/m2/README.md` — tick the `#257` line (line 131). No other
  line changes.
- `.claude/agent-memory/issue-planner/` — already updated by the planner;
  the implementer stages these files by explicit path in the same PR.

Not touched: `Sources/cumulus/AppTemplate/compose.yaml`,
`Sources/cumulus/AppTemplate/.env.example` (another session owns them),
the entrypoint, the Dockerfile, any Swift source under `Sources/`.

## Order of Operations

0. **Base.** `git fetch`. If PR #265 has merged, merge `origin/master`
   into this branch (never rebase or force-push); otherwise stay stacked on
   `issue-258-force-keeps-index`. Confirm `docs/cli/db-prepare-output.md`
   has the heading `## How `--force` replaces an index`. If #265 renamed
   it, use the new name everywhere below.

1. **Tests first** (`Tests/CumulusCLITests/NewCommandTests.swift`). Write
   the new tests in "Test Strategy" and watch them fail for the right
   reason. Do not narrow the scan yet.

2. **README section.** Add the section. It is prose, so the wording is the
   implementer's, but every statement below must be present and none may
   be stronger than stated. Keep it to about 40 lines.

   Required content, in this order:

   a. *What happens.* The entrypoint is `set -e`. When `./App db prepare`
      exits 1 the container exits 1 and the server never starts. It exits
      1 for: a conflict (a live index whose `unique` or `sparse` differs
      from the declared one); an index the server refuses to build (a
      unique index over duplicate values); no connection to MongoDB.
      Indexes created before the failure stay.

   b. *The detached deploy hides it.* Name `docker compose up -d`: it
      exits 0 either way, `docker compose ps` leaves the exited container
      out, and `/up` gets no answer. One sentence for the attached form:
      `docker compose up` prints prepare's lines and `app-1 exited with
      code 1`, and keeps running with MongoDB alone.

   c. *How to check after a detached deploy.* A code block with
      `docker compose ps -a`, `curl -fsS http://localhost:8080/up` and
      `docker compose logs app`. Say: `ps -a` shows `Exited (1)` for
      `app`; `/up` answers only once prepare has succeeded and the server
      is listening, so it is the check to rely on; the log holds the
      `conflict` or `error` line.

   d. *`--wait`.* `docker compose up -d --wait` exits 1 with `container …
      exited (1)` when prepare fails at once. The `app` service has no
      healthcheck, so a prepare that fails after some seconds passes
      `--wait`. Use it with the `/up` check, not instead of it.

   e. *Inspect.* `docker compose run --rm app ./App db prepare --check`.
      It writes nothing, exits 1 when anything is pending, and runs
      prepare once (the entrypoint prepares only for `./App serve`). It
      prints a conflict. It does **not** foresee a refused build: for
      duplicates it prints `would create`, and the duplicated value is in
      the `error` line of the log.

   f. *Resolve.* Two cases, then redeploy with `docker compose up -d`:
      - conflict: `docker compose run --rm app ./App db prepare --force`,
        by hand, never in a startup script. It is data-affecting. Point to
        `docs/cli/db-prepare-output.md` in the Cumulus checkout, section
        "How `--force` replaces an index", for what it does and when to
        stop writers first. Do not restate that section.
      - duplicates: fix the data (`docker compose exec mongo mongosh
        __DATABASE_NAME___production`), no flag resolves it.

   Wording rules:
   - Write the doc pointer as a path in the checkout
     (`<cumulus>/docs/cli/db-prepare-output.md`), matching the README's
     existing `<cumulus>` idiom. No GitHub URL: the README has none today.
   - The string `--force` appears only inside this section. `--prune` does
     not appear in the README at all. Never write `--force-recreate`.
   - Do not say `--force` "never loses an index" or that a refused rebuild
     "leaves no index". Both are wrong after #258 in some case; the linked
     section carries the detail.
   - Do not call `--wait` the deploy command.
   - A `--path` app that deploys with the override file adds the same
     `-f compose.yaml -f compose.override.yaml` to these commands. One
     clause is enough.

   Also amend the existing entrypoint paragraph: after "it is idempotent
   and never drops anything", add that a prepare that fails stops the
   container before the server starts, with a pointer to the new section.
   Keep the words "never drops anything".

3. **Narrow the scan.** In `generatedFilesNeverPassPruneOrForce`, for the
   path `README.md` only, remove the text from the section heading up to
   the next line that starts with `## ` before the two `contains` checks.
   `#require` that the heading is found, so a renamed heading fails the
   test instead of silently scanning nothing less. Update the test's doc
   comment: it guards startup paths; the README's failure section is the
   one place a generated file names `--force`, as an instruction for a
   person. Keep the test name, `scanned == generatedTree.count`, and the
   positive controls.

4. **Entrypoint case.** Extend `entrypointPreparesTheDatabaseOnlyForServe`
   (or add a sibling test using the same stub recipe) with a stub `App`
   that records argv and exits 1 when `$1 $2` is `db prepare`. Assert the
   entrypoint's status is 1 and the recorded argv is `["db prepare"]`
   (no `serve` line).

5. **Doc refresh** (`docs/cli/db-prepare-output.md`).
   - Rename the last section to `## Container start` and rewrite it:
     `bin/docker-entrypoint` (#119) is `set -e`, runs plain `./App db
     prepare` only when argv is exactly `./App serve …`, then `exec "$@"`;
     any other command skips it. A status-1 prepare therefore ends the
     container before the server starts. Then the operator-facing facts
     from step 2 b–f, briefly, with the transcript path
     (`docs/demos/m2/index-migrations/transcript.txt`, S2b and S3) as the
     evidence for the detached facts, and one line recording the two
     planning probes (attached form; `--wait` on a 6-second failure:
     `Healthy`, exit 0; Docker 29.8.2, compose v5.6.0, busybox, no
     healthcheck). Say a healthcheck on `app` is what would make `--wait`
     reliable and that the generated compose file has none.
   - Under "Flags", replace "Generated startup paths (`bin/setup`, and
     #119's container entrypoint) … scans every generated file for either
     flag" with the present-tense truth: both startup paths run plain `db
     prepare`; the test scans every generated file for both flags, except
     the README's "When `db prepare` fails at start" section, which names
     `--force` for an operator to run by hand.
   - Grep the repo for the old anchor/heading text `Container start
     (#119)` outside `docs/plans/`, `docs/reviews/` and
     `docs/demos/` and fix any link. (Planning found none.)

6. **Ledger.** In `docs/issues/m2/README.md` change `- [ ] #257` to
   `- [x] #257`. Nothing else in that file.

7. **Gate.** `bin/check`, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`. State
   both results in the PR body. Also state in the PR body: the scan
   narrowing and why (Understanding, point 3), and the two planning
   probes.

8. **Commit** with explicit paths, including the planner's memory files
   under `.claude/agent-memory/issue-planner/`. The message body says the
   change serves M2.

## Test Strategy

All in `Tests/CumulusCLITests/NewCommandTests.swift`, suite `"cumulus
new"`, Swift Testing, using the suite's existing pattern: generate into a
temporary directory with `AppGenerator(destination:appName:"hello",
cumulusDependency:.path("../cumulus"))`, read the generated file, assert
with `contains`. No Docker, no Mongo.

1. **New: `"the README says what a failed db prepare at start looks
   like"`.** Read generated `README.md`. `#require` the heading line
   `### When `db prepare` fails at start`. Take the section: heading to
   the next line starting `## `. Assert:
   - the heading sits after `## Deploy` and before `## JavaScript`;
   - the section contains each of: `docker compose up -d` (and, as a
     separate pin, `docker compose up -d --wait`), `docker compose ps -a`,
     `docker compose logs app`,
     `docker compose run --rm app ./App db prepare --check`,
     `docker compose run --rm app ./App db prepare --force`, `/up`,
     `set -e`, `healthcheck`, `docs/cli/db-prepare-output.md`,
     `` How `--force` replaces an index ``, and `hello_production` (the
     substituted database name);
   - the section does not contain `--prune` or `--force-recreate`;
   - outside the section the README does not contain `--force`;
   - the README still contains `never drops anything`.

   Pin `docker compose up -d` detached with a check that survives the
   `--wait` pin: count occurrences of `docker compose up -d` and of
   `docker compose up -d --wait` and require the first count to be
   greater.

2. **Changed: `"generated files never pass --prune or --force"`.** As in
   step 3. This is a deliberate narrowing, not a regression: the rule it
   guards (startup paths run plain prepare) is unchanged, and test 1 pins
   that `--force` appears nowhere else in the README.

3. **Extended: `"the entrypoint prepares the database only for serve"`.**
   The failing-prepare case in step 4. It pins the fact the README's
   first sentence relies on (the real script, a stub `App`, no daemon).

4. **New: `"the README's doc pointer names a section that exists"`.**
   Read `docs/cli/db-prepare-output.md` through the suite's existing
   `repoRoot` (`NewCommandTests.swift`, the `#filePath`-derived static).
   Assert it contains the line `## How `--force` replaces an index` and
   the line `## Container start`, and does not contain `has no entrypoint
   yet`.

Mutants the implementer should run by hand, each expected to fail the
named test, and list in the PR body:

| Mutant | Fails |
| --- | --- |
| Delete the section from the template README | 1, and 2 (`#require`) |
| Move the section under "Database indexes" | 1 |
| Add `--force` to the "Database indexes" section of the README | 1 and 2 |
| Add `./App db prepare --force` to `bin/docker-entrypoint` | 2 |
| Remove `set -e` from `bin/docker-entrypoint` | 3 |
| Rename the doc heading "How `--force` replaces an index" | 4 |
| Drop the `--check` command line from the section | 1 |

No golden changes. No existing assertion is loosened other than test 2.
`generatesTheTree` is unaffected (no file added or removed).
`CUMULUS_GENERATOR_BUILD=1` exercises a generated app build; the README is
not compiled, so it is expected to pass unchanged, and is run because the
generator's template changed.

## Non-Goals

- **No `compose.yaml` change.** A healthcheck on `app` is what would make
  `--wait` reliable. Another session owns that file, and the runtime image
  has no `curl`/`wget` to probe `/up` with, so it is a design question of
  its own. Suggest a follow-up issue ("generated compose: healthcheck for
  `app` so `up -d --wait` is a real deploy gate"); do not file a fix here.
  The same goes for a `restart:` policy.
- No `.env.example` change.
- No change to `bin/docker-entrypoint` or the `Dockerfile` (no retry, no
  friendlier message on failure, no `--check` first).
- No change to `db prepare` itself, its output, its exit status or its
  help text.
- No `--prune` guidance in the README (transcript S1b). It is a different
  operator task and would widen the scan exemption.
- Do not restate "How `--force` replaces an index" in the README. Link.
- Do not change the documented deploy command in "Deploy" from `docker
  compose up` to a detached or `--wait` form.
- Do not edit `docs/demos/m2/index-migrations/README.md` or the
  transcript. They are the record of the #214 run, including its "not
  probed" note on `--wait`; the new probe result goes in
  `db-prepare-output.md` and the PR body.
- Do not edit prose-swift's README. The port is never regenerated; if its
  README should carry the section, that is a port task.
- Do not tick or edit any other ledger line (#258, #269 belong to other
  PRs).
- Do not propose gitignoring `.claude/agent-memory`.

## Risks

- **The scan narrowing is a judgement call** (Understanding, point 3). If
  the reviewer rejects it, the first acceptance criterion cannot be met as
  written and the issue needs rewording.
- **Stacked branch.** The "How `--force` replaces an index" heading comes
  from PR #265, not yet merged. If #265 is amended again, test 4 catches a
  renamed heading; the README's one sentence about `--force` must be
  re-read against the final doc. If #265 is abandoned, the pointer has no
  target and this plan needs a new one.
- **`--force` wording drift.** Anything the README says about what
  `--force` does can go stale (#269 is open against it). Keeping the
  README to "data-affecting, by hand, see the doc" is the defence.
- **Compose behaviour is version-specific.** The `--wait` and attached
  facts were probed on compose v5.6.0 with busybox stand-ins, not with the
  app image. The detached facts come from the real image (transcript).
  The doc records versions; the README states behaviour without them.
- **`curl` on the host** is assumed by the check block. The README
  already tells the reader to open `http://localhost:8080`; a reader
  without `curl` can open `/up` in a browser. The runtime image has no
  `curl`, so do not write `docker compose exec app curl …`.
- **Substitution.** The section contains `__DATABASE_NAME___production`
  (three underscores before `production`, as elsewhere in the README).
  `substitutesEveryPlaceholder` catches a typo that leaves a token.

## Complexity Assessment

low — one README section, one doc section and tests in a single test
file; the only subtle parts are the narrowed scan and keeping the
`--wait` and `--check` claims no stronger than what was observed.

## Amendment (review of #272)

The plan above is implemented (commit 6cf1c3d). The review of PR #272 found
one blocking fault in test code and three wording or structure faults in
the README. The user approved fixing them. This section is the whole of the
new work. Where it disagrees with the text above, this section wins; the
two places are named in "Superseded" below.

Not in scope here: the `app` healthcheck follow-up issue (review finding 5;
handled separately, so no new ledger box in this PR), `compose.yaml`,
`.env.example`.

### What the review found, and what was checked while amending

1. **Blocking: the failing-prepare case fails on Linux.**
   `Tests/CumulusCLITests/NewCommandTests.swift`, in
   `entrypointPreparesTheDatabaseOnlyForServe`: the stub `App` is first
   written with `String.write(to:atomically: true)` and then given mode
   `0o755`. The failing-prepare case rewrites the stub the same way and
   does not set the mode again. On macOS an atomic rewrite keeps the old
   file's mode. On Linux it does not: the file comes back `0644`, the
   entrypoint gets `./App: Permission denied`, the status is 126 (the test
   expects 1) and `argv.txt` is never written (the test expects
   `["db prepare"]`).

   Confirmed while amending, by running the suite itself (not a replay):
   commit 6cf1c3d piped by `git archive HEAD` into a `swift:6.2-noble`
   container, `swift test --filter NewCommandTests`. Result: 31 tests, 30
   pass, `"the entrypoint prepares the database only for serve"` fails
   with 2 issues, exit status 1. With one line added after the rewrite
   (`setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)`)
   the same container run passes: 31 tests, exit status 0. So this is the
   only Linux fault in the suite, and the fix in A1 is known to work.

   The rest of the file was read for the same pattern. Every other
   `write(to:atomically: true)` in `NewCommandTests.swift` writes a Swift
   source file, a text file or a `Package.swift` that is never executed, so
   the mode does not matter. `posixPermissions` appears in no other file
   under `Tests/CumulusCLITests/`, and no other test there rewrites a file
   it then runs. Only this one place changes.

2. **The scan exemption is wider than the section.** Both tests cut from
   the `###` heading to the next `\n## `, which is `## JavaScript`. The
   section sits in the middle of "Deploy", so the bare-image, `--path`,
   override-file and TLS paragraphs after it are exempt from the `--force`
   scan too, and in rendered Markdown they read as children of the failure
   section.

3. **The override-file sentence misleads.** "An app deployed with the
   override file adds `-f compose.yaml -f compose.override.yaml` to these
   commands." Compose loads `compose.override.yaml` beside `compose.yaml`
   by default, so the flags are not needed. Appended to `docker compose
   logs app`, `-f` means `--follow`; appended to the `run` line, the flags
   go to `./App`.

4. **The README's conflict is narrower than the doc's, and `--force` is
   given for every conflict.** `docs/cli/db-prepare-output.md`, "Per-index
   lines", lists more than `unique`/`sparse`: a live option a declaration
   cannot express (TTL, partial filter, collation), which `--force` drops;
   and a declaration conflict (two models disagree), which no flag
   resolves. Read in `Sources/CumulusData/IndexPreparer.swift` while
   amending: the two summary lines are
   `N conflict(s); rerun with --force to drop and recreate (data-affecting)`
   and
   `N declaration conflict(s); fix the models (no flag resolves it); nothing was written`.
   Neither is always the last line of the output (`--check: N change(s)
   pending` or `created N index(es)` can follow), so the README must not
   say "the last line".

### Superseded

- Step 2, wording rule "A `--path` app that deploys with the override file
  adds the same `-f compose.yaml -f compose.override.yaml` to these
  commands": dropped. The sentence is removed, not rewritten.
- "Files to Touch", README line: the section no longer sits "directly
  after" the entrypoint paragraph. It is the last thing in "Deploy".
- Step 2 a and f, the conflict wording: replaced by step A4 below.
- Step 3 and Test 1, "up to the next line that starts with `## `":
  replaced by the nearer of the next `## ` and `### ` heading (step A2).

### Files to Touch

- `Tests/CumulusCLITests/NewCommandTests.swift` — set the stub's mode after
  every write (the blocking fix); one helper for the failure-section range,
  used by both tests, that stops at the next `## ` or `### ` heading,
  whichever is nearer; new pins for the moved section and the new wording;
  one small test of the helper's boundary.
- `Sources/cumulus/AppTemplate/README.md` — move the failure subsection to
  the end of "Deploy"; drop the override-file sentence; reword the conflict
  definition and the conflict bullet; reword "runs prepare once"; name the
  section in the entrypoint paragraph's pointer.
- `docs/cli/db-prepare-output.md` — "Container start" only: one bullet
  reworded so `--force` is not given for a declaration conflict. No other
  section of this file changes (the rest belongs to PR #265).
- `docs/plans/issue-257.md` — this amendment, already written; stage it.
- `.claude/agent-memory/issue-planner/` — updated by the planner; stage the
  changed files by explicit path.

Not touched: `compose.yaml`, `.env.example`, `bin/docker-entrypoint`, the
`Dockerfile`, `docs/issues/m2/README.md` (the `#257` box is already
ticked), `docs/demos/m2/index-migrations/` (see Non-Goals above; the
review's nit about its stale "Container start (#119)" name is declined for
the same reason, and the PR body should say so), any Swift under
`Sources/`.

### Order of Operations

A0. **Base.** `git fetch`. If PR #265 has merged, merge `origin/master`
    into this branch; otherwise stay stacked. Never rebase or force-push.
    Confirm `docs/cli/db-prepare-output.md` still has the heading lines
    `## Per-index lines` and `## How `--force` replaces an index`, and the
    two summary strings quoted in finding 4. If any changed, use the new
    text everywhere below.

A1. **Blocking fix** (`NewCommandTests.swift`,
    `entrypointPreparesTheDatabaseOnlyForServe`). Add a local closure
    inside the test, for example `writeStub(_ body: String)`, that writes
    `stub` and then calls
    `FileManager.default.setAttributes([.posixPermissions: 0o755],
    ofItemAtPath: stub.path)`. Use it for both writes of the stub (the
    first write and the failing-prepare rewrite), so a third write cannot
    forget the mode. Keep the entrypoint script's own `setAttributes` call.
    Do not switch to `atomically: false` instead: it was not probed on
    Linux here, and the explicit mode says what the test needs.

    Also add the entrypoint's output to the second expectation's message
    (`#expect(recorded() == ["db prepare"], "\(failing.output)")`), so a
    future `Permission denied` is readable in the failure.

A2. **One range helper** (`NewCommandTests.swift`). Add, beside
    `failureHeading`:

    `private static func failureSection(in readme: String) throws -> Range<String.Index>`

    - `#require` the range of `failureHeading + "\n"`.
    - The end is the nearest of the next `"\n## "` and the next `"\n### "`
      after the heading line, or the end of the text when there is neither.
      A `####` heading does not end the section: it would belong to it.
    - Return `heading.lowerBound..<end`.

    Use it in `generatedFilesNeverPassPruneOrForce` (remove that range
    from the README before the scan) and in
    `readmeSaysWhatAFailedPrepareLooksLike` (`section` and `outside`).
    Delete both hand-written range computations. Update the doc comment of
    `generatedFilesNeverPassPruneOrForce`: the cut ends at the next
    heading of either level, so a later subsection is scanned.

    A cut that ends too early is the safe direction: more text is scanned,
    and the section pins fail loudly.

A3. **Move the subsection** (`README.md`). Cut the whole
    `### When `db prepare` fails at start` block and paste it after the
    paragraph "The image does not terminate TLS or proxy; that is the
    host's job (a later milestone)." and before `## JavaScript`. "Deploy"
    then reads: compose run, the entrypoint paragraph, "To run the bare
    image against your own MongoDB", the `--path` build and override file,
    the TLS sentence, the failure subsection.

    In the entrypoint paragraph, the pointer "(see below)" is no longer
    next to its target. Name it: `(see "When `db prepare` fails at start"
    below)`. Keep "never drops anything".

A4. **README wording** (inside the moved section).

    - **Delete** the paragraph "An app deployed with the override file adds
      `-f compose.yaml -f compose.override.yaml` to these commands." Put
      nothing in its place. After this, the string `-f compose.yaml` does
      not appear in the section.
    - **What a conflict is** (first paragraph). Replace "(a live index
      whose `unique` or `sparse` differs from the declared one)" with
      wording that makes the two options examples, not the definition, for
      instance "(a live index that differs from the declared one, for
      example in `unique` or `sparse`)". Do not list the other cases; the
      doc does.
    - **The conflict bullet** under "Then fix the cause". It must say all
      of the following and no more:
      - prepare's output has a summary line that says which kind of
        conflict it is. Quote the two phrases `rerun with --force` and
        `fix the models`. Do not call it "the last line".
      - `rerun with --force`: run `docker compose run --rm app ./App db
        prepare --force` by hand, never in a startup script. It is
        data-affecting: it replaces the live index with the declared one,
        so an option the declaration cannot express (a TTL, a partial
        filter) is lost with it.
      - Before running it, read "Per-index lines" and "How `--force`
        replaces an index" in `<cumulus>/docs/cli/db-prepare-output.md`
        (what counts as a conflict; what `--force` does and when to stop
        writers first). Point; do not restate either section.
      - `fix the models`: two models declare the same index differently.
        No flag resolves it; change the models and deploy the new image.
    - **Nit, the `--check` paragraph.** Replace "It exits 1 when anything
      is pending, and runs prepare once (the entrypoint prepares only for
      `./App serve`)." with a direct sentence, for example "It exits 1
      when anything is pending. The entrypoint does not prepare a second
      time: it prepares only for `./App serve`."
    - The duplicates bullet, the check block, the `--wait` paragraph and
      the first two sentences of the section stay as they are.

    Wording rules from the plan above still hold: `--force` only inside
    this section, no `--prune`, no `--force-recreate`, no claim that
    `--force` "never loses an index".

A5. **Doc** (`docs/cli/db-prepare-output.md`, "Container start", last
    bullet). Change "`--force` resolves a conflict (by hand, see "How
    `--force` replaces an index")" so it says: `--force` resolves a
    conflict with a live index (by hand; same pointer), and a declaration
    conflict needs a model fix. One clause. Nothing else in the file.

A6. **Tests.** Add the pins in "Test Strategy" below. Run the mutants
    there by hand.

A7. **Gate, macOS.** `bin/check`, then
    `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.

A8. **Gate, Linux.** Run `NewCommandTests` in a `swift:6.2-noble`
    container on the container's own filesystem (not a bind mount of the
    worktree; macOS file sharing does not reproduce the mode fault
    reliably and a worktree's `.git` is a file the container cannot
    follow). Stage the changes first (`git add` with explicit paths;
    staging is not committing), then, from the worktree root:

    ```
    git archive --format=tar "$(git write-tree)" \
      | docker run --rm -i --name issue-257-linux swift:6.2-noble bash -c '
          mkdir -p /work/cumulus && cd /work/cumulus && tar -xf - &&
          swift test --filter NewCommandTests 2>&1 | tail -40;
          echo "status: ${PIPESTATUS[0]}"'
    ```

    Expected: `Test run with 32 tests in 1 suite passed` (31 today plus
    new test 5) and `status: 0`. The build takes a few minutes. The nested
    generator build is skipped there (no `CUMULUS_GENERATOR_BUILD`), which
    is fine: the fault is in the entrypoint test. A line `Internal Error:
    dataCorrupted … "Corrupted JSON"` from the `@Model` macro plugin may
    print during the build; it is harmless (ADR 0017). Use `git archive`,
    not `tar` of the working tree: macOS `tar` adds AppleDouble `._*` files
    that break other suites. If Docker is not reachable in the session,
    say so in the PR body and do not claim the Linux result.

A9. **Commit** as a new commit on the branch (do not amend 6cf1c3d), with
    explicit paths. The message body says the change serves M2 and
    addresses the #272 review. Update the PR body: both gate results, the
    Linux run and its test count, the declined demo-README nit, and that
    the healthcheck follow-up is handled outside this PR.

### Test Strategy

All in `Tests/CumulusCLITests/NewCommandTests.swift`, suite `"cumulus
new"`. Test numbers refer to the list in "Test Strategy" above.

- **Test 3, `"the entrypoint prepares the database only for serve"`.** No
  new expectation: the two that exist (`failing.status == 1`,
  `recorded() == ["db prepare"]`) are the pin. They pass on macOS today
  and must pass on Linux after A1. The proof is the container run in A8,
  and nothing on macOS can stand in for it.

- **Test 1, `"the README says what a failed db prepare at start looks
  like"`.** Keep every existing pin. Add:
  - the section contains `rerun with --force`, `fix the models` and
    `Per-index lines`;
  - the section does not contain `-f compose.yaml`, `docker build` or
    `TLS` (the cut is the section and nothing after it; the override
    sentence is gone);
  - `outside` contains `docker build --build-context cumulus=`,
    `compose.override.yaml` and `does not terminate TLS` (the deploy
    instructions are scanned again);
  - the heading comes after the TLS sentence: the range of `does not
    terminate TLS` ends before the heading starts. The existing "after
    `## Deploy`, before `## JavaScript`" checks stay.

- **Test 2, `"generated files never pass --prune or --force"`.** Same
  expectations, now through the helper. Not a loosening: the exempt range
  gets smaller.

- **Test 4, `"the README's doc pointer names a section that exists"`.**
  Add: the doc has the line `## Per-index lines`, and contains `rerun with
  --force to drop and recreate` and `fix the models (no flag resolves
  it)`. The README quotes those phrases; this keeps them from going stale
  against the doc.

- **New test 5, `"the failure-section cut stops at the next heading of
  either level"`.** No generator. Call `failureSection(in:)` on two
  hand-written strings and check the text outside the returned range:
  - heading, a body line, `\n### Later\nlater --force\n`, then
    `\n## JavaScript\n`: the outside text contains `### Later` and
    `later --force`;
  - heading, a body line, `\n#### Detail\ninner\n`, then
    `\n## JavaScript\n`: the outside text does not contain `inner` and
    does contain `## JavaScript`;
  - a string without the heading: the call throws (the `#require`).

Mutants to run by hand, each expected to fail the named test; list them in
the PR body:

| Mutant | Fails |
| --- | --- |
| Remove the `setAttributes` call from `writeStub` | 3, on both platforms (the first write is then not executable either) |
| Make the helper look for `"\n## "` only | 5 |
| Move the section back above "To run the bare image" | 1 (`docker build` inside the section; heading before the TLS sentence) |
| Add `--force` to the "To run the bare image" paragraph | 1 and 2 |
| Add a `### Later` subsection with `--force` after the failure section | 1 and 2 |
| Put the override-file sentence back | 1 |
| Put the conflict bullet back to `--force` alone, with no `fix the models` | 1 |
| Rename `## Per-index lines` in the doc | 4 |

The first mutant cannot show the original fault on macOS (leaving the mode
off only the rewrite passes there). That is why A8 is a required step and
not a courtesy.

No golden changes. `generatesTheTree` and `substitutesEveryPlaceholder`
are unaffected: no file is added, removed or given a new token (the moved
section keeps `__DATABASE_NAME___production`).

### Risks

- **The Linux run is the only proof of the blocking fix.** If it is
  skipped, the PR is in the state the review blocked.
- **Stacked on #265.** The two summary strings and the `## Per-index
  lines` heading come from files #265 also edits. Test 4 catches a rename
  after a merge; A0 checks before the work starts.
- **Quoted phrases.** The README now quotes two fragments of `db prepare`
  output. Test 4 ties them to the doc, and the doc's summary table is tied
  to the code by the existing `IndexPreparer` tests. A change to the
  output wording now needs a README edit as well.
