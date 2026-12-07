# Issue #214: Risk: index migrations in anger — new and changed indexes against a deployed M1 database

Planned 2026-12-07 against cumulus `origin/master` at e63858f (branch
`automated/issue-214-index-migrations-f78bcc`, same commit) and prose-swift
`origin/master` at 6680dc7. "Read" means checked in a source file during
planning. "Probed" means run during planning. Every predicted output below is
**read, not run** unless it says probed; the probe exists to replace the
predictions with what really happens.

## Understanding

This is a `kind:risk` issue. Its deliverable is a **transcript**, not code:
a script that deploys an M2 image of Prose over a database an M1 image
created, and records what `db prepare` prints and what the container does
when the declarations (a) add indexes, (b) change one, (c) add a unique
index over duplicate data. Surprises become filed `kind:gap` issues. A
decision on session expiry is recorded on #212.

What the code says today (read):

- `Index<M>` (`Sources/CumulusData/Index.swift`) has exactly two public
  forms: `init(_ keys: PartialKeyPath<M>..., unique: Bool = false, sparse:
  Bool = false)` and `static func text(_:weights:)`. **There is no TTL
  support.** `expireAfterSeconds` appears once in `Sources/`, in the doc
  comment of `LiveIndex.options` (`IndexPlan.swift`), as an option *a
  declaration cannot express*. A live index that carries it never matches a
  declaration (`LiveIndex.matches` requires `options.isEmpty`).
- `IndexPlan.diff`: same name and different keys/`unique`/`sparse`/options
  is a conflict; same keys under another name is a conflict; a live index
  no declaration names is `undeclared` and kept. A key change renames the
  index (names derive from keys), so it is a *create plus an undeclared*,
  not a conflict. Only an option change under the same keys is a conflict.
- `IndexPreparer.prepare`: creates run even when the same run reports a
  conflict; a server refusal stops the run (collections after it are not
  touched); under `--force` drops run before creates, one command each,
  with no rollback.
- `IndexReport.exitStatus`: 1 for an unresolved conflict or a server error.
- `Sources/cumulus/AppTemplate/bin/docker-entrypoint` (prose-swift's copy
  is identical in behaviour): `set -e`, then `./App db prepare` only when
  argv is exactly `./App serve`, then `exec "$@"`. A non-zero prepare ends
  the container with that status before the server starts.
- `compose.yaml` (template and prose-swift) has no `restart:` policy and no
  healthcheck on `app`.
- `cumulus g auth` generates `User` with `Index(\.email, unique: true)` and
  `Session` with `Index(\.token, unique: true)` and nothing on `expiresAt`
  (`Sources/cumulus/AuthTemplate/app/models/{User,Session}.swift`).
  `Session.resume` deletes an expired session when its cookie is presented.
  prose-swift master carries both models and registers them last:
  `[Post, Category, Tag, Identity, Page, SiteSetting, User, Session]`.
