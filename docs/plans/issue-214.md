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

## Amendment (review of PR #259)

Written 2026-12-07 after the probe was built (712054c) and reviewed
(`docs/reviews/issue-214-pr-259.md`, verdict: nothing blocks merge). The
sections above are left as planned. Where they disagree with this
amendment, the amendment is right.

Scope of the amendment's fixes: **documentation and issue comments only.**
No Swift change, no change to `docs/demos/m2/index-migrations/probe`, no
re-run of the probe, and no edit to
`docs/demos/m2/index-migrations/transcript.txt`, which is the unedited
artifact of the recorded run.

### (a) Departures the build already made

These are records, not work. Nothing here needs doing.

1. **prose-swift was cloned from GitHub, not from the local checkout.**
   - Planned (Hard rules): `git clone --no-hardlinks
     ~/Projects/full-stack-vapor/prose-swift`, with the GitHub URL as the
     fallback "if master has moved on GitHub".
   - Built: the probe clones `PROSE_REPO`, default
     `git@github.com:nwwatson/prose-swift.git`. The transcript header
     records it (`prose-swift cloned from: …`).
   - Why: the builder's reason is not written down in the commit or the PR
     body. The reasons that can be read from the result are these. The
     script is committed, and a default that names a path on one machine
     cannot be re-run anywhere else. The local checkout was on another
     session's branch (`issue-218-admin-posts`), so cloning the remote
     also keeps the probe wholly out of it. The plan allowed this route.
   - Cost: a re-run needs read access to the prose-swift GitHub
     repository, which is private. Fix (b)4 puts that in the README.
