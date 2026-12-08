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
