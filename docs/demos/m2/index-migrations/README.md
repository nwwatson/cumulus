# Index migrations in anger (#214, M2)

What happens when the M2 image of prose-swift is deployed over a database
the M1 image created and seeded, and its entrypoint runs `./App db
prepare`? The question comes from epic #19's "Index migrations exercised
in anger" item. The answer below comes from one real run of
[`probe`](probe). Its output, unedited, is [`transcript.txt`](transcript.txt).
Where this file and the transcript disagree, the transcript is right.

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

## Baseline and versions

| | prose-swift | cumulus |
|---|---|---|
| M1 image (`cumulus-214-m1`) | `6945fce` (2026-11-30, last commit before `g auth`) | `d3bd1d0` (2026-11-30, merge of #197) |
| M2 images (`cumulus-214-m2`, `-keys`, `-options`) | `6680dc7` (2026-12-07, master) | `28a2427` (2026-12-07, this branch: `e63858f` plus the plan) |

- **The baseline is real, not constructed.** The M1 pairing built
  unchanged, so none of the plan's fallbacks (cumulus `720ce3e`, or an M1
  database built from the M2 image) were needed.
- **The M1 demo's own database no longer exists.** `bin/demo-m1` ends with
  `down -v`, so each scenario rebuilds it: the M1 image under prose-swift's
  M1 `compose.yaml`, then `App db seed --allow-production`, as the M1 demo
  does. That gives the same seed counts (`seeded: posts 14, categories 4,
  tags 9, identities 4, pages 2, site_settings 1`) and the same ten indexes.
- **M2 deploys switch to the M2 `compose.yaml` on the same project.** The
  `mongo-data` volume carries over, as it would in a real deploy.
- **Build times.** The recorded run's builds were Docker layer-cache hits
  (0–2 s each). An earlier run of the same script on the same day built
  cold: 199 s, 202 s, 194 s and 344 s.
- **Isolation.** The probe uses its own compose project
  (`cumulus-214-probe-<pid>`), database (`cumulus_214_probe`) and app port
  (8214). Mongo publishes no port.

`cumulus-214-m2-keys` and `cumulus-214-m2-options` are the M2 tree with one
declaration edited in the scratch copy (the `diff -u` of each is at the top
of the transcript):

- **`-keys`:** in `Post`, `Index(\.categoryID)` becomes
  `Index(\.categoryID, \.publishedAt)`, and `Index(\.status, \.updatedAt)`
  is added.
- **`-options`:** in `Identity`, `Index(\.handle, unique: true, sparse:
  true)` becomes `Index(\.handle, unique: true)`.

## Scenarios

The scenarios ran in the order S0, S1, S4, S2a, S2b, S2c, S3, S5.
S0, S2a, S2b, S2c and S3 each start from a fresh M1 database (`reset`).
The other three run on earlier state: S1 on the database S0 has just
built, S4 on S1's end state, and S5 on S3's state after its recovery.

### S0 — the M1 baseline

The M1 entrypoint prints ten `create` lines and `created 10 indexes`. The
live set is: `posts` slug (unique), status+publishedAt, categoryID,
authorID, text; `categories`, `tags` and `pages` slug (unique); `pages`
status+publishedAt; and `identities.handle_1` unique sparse. There is no
`users` or `sessions` collection.

### S1 — new indexes (the stock M2 image)

**Operator:** `docker compose up -d` with the M2 image. Compose recreates
the app container.

```
create     users.email_1  { email: 1 } unique
create     sessions.token_1  { token: 1 } unique
created 2 indexes
[ NOTICE ] Server started on http://0.0.0.0:8080
```

- **Container:** running; `/up` answers 200.
- **On the next start** (`compose restart app`) the entrypoint prints
  `nothing to do`, and `db prepare --check` prints `nothing to do` with exit
  status 0.

**As predicted.** This is the positive control.

### S2a — a changed index: new keys

**Operator:** deploy `cumulus-214-m2-keys`.