2. **`deploy` does not run `compose rm -sf app`.**
   - Planned (step 2, `deploy`): remove the app container first, so that
     `logs app` holds one start only.
   - Built: `deploy` runs `docker compose up -d --no-build` and lets
     compose recreate the container. It takes a timestamp first and prints
     `logs --no-log-prefix --since <timestamp> app`.
   - Why: `up -d` alone is what an operator runs. Removing the container
     first would have hidden two things the transcript now shows: compose
     prints `Recreate`, `Recreated`, `Started` for a new image (the old
     version stops before the new one prepares, noted on epic #22), and
     the same image again restarts an exited container (S2b's `--wait`
     step and the recoveries). `--since` gives the one-start log without
     changing the deploy.
   - Side effect: after `compose restart app`, the log window also holds
     the stopped server's last output. See the blank lines in (b)4.
3. **The TTL note went on epic #21, not epic #20.**
   - Planned (Understanding, Files to Touch, step 7): "epic #20" as the
     home of "Cache store: TTL-indexed collection", called M3.
   - The plan was wrong. Epic #20 is M3 (jobs, mail, subscribers). The
     item is on epic #21, M4.
   - Built: the note is comment 7497341046 on #21. The #212 decision
     comment and the README name #21. The user approved posting it there.
   - Every "epic #20" and "M3" beside the cache store in the sections
     above should be read as "epic #21" and "M4".
4. **The scenarios ran in the order S0, S1, S4, S2a, S2b, S2c, S3, S5.**
   - Planned: S4 listed after S3, with "or order S4 straight after S1"
     allowed.
   - Built: S4 runs straight after S1, on S1's end state. That saves one
     reset and one M1 deploy. S5 runs last, on S3's recovered state.
   - So three scenarios do not start from a fresh M1 database: S4, S5,
     and S1, which runs on the database S0 has just built (that is its
     point). Fix (b)4 corrects the README sentence that names only two.

### (b) Fixes for the review's findings

Files and issues to touch, all of them:

- `docs/demos/m2/index-migrations/README.md` — fixes 1, 2, 3 and 4.
- Issue #257 — one comment (fixes 1 and 2).
- Issue #258 — one comment (fix 3).
- `.claude/agent-memory/issue-planner/project_index_deploy_facts.md` and
  the matching line of `.claude/agent-memory/issue-planner/MEMORY.md` —
  fix 4.

Not touched: `transcript.txt`, `probe`, `docs/issues/m2/README.md` (no
new issue is filed, so no new box), anything under `Sources/`, `Tests/`
or `Plugins/`, and the bodies of #257 and #258 (comment, do not edit).

What was and was not run, so the wording below stays honest:

- **Run** (in the transcript): `up -d --wait` once, in S2b, where the
  container exits within a second of starting.
- **Not run:** `--wait` in S3, `--wait` against a prepare that fails
  slowly, attached `docker compose up`, and any recovery for S2c.
- **Read, not run:** the `app` service has no healthcheck in the template
  or in prose-swift's `compose.yaml` (only `mongo` has one).
  `IndexPlan.diff` plans a create, not a conflict, for a declared index
  whose name is not live.
- **The reviewer's understanding, not probed by anyone:** without a
  healthcheck, `--wait` accepts a container that is merely running when
  compose polls.

Keep those four labels in what you write. Do not turn an inference into a
finding.

#### 1. `--wait` was shown for the instant-conflict case only

**README, S2b.** Replace the "With `--wait`" bullet with:

```
- **With `--wait`:** in this case `docker compose up -d --wait` does
  notice. It prints `container …-app-1 exited (1)` and exits 1. The
  restarted container's log holds just the conflict line and its summary,
  because the creates were already done.
  - **This was shown for the instant failure only.** The conflict ends
    the container in under a second. `--wait` was not run in S3, nor
    against a prepare that fails slowly.
  - **It is not a reliable check as the app is deployed today.** The
    `app` service has no healthcheck, so `--wait` (as we understand
    compose; not probed) accepts a container that is running when it
    looks. A unique index build that takes seconds to fail on a large
    collection may pass `--wait` and exit afterwards. Making `--wait`
    reliable needs a healthcheck on `/up` for `app` (#257).
```

**README, "The issue's questions".** Leave as is; it does not mention
`--wait`.

**Issue #257.** Point 1 of the comment below.

#### 2. The silent case is detached `up -d`

**README, "Surprises", the #257 bullet.** Add after its last sentence
(before "(S2b, S2c, S3)"):

```
  The silent command is the detached `docker compose up -d`, which is
  what the probe ran. The generated README documents the attached
  `docker compose up`. That form was not recorded; attached, the
  `conflict` and `error` lines would print in the operator's terminal.
```

Also change the sentence that opens "Surprises" so that it does not claim
more than was run. Replace "Each is an outcome an operator following the
generated README could not have predicted, or one that contradicts
`docs/cli/db-prepare-output.md`." with "Each is an outcome the generated
README and `docs/cli/db-prepare-output.md` do not prepare an operator
for, or one that contradicts them."

**Issue #257.** Post one comment with `gh issue comment 257 --body-file
<file>`:

```
Two corrections from the review of PR #259 (`docs/reviews/issue-214-pr-259.md`). Whoever picks this up should read them before choosing a fix.

**1. `up -d --wait` was shown for one case only. Do not document `--wait` alone.**
- The probe ran `--wait` once, in S2b, where the option conflict ends the container in under a second. It was not run for S3, or for any prepare that fails slowly.
- The `app` service has no healthcheck (template and prose-swift `compose.yaml`; only `mongo` has one). As we understand compose (not probed), `--wait` then accepts a container that is merely running when it polls. A unique index build that fails after some seconds on a large collection may pass `--wait` and then exit.
- So "perhaps `docker compose up -d --wait` as the documented deploy command" in the body is incomplete. Making `--wait` reliable needs a healthcheck on `/up` for `app`, and a fix should probe the slow-failure case before relying on it.

**2. The silent case is the detached form, `docker compose up -d`.**
- That is the command the probe ran, and the one any real deploy uses.
- The generated README's Deploy section documents the attached `docker compose up`. The probe did not record that form. Attached, the `conflict` / `error` lines would print in the operator's terminal.
- The body's "An operator following the generated README cannot predict any of this" should be read with that in mind. The gap stands: the README says nothing about a failed prepare stopping the container, how to see it after a detached deploy, or how to recover through `compose run`. A fix should address the detached command by name.
```

#### 3. S2c: "fixed by hand" is an inference, and rollback is an unprobed way out

**README, S2c.** Replace the "The next deploy" bullet with:

```
- **The next deploy:** the container exits 1 again, now on an `error` line
  rather than a conflict.
- **No recovery was recorded for S2c.** The probe stops at that second
  failed deploy. Two ways out follow from reading the code; neither was
  run:
  - **Fix the data by hand**, then deploy again. Here that means giving
    the two identities a `handle`, or removing them. Plain `db prepare`
    should then create the index.
  - **Roll back: redeploy the previous image.** It declares
    `handle_1` as unique sparse. No live index of that name is left, so
    `IndexPlan.diff` plans a create, not a conflict, and plain `db
    prepare` should recreate the old index with no flag. This is likely
    the operator's fastest way out. It restores enforcement only if no
    duplicate `handle` was written while the collection had no index. The
    previous image would also report `users.email_1` and
    `sessions.token_1` as `undeclared` and keep them.
```

Leave the closing line ("**As predicted, and a surprise:** filed as
#258.") as it is.

**README, "Surprises", the #258 bullet.** No change. It makes no claim
about recovery.

**Issue #258.** Post one comment with `gh issue comment 258 --body-file
<file>`:

```
A correction from the review of PR #259 (`docs/reviews/issue-214-pr-259.md`).

The body says every later start fails "until the data is fixed by hand. Nothing restores the old index." Both sentences are inferences. The probe recorded no recovery for S2c; it stops at the second failed deploy.

There is a second way out, **not probed**: roll back.
- Redeploy the previous image, the one that declares `handle_1` as unique sparse.
- No live index named `handle_1` remains, so `IndexPlan.diff` plans a create rather than a conflict. Plain `db prepare`, with no flag, should recreate the old index at container start.
- This is probably the operator's fastest recovery. It restores enforcement only if no duplicate was written while the collection had no index.

For whoever picks this up:
- Probe the rollback path (a real-Mongo case, or a re-run of the #214 probe with one more step) before documenting it.
- If it holds, the documentation fix in "Possible directions" should name it beside the manual data fix.
- "Nothing restores the old index" should read "nothing restores it automatically".
```

#### 4. Nits

**Planner memory.** In
`.claude/agent-memory/issue-planner/project_index_deploy_facts.md`:

- Frontmatter `description`: "M3 cache store is the named need" becomes
  "the M4 cache store, epic #21, is the named need".
- Body, the `Index` bullet: "the named need is M3's cache store (epic #20,
  PRD §4.5, ADR 0003)" becomes "the named need is the cache store's
  'TTL-indexed collection' item on epic #21 (M4; PRD §4.5, ADR 0003).
  #214's plan said epic #20 and M3; that was wrong."
- Body, "Cross-repo": "Pairing not build-verified." becomes "The pairing
  `6945fce` + `d3bd1d0` builds unchanged (#214's probe, PR #259). The
  cold build was an earlier, unrecorded run; the recorded transcript
  shows layer-cache hits only."
- Body, the first "Probed" bullet: replace "So a failed entrypoint `db
  prepare` is invisible to the deploy command the generated README gives."
  with "So a failed entrypoint `db prepare` is invisible to a detached
  `up -d`. The generated README documents attached `docker compose up`,
  which #214 did not record. `--wait` was shown only for an instant exit;
  with no `app` healthcheck a slow failure may pass it (understood, not
  probed)."
- "How to apply": "the M3 TTL/cache design" becomes "the M4 TTL/cache
  design (epic #21)".
- First line: "Planned #214 on 2026-12-07" gains "; corrected after the
  PR #259 review".

In `.claude/agent-memory/issue-planner/MEMORY.md`, the "Index deploy
facts" line: "no TTL in Index (M3 need)" becomes "no TTL in Index (M4
need, epic #21)". The memory directory is versioned on purpose; stage
both files by explicit path.

**README, the scenario-order sentence.** Replace "S4 runs on S1's end
state, as the plan allows. Every scenario except S1 and S4 starts from a
fresh M1 database (`reset`)." with:

```
S0, S2a, S2b, S2c and S3 each start from a fresh M1 database (`reset`).
The other three run on earlier state: S1 on the database S0 has just
built, S4 on S1's end state, and S5 on S3's state after its recovery.
```

**README, how the transcript was captured and what a re-run needs.**
Replace the second paragraph of the introduction ("Re-run it with …
script's header).") with:

```
The transcript is the probe's standard output from one run, saved to the
file and not edited since. The probe folds each command's error output
into it, and Docker build logs are not part of it. The exact command
line of the recorded run was not kept; `probe > transcript.txt 2>&1`
captures the same thing.

Re-run it with `docs/demos/m2/index-migrations/probe`. It needs:

- Docker, and about twenty minutes cold.
- Read access to the prose-swift GitHub repository, which is private.
  The probe clones `git@github.com:nwwatson/prose-swift.git` over SSH by
  default. `PROSE_REPO` can name another URL or a local clone that holds
  both commits.

It never builds inside a checkout (see the script's header).
```

The statements about the script (stderr folded in by `step`, build logs
written to scratch files, the `PROSE_REPO` knob, the SSH default) were
read in `probe`. If the builder knows the exact capture command, write
it in place of "was not kept"; otherwise leave the sentence as given. Do
not guess one.

**README, the blank lines.** Add a short section after "Scenarios"'s
last scenario (after S5, before "The issue's questions"):

```
### Reading the transcript: blank lines

Most blank lines separate sections; the script prints them. Five do not
come from the script. Their causes below are inferred from where they
appear, not probed.

- **Lines 169, 193 and 355**, the first line of the log after each
  `compose restart app`. The log window (`--since`) opens before the
  restart, so it also holds the last output of the server being stopped,
  which is an empty line. A deploy that recreates the container, or that
  restarts one that had already exited, shows no such line.
- **Lines 535 and 703**, after each `compose run` that exits 1. The same
  failing `db prepare` at container start leaves no blank line in
  `compose logs` (S2b), and a `compose run` that exits 0 prints none. So
  the line most likely comes from `docker compose run` reporting the
  non-zero exit, not from `App`.

None of them is part of `db prepare`'s output.
```

Check the five line numbers against `transcript.txt` before committing
(`grep -n '^$' docs/demos/m2/index-migrations/transcript.txt`); planning
found blank lines at 41, 110, 169, 176, 193, 224, 355, 392, 535, 588,
703, 744, 892 and 918, of which all but those five are the script's own
`echo`.

**`transcript.txt` is not edited.** Not for the blank lines, and not for
anything else in this amendment.

### Order of operations for the amendment

1. Confirm the artifacts are untouched as a starting point: `git diff
   --quiet 712054c -- docs/demos/m2/index-migrations/transcript.txt
   docs/demos/m2/index-migrations/probe` exits 0.
2. Edit `docs/demos/m2/index-migrations/README.md`: the introduction
   (4), the scenario-order sentence (4), S2b (1), S2c (3), the blank-line
   section (4), and the two "Surprises" changes (2).
3. Check each new README sentence against the transcript by line. The
   README's own rule holds: where the two disagree, the transcript is
   right.
4. Edit the two memory files (4).
5. Post the #257 comment and the #258 comment. Read each back with `gh
   issue view <n> --comments`.
6. Run step 1's command again; it must still exit 0. `git status --short`
   must list only the README, the two memory files and this plan.
7. Run `bin/check` and state the result in the PR body, with a line that
   the review fixes are documentation and issue comments only and name
   the two comments by URL.

### Test strategy for the amendment

No test changes. Nothing executable changes, so there is nothing new to
pin; `bin/check` is the gate and proves only that the tree still passes.
The proof for each fix is a reading: the README against the transcript,
and each comment against the review.

### Non-goals for the amendment

- No `app` healthcheck in the template or in prose-swift. That is #257's
  fix.
- No probe of slow-failure `--wait`, attached `docker compose up`, or
  the S2c rollback. Each is named as unprobed and left to #257 or #258.
- No change to `--force`, the report lines, or `db-prepare-output.md`.
  That is #258 and #257.
- No new issue. The stop-then-start outage stays recorded on epic #22,
  as the review accepted.
- No edit to the earlier sections of this plan, to the #212 comment, or
  to the epic #21 and #22 notes.

### Risk

- **Overclaiming in the other direction.** The rollback path and the
  causes of the blank lines are inferences. If the implementer cannot
  confirm a sentence from the transcript or the code, it keeps its "not
  probed" or "inferred" label.