- prose-swift's index declarations for the six M1 collections are
  **unchanged** between its last M1 commit (6945fce) and master (6680dc7).
  So a stock M2 deploy only *adds* `users.email_1` and `sessions.token_1`.
  The "changed index" case must be forced by editing a declaration in a
  scratch copy, as the issue says. There is no admin listing index on
  `posts` yet (#218 is in progress in another session).

Probed while planning (Docker 29.8.2, compose 5.6.0, busybox service that
prints a line and exits 1):

- `docker compose up -d` **exits 0** when the service exits 1 straight away.
- `docker compose ps` (no `-a`) prints **nothing** for it; `ps -a` shows
  `exited 1`.
- `docker compose up -d --wait` exits 1 and prints `container … exited (1)`.
- `docker compose logs app` holds the printed line.

That is the likeliest surprise: the operator's deploy command succeeds
while the site is down. The probe must show it with the real image.

Interpretations this plan makes, flagged:

1. **"The M1 demo's deployed database" no longer exists** (`bin/demo-m1`
   ends with `down -v`). The probe rebuilds it: an image of prose-swift at
   its last M1 commit, started under compose, seeded with `App db seed
   --allow-production`, exactly as the M1 demo did.
2. **There is no M1 tag in prose-swift.** The baseline is prose-swift
   `6945fce` (2026-11-30, "Merge pull request #9 … share-buttons", the last
   commit before `g auth` ran in `7368fdc`) built against cumulus `d3bd1d0`
   (2026-11-30, merge of #127's PR #197, the commit prose-swift's seed work
   was merged against). This pairing is **not build-verified by the
   planner**; see Risks for the fallback.
3. **"The M2 image" is prose-swift `origin/master` at probe time** (6680dc7
   or later) against the cumulus branch HEAD. M2 is not finished; #219's
   demo comes after this issue. The transcript header records both SHAs.
4. **The unique-over-duplicates case uses `users.email`**, with two
   documents inserted by `mongosh` before the M2 deploy. M1 has no `users`
   collection, so this stands for "a collection that gained documents
   before it gained its unique index". It needs no extra image.
5. **The script and transcript live in cumulus under
   `docs/demos/m2/index-migrations/`**, not in prose-swift: another session
   is working in prose-swift, and the subject is the framework's command.

**Recommended session-expiry decision: lazy deletion only, as Prose does.**
No TTL index in M2, no TTL gap filed against M2. Reasons, all read:

- Prose has no TTL and no sweeper: `prose-rails/app/models/session.rb` sets
  `expires_at` and offers `expired?`; `concerns/authentication.rb:29-31`
  destroys an expired session when its cookie comes back;
  `config/recurring.yml` has no session job. The generated `Session.resume`
  already ports that (ADR 0029, "Expired session deleted: ported").
- `Index` cannot express `expireAfterSeconds`. Adding it is new
  app-developer API with no accepted ADR (see ADR Coverage).
- No M2 Prose need pulls it (CLAUDE.md prime directive 2). Rows left by
  browsers that never return are one per sign-in of a handful of admins.
- The named need is in M3: epic #20 lists "Cache store: TTL-indexed
  collection" (PRD §4.5, ADR 0003). TTL on `Index` gets designed there, and
  `Session` can adopt it then.
- Scenario S4 below checks the stopgap: an operator can create the TTL
  index by hand and plain `db prepare` keeps it.

The approval gate after this plan is where a person overrules that. If the
decision is flipped to "TTL index now", this issue **stops**: file the gap
with `needs-adr`, run `/design-api`, and do not write code here.

## Milestone

M2 — Admin CRUD (PRD §5: "… index migrations in anger"). Epic #19's "Index
migrations exercised in anger" item; ledger row #214 (16) in
`docs/issues/m2/README.md`. The Prose need: M2 is the first deploy where
prose-swift's declarations (`User`, `Session` from #216) meet a database an
earlier version created, and #219's M2 demo deploys that image; #219
depends on this issue.

## ADR Coverage

**No new API surface.** The probe uses `App db prepare` and its flags as
ADR 0013 §8 and `docs/cli/db-prepare-output.md` already define them, and
the generated entrypoint and compose file (deploy files, which need no ADR).

**TTL on `Index` is not covered by any accepted ADR.** ADR 0013 §8 defines
`Index(_:unique:sparse:)` only; ADR 0016 adds `.text`; ADR 0034 concerns
sparse unique indexes in the generators. Nothing in `docs/adr/` mentions
`expireAfterSeconds` or TTL on a model index (ADR 0003 and PRD §4.5 say only
that the cache store *uses* a TTL-indexed collection). So
`Index(\.expiresAt, expireAfter: 0)` or any equivalent **needs `needs-adr`
and `/design-api` before any code**. This plan recommends not pulling it
into M2; it does not design it.

If the probe finds a gap whose fix changes what an app developer writes
(not only what the CLI prints or what a generated file says), the filed
issue carries `needs-adr`.

## Files to Touch

All in cumulus. No file under `Sources/`, `Tests/` or `Plugins/` changes.
Nothing in `~/Projects/full-stack-vapor/prose-swift` or the main cumulus
checkout changes.

- `docs/demos/m2/index-migrations/probe` — new, executable bash script
  (bash 3.2-portable, modelled on prose-swift's `bin/demo-m1`): builds the
  four images from scratch copies, runs scenarios S0–S5, prints the
  transcript. Kept beside the transcript so the result can be reproduced.
- `docs/demos/m2/index-migrations/transcript.txt` — new: the script's full
  output from one real run, unedited.
- `docs/demos/m2/index-migrations/README.md` — new: what was asked, the
  baseline and SHAs, one section per scenario (what the operator did, what
  `db prepare` printed, what the container did, how they recover), the
  list of surprises with their issue numbers or the sentence "the probe
  found no gaps", and the session-expiry decision with a link to the #212
  comment.
- `docs/issues/m2/README.md` — tick `#214`; add an indented box per gap
  issue filed (unticked, with its number and title), or an indented line
  "no gaps found"; add one line recording the session-expiry decision.
- `docs/plans/issue-214.md` — this file; review amendments are appended.
- `.claude/agent-memory/issue-planner/` — already updated by the planner;
  stage by explicit path if the implementer's commit includes it.

`docs/demos/m2/` does not exist yet. #219 will add `docs/demos/m2/README.md`
and `transcript.txt` for the M2 demo; the `index-migrations/` subdirectory
keeps clear of them.

Not files, but deliverables: one comment on #212 (the decision), one
`gh issue create` per confirmed surprise, one comment on epic #20 naming
`Session.expiresAt` as a second consumer of TTL support.

## Order of Operations

### Hard rules for the probe (other sessions share this machine)

- Never modify, check out a branch in, fetch into, or build inside
  `~/Projects/full-stack-vapor/prose-swift` (another session is on
  `issue-218-admin-posts` there with uncommitted changes) or
  `~/Projects/full-stack-vapor/cumulus` (the main checkout). No
  `git worktree add` against either: it writes into their `.git`.
- Source trees are scratch copies under `mktemp -d`:
  - prose-swift: `git clone --no-hardlinks
    ~/Projects/full-stack-vapor/prose-swift "$SCRATCH/prose-src"` (a local
    clone only reads the source repository's committed objects), then
    `git -C "$SCRATCH/prose-src" archive <sha> | tar -x -C <dir>` per tree.
    If master has moved on GitHub, clone
    `git@github.com:nwwatson/prose-swift.git` instead.
  - cumulus: `git archive <sha> | tar -x -C <dir>` run from the issue
    worktree (read-only; the archive includes `.dockerignore`).
- No native `swift build` anywhere. All compiling happens inside
  `docker build`, whose only inputs are the scratch directories.
- Compose project name `cumulus-214-probe-$$`. Image tags `cumulus-214-m1`,
  `cumulus-214-m2`, `cumulus-214-m2-keys`, `cumulus-214-m2-options`.
- MongoDB is the compose project's own `mongo:8` container on its own
  volume, with no published port. Never the host's `localhost:27017` (a
  container named `cumulus-204-mongo` is published there). The override
  also sets `MONGO_URL: mongodb://mongo:27017/cumulus_214_probe`, so the
  database name is distinct too; server messages will show that name.
- App port: `PROBE_PORT`, default 8214, with `bin/demo-m1`'s pre-flight
  (8080 and 8090 were in use during planning).
- Cleanup, in an EXIT trap: `docker compose -p <project> down -v`,
  `docker rmi` the four tags, `rm -rf "$SCRATCH"`. Never `docker system
  prune`, never remove by pattern, never touch `prose-preview-*`,
  `prose-swift-preview` or `cumulus-204-mongo`.
- Builds are sequential. One M1-era build took 247 s without cache
  (`docs/demos/m1/transcript.txt`); budget about 20 minutes for four, more
  while another session is building.

### Steps

0. Confirm the branch is on `origin/master` (`git fetch origin`; rebase if
   it moved). Read `docs/cli/db-prepare-output.md`; it is the contract the
   transcript is compared with.

1. Write `docs/demos/m2/index-migrations/probe`. Knobs with defaults,
   all printed in the header: `PROSE_M1=6945fce`, `CUMULUS_M1=d3bd1d0`,
   `PROSE_M2=<prose-swift origin/master at run time, then pinned>`,
   `CUMULUS_M2=<the branch HEAD, then pinned>`, `PROBE_PORT=8214`,
   `PROBE_TIMEOUT=180`. Helpers:
   - `wait_for_up` (poll `GET /up` for `ok`), as in `bin/demo-m1`.
   - `wait_for_exit`: poll `docker inspect -f '{{.State.Status}}
     {{.State.ExitCode}}' "$(compose ps -aq app)"` until `exited`.
   - `indexes`: `compose exec -T mongo mongosh --quiet cumulus_214_probe
     --eval 'db.getCollectionNames().sort().forEach(c =>
     db[c].getIndexes().forEach(i => print(c, JSON.stringify(i))))'`.
   - `deploy <tag> <compose-file>`: write the override (image, `ports:
     !override`, the `MONGO_URL`), `compose rm -sf app` (so the next
     `logs app` holds this start only), `compose up -d --no-build`, print
     its exit status, then print `ps` (no `-a`), `ps -a`, the inspect line,
     `logs --no-log-prefix app`, and `curl -s -o /dev/null -w '%{http_code}'
     /up` (or `no answer`).
   - `reset_to_m1`: `compose down -v`, deploy `cumulus-214-m1` with the M1
     tree's `compose.yaml`, `wait_for_up`, `exec -T app ./App db seed
     --allow-production`, `indexes`.
   `SECRET_KEY_BASE="$(openssl rand -hex 64)"` is exported before the first
   compose call (the M2 `compose.yaml` requires it; the M1 one ignores it).
   M1 phases use the M1 tree's `compose.yaml`, M2 phases the M2 tree's, on
   the same project name, so the `mongo-data` and `uploads` volumes carry
   over, as a real deploy's would.

2. Build the four images, each with `docker build --build-context
   cumulus=<cumulus tree> -t <tag> <prose tree>`:
   - `cumulus-214-m1`: prose `PROSE_M1`, cumulus `CUMULUS_M1`.
   - `cumulus-214-m2`: prose `PROSE_M2`, cumulus `CUMULUS_M2`, unedited.
   - `cumulus-214-m2-keys`: a copy of the M2 prose tree with
     `app/models/Post.swift` edited: `Index(\.categoryID)` becomes
     `Index(\.categoryID, \.publishedAt)`, and `Index(\.status,
     \.updatedAt)` is added (the admin listing index the issue expects).
   - `cumulus-214-m2-options`: a copy of the M2 prose tree with
     `app/models/Identity.swift` edited: `Index(\.handle, unique: true,
     sparse: true)` becomes `Index(\.handle, unique: true)`.
   The edits are applied by the script (print a `diff -u` of each into the
   transcript) and exist only in the scratch directory. Two edited images,
   not one: a key change and an option change end differently (exit 0 and
   exit 1), and one image would hide the first behind the second.

3. Run the scenarios. Each starts with `reset_to_m1` unless it says
   otherwise, and ends with `indexes`.

   **S0 — baseline.** `reset_to_m1` alone. Records the M1 entrypoint's
   create lines and the M1 index set.

   **S1 — new indexes (stock M2).** `deploy cumulus-214-m2`.
   Predicted: `create     users.email_1  { email: 1 } unique`,
   `create     sessions.token_1  { token: 1 } unique`, `created 2 indexes`;
   container running; `/up` 200. Then `compose restart app` and
   `exec -T app ./App db prepare --check`: predicted `nothing to do`, 0.

   **S2a — changed keys.** `deploy cumulus-214-m2-keys`. Predicted:
   `create     posts.categoryID_1_publishedAt_1  { categoryID: 1,
   publishedAt: 1 }`, `create     posts.status_1_updatedAt_1  { status: 1,
   updatedAt: 1 }`, `undeclared posts.categoryID_1  { categoryID: 1 } (kept;
   --prune drops it)`, the two auth creates, `created 4 indexes`; exit 0;
   container running. Restart once more to show the `undeclared` line
   repeats on every start. Then the operator's cleanup: `compose run --rm
   app ./App db prepare --prune`, predicted `drop       posts.categoryID_1
   { categoryID: 1 }`, `dropped 1 index`, 0.

   **S2b — changed options (the conflict).** `deploy
   cumulus-214-m2-options`, `wait_for_exit`. Predicted: the two auth
   creates **are made**, then `conflict   identities.handle_1  declared
   { handle: 1 } unique, live { handle: 1 } unique sparse`, `1 conflict;
   rerun with --force to drop and recreate (data-affecting)`, `created 2
   indexes`; `up -d` exits 0; `ps` shows nothing; `ps -a` shows `exited
   (1)`; `/up` has no answer. Also run `compose up -d --no-build --wait`
   and record its status (predicted 1). Then recovery: `compose run --rm
   app ./App db prepare --check` (predicted 1, same conflict line),
   `compose run --rm app ./App db prepare --force` (predicted `drop
   identities.handle_1 …`, `create     identities.handle_1  { handle: 1 }
   unique`, 0; all four seeded identities have a handle), `compose up -d`,
   `wait_for_up`. (`compose run` passes the entrypoint, which prepares only
   for `./App serve`, so the one-off runs once.)

   **S2c — `--force` whose recreate fails.** As S2b up to the exited
   container. Then insert two identities without a `handle` with `mongosh`
   (fields: `_id`, `name`, `isAuthor: false`, `createdAt`, `updatedAt`) —
   legal under the live sparse index. Then `compose run --rm app ./App db
   prepare --force`. Predicted: `drop       identities.handle_1 …`, then
   `error      identities.handle_1  … E11000 … dup key: { handle: null }
   (DuplicateKey, code 11000)`, `stopped at the error; created before it:
   nothing`, exit 1 — and `indexes` shows **no** `handle_1` at all: the old
   index is gone and the new one was refused. Then `compose up -d` again
   and record that the container still exits 1.

   **S3 — unique index over duplicate data.** After `reset_to_m1`, insert
   two `users` documents with `email: "dup@example.com"` with `mongosh`.
   `deploy cumulus-214-m2`, `wait_for_exit`. Predicted: `error
   users.email_1  … E11000 duplicate key error collection:
   cumulus_214_probe.users index: email_1 dup key: { email:
   "dup@example.com" } (DuplicateKey, code 11000)`, `stopped at the error;
   created before it: nothing`; exit 1; `sessions.token_1` **not** created
   (the run stops; `Session` is registered after `User`). Recovery: delete
   one duplicate, `compose up -d`, `wait_for_up`; predicted both creates.

   **S4 — a hand-made TTL index (informs the session decision).** On S1's
   end state (run S1's deploy again after a reset, or order S4 straight
   after S1): `db.sessions.createIndex({ expiresAt: 1 }, {
   expireAfterSeconds: 0 })` with `mongosh`, then `compose restart app`.
   Predicted: `undeclared sessions.expiresAt_1  { expiresAt: 1 } with
   expireAfterSeconds (kept; --prune drops it)`, `nothing to do`, exit 0,
   container running. Do not wait for Mongo's TTL monitor to delete
   anything; that is the server's behaviour, not ours.

   **S5 — closing state.** `exec -T app ./App db prepare --check` on the
   last healthy deployment, and `indexes`.

4. Run the script once end to end, `… 2>&1 | tee transcript.txt`. Pin the
   two M2 SHAs it used as the script's defaults. Commit the transcript
   unedited. If a scenario's output differs from the prediction above, the
   transcript wins; say so in the README. Do not tune the script until the
   predictions come true.

5. Write `docs/demos/m2/index-migrations/README.md` from the transcript.
   For each scenario: operator action, `db prepare` lines (quoted from the
   transcript), container state, recovery. Answer the issue's three
   questions in so many words: does a conflict fail the container start;
   does a unique index over duplicates fail loudly; session expiry.

6. Triage surprises. A surprise is an outcome an operator following the
   generated README could not have predicted, or one that contradicts
   `docs/cli/db-prepare-output.md`. Candidates the planner expects — file
   **only those the real run confirms**, each as its own `kind:gap` issue
   (`gh issue create`, labels `kind:gap` plus `area:cli` or `area:odm`,
   body citing the transcript lines):
   - **`docker compose up -d` succeeds while the app container exited 1,
     and `ps` hides it.** The generated README's deploy section says the
     entrypoint's prepare "is idempotent and never drops anything" and
     nothing about a failed prepare stopping the container, how to see it
     (`ps -a`, `logs app`, `up -d --wait`), or how to run `--check` /
     `--force` (`compose run --rm app ./App db prepare …`). Likely fix:
     template README, perhaps `--wait` in its deploy command.
   - **`--force` is drop-then-create with no way back (S2c).** A refused
     recreate leaves the collection with neither index.
     `db-prepare-output.md` warns that uniqueness lapses during the
     rebuild, not that the rebuild can fail.
   - **On a single-host compose deploy the old container is stopped before
     the new image prepares**, so a conflict or duplicate is an outage,
     not a refused deploy. Probably inherent until M5 (Kamal); record it in
     the README and mention it on epic #22 rather than filing, unless the
     run shows something worse.
   - **The `error` line prints the duplicated value** (an email address in
     S3) into the container log. Record it; file only if judged a real
     exposure.
   Anything else unexpected gets the same treatment. Not surprises: the
   repeating `undeclared` line (designed), creates happening beside a
   conflict (designed, documented).
   Do **not** fix any gap in this PR.

7. Record the session-expiry decision as a comment on #212 (closed issues
   accept comments): the decision, the five reasons from Understanding, the
   S4 transcript lines, and the caveat that a later declared
   `Index(\.expiresAt)` would conflict with a hand-made TTL index of the
   same keys. Add a one-line comment on epic #20 beside its "Cache store:
   TTL-indexed collection" item: `Session.expiresAt` (from `g auth`) is a
   second consumer when TTL support is designed. Copy the decision into the
   probe README.

8. Update `docs/issues/m2/README.md`: tick #214, add the gap boxes (or "no
   gaps found"), add the decision line.

9. Run `bin/check` (nothing it lints changed; it is the gate all the same)
   and state the result in the PR body, with the transcript's header lines
   and the list of issues filed. Confirm with `docker ps -a`, `docker
   images` and `docker volume ls` that nothing named `cumulus-214-*` is
   left, and with `git -C ~/Projects/full-stack-vapor/prose-swift status
   -sb` that the other session's tree is as it was.

## Test Strategy

**No new Swift tests**, as the issue says. No existing test or golden
changes. The behaviours the probe exercises are already pinned:
`Tests/CumulusDataTests/IndexPlanTests.swift` ("report lines and exit
status") for wording and status, and `IndexIntegrationTests` against a real
MongoDB for conflicts, `--force`, `--prune` and "a unique index over
duplicates surfaces the server's error".

The artifact is `transcript.txt`. What makes it trustworthy:

- It is the unedited output of the committed script, with the date, Docker
  version and all four SHAs in its header.
- Every scenario prints the live index set (`getIndexes`) before and
  after, so a claim like "the old index is gone" is shown, not inferred.
- Every deploy prints `up -d`'s exit status, `ps`, `ps -a`, the container's
  state and exit code, the app log, and the `/up` status.
- S1 is the positive control: if S1 does not print the two auth creates
  and serve `/up`, the baseline or the image is wrong and the other
  scenarios mean nothing. Stop and fix the script.

If a gap is later fixed, *that* issue adds tests in the repo's idioms (a
real-MongoDB `IndexIntegrationTests` case for preparer behaviour;
generate-then-build / file-content pins in `CumulusCLITests` for template
README or compose changes). Not here.

## Non-Goals

- **No TTL support in `Index`**, no `expireAfter:` parameter, no change to
  `IndexSpecification`, `LiveIndex.neutralKeys` or `createCommand`. It
  needs an ADR, and the plan recommends M3.
- **No `expiresAt` index and no sweeper in the `g auth` template** or in
  prose-swift's `Session`.
- **No fix for any gap found.** No edits to
  `Sources/cumulus/AppTemplate/{README.md,compose.yaml,bin/docker-entrypoint}`,
  `docs/cli/db-prepare-output.md`, `IndexPreparer.swift` or
  `IndexPlan.swift`. No `restart:` policy, no app healthcheck, no `--wait`.
- **No commit to prose-swift.** The declaration edits live and die in the
  scratch directory. Do not add the admin listing index to prose-swift;
  #218 owns that choice.
- **No data migrations** (`db/migrate`), no online index builds, no
  rolling-deploy simulation (issue: out of scope).
- **The probe is not wired into `bin/check`** or any test. It needs Docker
  and about twenty minutes.
- **No script in `bin/`.** It pins SHAs and is a one-time record.
- **No reuse of the other session's containers or images**
  (`prose-preview-*`, `prose-swift-preview`).
- Do not run the M2 demo (#219) or tick epic #19.

## Risks

- **The M1 pairing may not build today.** `6945fce` + `d3bd1d0` is read
  from the two histories, not built by the planner. `swift:6.2-noble` and
  `ubuntu:noble` are moving tags. If the M1 image fails: try cumulus
  `720ce3e` (the last M1 commit; it only adds a generator skip-list over
  `d3bd1d0`). If that fails too, fall back to a **constructed** baseline:
  deploy the stock M2 image on an empty volume, seed, then drop the `users`
  and `sessions` collections with `mongosh`. That is index-for-index an M1
  database, because the six M1 collections' declarations are identical at
  `6945fce` and `6680dc7` (read). The README and transcript header must
  then say the baseline was constructed, and why.
- **prose-swift master may not build against the cumulus branch HEAD** if
  one of them moved since planning. Pin the pair that builds; record it.
- **If #218 merges before the probe runs**, master may declare an admin
  listing index itself. S1 then prints more creates, and the S2a edit must
  be adjusted so it still changes keys on an M1 collection. Predictions
  above are for 6680dc7.
- **Shared machine.** Four image builds compete with the other session's
  builds for CPU and Docker disk. A build that dies for lack of space is
  not a finding; clear only this probe's own images and retry.
- **`ports: !override` and the two-compose-file switch** work in
  `bin/demo-m1` on compose 5.6.0; an older compose rejects the tag.
- **Predictions are from reading.** The exact server message text in the
  `error` lines (prefix before `E11000`) is the server's and may differ;
  search for `E11000`, never anchor on the start.
- **Triage is a judgment.** The acceptance criterion is "each surprising
  outcome becomes a filed issue". When unsure whether something is a
  surprise, file it; the reviewer can close it.
- **A flipped session decision changes the issue's shape**: TTL now means
  `needs-adr`, `/design-api`, a new ADR and ODM work, none of which this
  plan covers.

## Complexity Assessment

**medium** — agreed with the label. No framework code changes and no new
tests, which alone would be low; but the probe orchestrates four Docker
image builds from scratch copies of two repositories at four commits, must
stay out of two checkouts other sessions are using, has an unverified M1
build pairing with a fallback, and ends in judgment calls (which outcomes
are gaps, and the session-expiry decision). It would become high only if a
gap fix or TTL support were pulled into this issue, which Non-Goals forbid.