```
create     posts.categoryID_1_publishedAt_1  { categoryID: 1, publishedAt: 1 }
create     posts.status_1_updatedAt_1  { status: 1, updatedAt: 1 }
undeclared posts.categoryID_1  { categoryID: 1 } (kept; --prune drops it)
create     users.email_1  { email: 1 } unique
create     sessions.token_1  { token: 1 } unique
created 4 indexes
```

- **Container:** running, exit status 0, `/up` 200. Index names come from
  the keys, so a key change is a create plus a kept undeclared index, never
  a conflict.
- **On every start:** the `undeclared` line repeats, followed by `nothing
  to do`.
- **Cleanup:** once the old version is drained, the operator runs `docker
  compose run --rm app ./App db prepare --prune`. It prints `drop
  posts.categoryID_1  { categoryID: 1 }` and `dropped 1 index`, with exit
  status 0.

**As predicted.**

### S2b — a changed index: new options (a conflict)

**Operator:** deploy `cumulus-214-m2-options`.

```
conflict   identities.handle_1  declared { handle: 1 } unique, live { handle: 1 } unique sparse
create     users.email_1  { email: 1 } unique
create     sessions.token_1  { token: 1 } unique
1 conflict; rerun with --force to drop and recreate (data-affecting)
created 2 indexes
```

- **Container:** exits with status 1 before `serve` starts. The two auth
  indexes **were** created in the same run.
- **The deploy command:** `docker compose up -d` exits **0**.
  `docker compose ps` lists only `mongo`; only `ps -a` shows `app  exited
  Exited (1)`. `/up` has no answer.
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
- **Recovery** goes through `docker compose run --rm app`. The entrypoint
  prepares only for `./App serve`, so the one-off runs once:
  - `--check` prints the same conflict and exits 1.
  - `--force` prints `drop identities.handle_1 { handle: 1 } unique
    sparse`, `create identities.handle_1 { handle: 1 } unique`, `dropped 1
    index`, `created 1 index`, and exits 0.
  - Then `docker compose up -d` again: the entrypoint prints `nothing to
    do`, and `/up` answers 200.

**As predicted**, except for order. The plan expected the creates to
print before the conflict. The report prints per collection in
registration order (`Identity` before `User`/`Session`), and the conflict
summary before `created 2 indexes`.

### S2c — `--force` when the server refuses the rebuild

**Operator:** as S2b, up to the exited container. Then two identities
without a `handle` are inserted, which the live *sparse* index allows. The
operator follows the conflict line's advice:

```
$ docker compose run --rm app ./App db prepare --force
drop       identities.handle_1  { handle: 1 } unique sparse
error      identities.handle_1  Index build failed: …: Collection cumulus_214_probe.identities ( … ) :: caused by :: E11000 duplicate key error collection: cumulus_214_probe.identities index: handle_1 dup key: { handle: null } (DuplicateKey, code 11000)
stopped at the error; created before it: nothing
dropped 1 index
```

- **Result:** exit status 1. `identities` now has **only `_id_`**. The old
  index is gone and the new one was refused, so `handle` uniqueness is not
  enforced at all.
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

**As predicted, and a surprise:** filed as #258.

### S3 — a unique index over duplicate data

**Operator:** two `users` documents with `email: "dup@example.com"` are
inserted into the M1 database, then the stock M2 image is deployed.

```
error      users.email_1  Index build failed: …: Collection cumulus_214_probe.users ( … ) :: caused by :: E11000 duplicate key error collection: cumulus_214_probe.users index: email_1 dup key: { email: "dup@example.com" } (DuplicateKey, code 11000)
stopped at the error; created before it: nothing
```

- **Container:** exits 1. `up -d` exits 0, and `ps` hides the app, as in
  S2b. `/up` has no answer.
- **The run stops at the error.** `sessions.token_1` is **not** created:
  `Session` is registered after `User`, and no `sessions` collection exists
  afterwards.
- **Recovery:** delete one duplicate with `mongosh`, then `docker compose
  up -d` again. Both creates are made, `created 2 indexes` prints, and
  `/up` answers 200.

**As predicted.** The server's message starts with `Index build failed:
<uuid>: Collection … :: caused by ::` before `E11000`.

### S4 — a hand-made TTL index on `sessions.expiresAt`

On S1's state, the operator runs `db.sessions.createIndex({ expiresAt: 1 },
{ expireAfterSeconds: 0 })` with `mongosh`, then `compose restart app`.

```
undeclared sessions.expiresAt_1  { expiresAt: 1 } with expireAfterSeconds (kept; --prune drops it)
nothing to do
```

- **Container:** running, exit status 0. `--check` prints the same two
  lines and exits 0. Plain `db prepare` keeps the index.

**As predicted.** The probe does not wait for Mongo's TTL monitor.

### S5 — closing state

On the last healthy deployment (S3 after recovery), `db prepare --check`
prints `nothing to do` and exits 0. The live set is the M1 set plus
`users.email_1` and `sessions.token_1`.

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

## The issue's questions

- **Does a conflict fail the container start?** Yes. The entrypoint is
  `set -e`, so `db prepare` exits 1 and the container exits 1 before
  `serve` starts. The conflict line names both definitions and the flag.
  But a detached `docker compose up -d` reports success, and `docker
  compose ps` does not list the exited container (#257).
- **Does a unique index over duplicate data fail loudly?** Yes, in the
  container log. The `error` line carries the server's E11000 message with
  the duplicated value, and the run stops: indexes registered after it are
  not created. The deploy command itself is as quiet as for a conflict
  (#257).
- **Session expiry:** lazy deletion only (below).

## Surprises

Each is an outcome the generated README and `docs/cli/db-prepare-output.md`
do not prepare an operator for, or one that contradicts them.

- **#257:** a failed prepare at container start is silent to `docker
  compose up -d`, which exits 0. `ps` hides the exited app, and the
  generated README's Deploy section says nothing about a failed prepare,
  how to see it, or how to run `--check`/`--force` through `compose run`.
  `db-prepare-output.md`'s "Container start (#119)" section is also stale.
  The silent command is the detached `docker compose up -d`, which is
  what the probe ran. The generated README documents the attached
  `docker compose up`. That form was not recorded; attached, the
  `conflict` and `error` lines would print in the operator's terminal.
  (S2b, S2c, S3)
- **#258:** `db prepare --force` drops before it creates. When the server
  refuses the rebuild, the collection is left with no index, and nothing
  says so beyond the earlier `drop` line. (S2c)

Recorded, not filed:

- **On the single-host compose deploy, the old container is stopped before
  the new image prepares.** Compose prints `app-1 Recreate`, then
  `Recreated`, then `Started`. So a conflict or duplicate is an outage, not
  a refused deploy. This is inherent to stop-then-start; it is noted on
  epic #22's "Kamal-style deploy polish" item.
- **The `error` line prints the duplicated value** (an email address in S3)
  into the container log. This is the server's own message, and the
  operator needs the value to find the duplicate, and whoever reads the
  app's log can already reach the database. Not judged an exposure.
- **The designed outcomes:** the repeating `undeclared` line (S2a, S4), and
  creates made in the same run as a conflict (S2b).

## Session expiry: lazy deletion only

**Decision (approved at #214's plan gate): lazy deletion, as Prose does.**
No TTL index in M2, no `expireAfterSeconds` support in `Index`, no TTL gap
filed against M2. It is recorded on #212:
https://github.com/nwwatson/cumulus/issues/212#issuecomment-7497200879

1. **Prose has no TTL and no sweeper.** An expired session is destroyed
   when its cookie comes back (`concerns/authentication.rb:29-31`). The
   generated `Session.resume` already ports that (ADR 0029).
2. **`Index` cannot express `expireAfterSeconds`.** Adding it is new
   app-developer API with no accepted ADR (`needs-adr`, `/design-api`).
3. **No M2 Prose need pulls it.** The rows left behind are one per sign-in
   by a handful of admins.
4. **The named consumer of TTL is the cache store**, "Cache store:
   TTL-indexed collection" (PRD §4.5, ADR 0003). That item is on epic #21
   (M4). `Session` can adopt TTL once it is designed there.
5. **The stopgap works.** An operator can make the TTL index by hand, and
   plain `db prepare` keeps it (S4). Two caveats:
   - `--prune` drops it.
   - A later declared `Index(\.expiresAt)` takes the same name and
     conflicts with it.
