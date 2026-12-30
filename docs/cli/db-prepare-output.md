# `db prepare` output contract

`App db prepare` runs the pending migrations and then creates indexes. The
[Migrations](#migrations) section has the lines of the first part, which `App db
migrate` prints too; the rest of this file is about the second.

`App db prepare` (and `cumulus db prepare`, which builds the app and runs
it) prints one line per index it creates, drops, or notices, then a summary,
to **stdout**, and exits with a status a deploy gate can read (#106, ADR
0013 §8). The lines are computed by `IndexReport.lines(check:)` and the
status by `IndexReport.exitStatus(check:)` in
`Sources/CumulusData/IndexPreparer.swift`, both without I/O; the wording is
pinned by `Tests/CumulusDataTests/IndexPlanTests.swift` ("report lines and
exit status") and against a real server by `IndexIntegrationTests` and
`TextSearchIntegrationTests`. Change the pins first.

The registered collections are the app's (`app.cumulus.models`) plus the
ones the framework owns: `cumulus_jobs`, with its sparse `availableAt_1`
index, once `app.cumulus.queue.jobs` is set (ADR 0040 §3). The app does not
list framework models and `app.cumulus.models` never contains them. Their
lines read like any other collection's:

```
create     cumulus_jobs.availableAt_1  { availableAt: 1 } sparse
```

The usual rules apply to them: an index added to `cumulus_jobs` by hand is
reported `undeclared` and dropped by `--prune`.

`cumulus db prepare` forwards exactly the flags it was given and exits
with the app's status; the `swift build` it runs first writes to the same
stream, so a reader must not assume the lines below are the only ones.

## Migrations

`app.cumulus.migrations` (#703, ADR 0119). `db prepare` runs what is pending
before it reads an index, unless two models' declarations conflict: then nothing
is written, and no migration runs. An app with nothing pending gets none of
these lines from `db prepare`. The lines are written as they happen by
`MigrationRunner` (`Sources/CumulusData/MigrationRunner.swift`) and pinned by
`Tests/CumulusDataTests/MigrationTests.swift`.

| Line | When |
| --- | --- |
| `migrating  AddSlugs` | A migration starts. |
| `migrated   AddSlugs (0.4 s)` | It finished and was recorded. |
| `waiting    AddSlugs is running in another process` | Another runner holds it. Printed once; the command goes on when it has finished, or runs it when that runner's claim has run out (60 seconds without a renewal). |
| `lost       AddSlugs was taken over by another process` | This runner could not renew its claim, so it cancelled the migration. It then waits, as above. |
| `ran 2 migrations` / `another process ran them` | All have finished. The second line when this run had none left to do. |
| `error      AddSlugs  <error>`, then `stopped at the error; what AddSlugs wrote before it stays, and the next run starts AddSlugs again` | It threw. No later migration runs, no index is touched, exit 1. |
| `would migrate AddSlugs`, then `--check: 1 migration pending` | `--check`, one line for each. Nothing is written, exit 1. |
| `no migrations registered in app.cumulus.migrations` | `db migrate` only. Exit 0. |
| `nothing to do` | `db migrate` only: every one has finished. Exit 0. `db prepare` prints its own `nothing to do` only when no migration was pending either. |

`db migrate` takes `--check` and touches no index.

## The warning at development start

One line names the missing indexes, below, and one the pending migrations:

```
[ WARNING ] 1 migration pending (AddSlugs); run `cumulus db prepare`
```

`App serve` in the development environment runs the `--check` comparison
once and logs one warning when plain `db prepare` would create something
(#663):

```
[ WARNING ] 2 declared indexes are missing from the database (users.email_1, posts.slug_1); run `cumulus db prepare`
```

A conflict or an undeclared index does not count, because plain `db prepare`
leaves both alone. Other environments and other commands are not checked, and
a check that fails never stops the server. Pinned by
`MissingIndexesBootTests`.

## Flags

| Flag | Effect |
| --- | --- |
| *(none)* | Run the pending migrations, then create every declared index the database lacks. Never drops an index. |
| `--check` | Plan and report only; write nothing (not even the collection). |
| `--prune` | Also drop live indexes no registered model declares. Run it by hand, only after every instance of the previous app version is fully drained — a running old version may still be using the index. |
| `--force` | Resolve each conflict by replacing the live index with the declared one (see [How `--force` replaces an index](#how---force-replaces-an-index)). **Data-affecting**: queries can lose the index during the swap. A declared index that is neither sparse nor text is first built under a temporary name, so a rebuild the data refuses stops before any conflicting index is dropped, and a unique one is enforced throughout the swap; a sparse or text index is dropped first and is not enforced between its drop and its create. Does not resolve a declaration conflict. |

Both generated startup paths (`bin/setup` and the container entrypoint,
#119) run plain `db prepare` only, so two app versions can share a database
during a deploy, as far as the migrations allow it. `NewCommandTests` "generated files never pass --prune or
--force" scans every generated file for both flags, except the README's
"When `db prepare` fails at start" section, which names `--force` for an
operator to run by hand.

## How `--force` replaces an index

Mongo cannot rename an index, and a create refused by the data — a unique
index over duplicate values (`E11000`), a compound index over two array
fields (code 171), a text index over a document whose language field holds
an unknown language (code 17262) — is only known when the server builds
it. So for each conflict, per collection, `--force` runs:

1. Drops the indexes that are not part of a conflict (`--prune`'s drops and
   leftover proof indexes, below), then creates the declared indexes that
   are not part of a conflict.
2. Builds a **proof** of every conflicting declared index that is neither
   sparse nor text: its keys and `unique`, under the name
   `cumulus_prepare_<declared name>`, with `partialFilterExpression: { _id:
   { $exists: true } }`. The filter matches every document, so the build
   accepts or refuses exactly what the declared index would; it also makes
   the proof a different index to the server, so it can stand beside both
   the live and the declared index. Every proof is built before any
   conflicting index is dropped: if one is refused, the run stops with an
   `error` line naming the declared index (the message names the proof) and
   no conflicting index has been dropped (step 1's drops — `--prune`'s and
   leftover proofs — have already happened and are listed in the stop
   line).
3. For each conflict — in declaration order, except that when two
   declarations share one live index, the one that takes the live index's
   name is created last, so that if the other is refused the dropped index
   can go back under its own name — drops the live index (once, when two
   declarations share it), and also drops any other conflicting live index
   that holds the declared keys under another name (see below), then
   creates the declared one beside the proof, then drops the proof. While a
   unique proof stands, it enforces the declared uniqueness — from before
   the drop to after the create (probed; a test cannot write between two
   steps of one run).
4. If anything in step 3 is refused, every dropped index whose replacement
   is not finished — whose declared index has not been created yet — is
   recreated from the document `listIndexes` gave for it, every option and
   value included, in drop order, with one `restore` line each. An index
   whose replacement was created stays dropped: it was replaced. If the
   server refuses a put-back too, a `lost` line says so and the collection
   is left without that index; the next one is still tried. That happens in
   two cases: (a) another declared index over the same keys was created
   earlier in the run, so the keys are still covered by it (code 85) —
   after a swap (below), the covering index is the declared one just
   created; (b) a write between the drop and the refused create of a
   sparse or text index made the put-back fail as well, so nothing covers
   the keys.

**Indexes named after each other's keys.** With live `a_1 { b: 1 }` and
`b_1 { a: 1 }` and declared `Index(\.a)` and `Index(\.b)`, the create of
`a_1 { a: 1 }` is refused (code 85) while `b_1 { a: 1 }` stands, and the
create of `b_1 { b: 1 }` while `a_1 { b: 1 }` stands. A cycle of three —
live `a_1 { b: 1 }`, `b_1 { c: 1 }`, `c_1 { a: 1 }` — and a chain in any
declaration order are the same shape. So step 3 drops such a blocking
index together with the live index, before the first create that it would
refuse; every blocker is an index the run drops anyway. More than one index
can therefore be down at a refusal, and step 4 puts back each one whose
replacement is not finished. A run killed between those drops and the
creates leaves more than one old index gone (proofs of proved declarations
still stand); the next plain `db prepare` creates the declared indexes. A
`--force` run before #269 stopped on this shape with code 85 and a `restore`
line, on every rerun.

A **sparse** declaration is not proved: the server refuses `sparse` with a
`partialFilterExpression` (code 67), and imitating sparse with an `$exists`
filter is stricter than sparse for a dotted path through an array of
subdocuments, so it could refuse a rebuild the declared index allows. A
**text** declaration is not proved: a collection holds one text index, and a
second is refused whatever its name or filter (code 67). Both are dropped
first and rely on the restore in step 4; a sparse or text index is not
enforced between its drop and its create. A duplicate written in that
window, when the replaced index is unique, makes both the create and the
put-back fail: this is the realistic way to a `lost` line. Run `--force` on
such an index with writers stopped.

A proved rebuild costs two index builds and one extra index slot per
conflict while it runs (a collection holds 64; at the limit the proof is
refused and no conflicting index is dropped). Proof builds and drops print no line of
their own. `--check --force` prints the `would drop`/`would create` lines of
the swap and cannot foresee a refusal: only the server's build decides.

A run killed midway can leave a `cumulus_prepare_…` index, which keeps
enforcing the declared constraint. The next run lists it as `undeclared`,
never treats it as the live side of a conflict, and drops it under
`--force` or `--prune`; a plain `db prepare` still creates the declared
index beside it. A run killed, or a connection lost, between the drop and
the create of a sparse or text replacement leaves neither index; the next
plain `db prepare` creates the declared one if the data allows, and the old
one must be recreated by hand otherwise. (A proved replacement killed at
the same point still has its proof, which enforces a unique declaration.)

The coexistence rules above (which index shapes the server accepts beside
one another) were probed against MongoDB 8.2.6, which is what the `mongo:8`
image was on 2026-12-08, and on no older server. The sequences for
indexes named after each other's keys (#269) were probed against MongoDB
8.3.17, which is what `mongo:8` resolved to locally on 2026-12-08. The generated
`compose.yaml` and the CI workflow pin that floating tag; the repo's own
`docker-compose.yml` runs `mongodb-atlas-local:8.0`, which was not probed.
A server that refused a proof for some other reason would stop `--force`
with an `error` line and no conflicting index dropped.

## Per-index lines

The verb is padded to eleven columns (`would create`/`would drop` to
fourteen), then `<collection>.<index>`, two spaces, the detail.

| Line | When |
| --- | --- |
| `create     posts.slug_1  { slug: 1 } unique` | An index was created. |
| `drop       posts.legacy_1  { legacy: 1 }` | An index was dropped (`--prune` or `--force`). |
| `would create  posts.slug_1  { slug: 1 } unique` | `--check`: an index would be created. |
| `would create  posts.title_text_body_text  text { body: 1, title: 10 } in english` | `--check`: a text index would be created (ADR 0016). |
| `would drop    posts.legacy_1  { legacy: 1 }` | `--check` with `--prune`/`--force`: an index would be dropped. |
| `conflict   posts.slug_1  declared { slug: 1 } unique, live { slug: 1 }` | The live index of that name differs in keys, key order, `unique` or `sparse`, **or carries an option a declaration cannot express** (`partialFilterExpression`, `expireAfterSeconds`, `collation`, `hidden`, geo settings) — named after `with` in the live definition, e.g. `live { slug: 1 } unique with partialFilterExpression`. `--force` drops it and creates the plain declared index — the TTL/partial semantics are lost; that is the point of the conflict. When the live index has the same keys under another name, its name precedes its definition (`live by_slug { slug: 1 }`). A text index conflicts when its weights, `default_language` or `language_override` differ. |
| `conflict   posts.title_text_body_text  declared text { body: 1, title: 10 } in english, live body_text text { body: 1 } in english` | A live text index under another name. Mongo holds one text index per collection and refuses a second whatever its name (code 85), so this is the same-keys-other-name conflict; `--force` drops the live one and creates the declared one. A live *compound* text index (`{ a: 1, _fts: "text", _ftsx: 1 }`, either key order) under another name is the same conflict — the server refuses the create with code 67 — and prints its keys: `live a_1_body_text { a: 1, _fts: text, _ftsx: 1 } text { body: 1 } in english`. `--prune` does not drop it; `--force` does. |
| `conflict   posts.slug_1  declared { slug: 1 } by DupA, declared { slug: 1 } unique by DupB` | Two registered models on one collection declare the same index name with different options. Nothing is written to any collection; `--force` does not resolve it. |
| `conflict   posts.title_text_body_text  declared text { body: 1, title: 10 } in english by Post, declared body_text text { body: 1 } in english by Draft (a collection has one text index)` | Two text indexes declared on one collection — by one model or two sharing it (ADR 0016 §2). The second declaration's name precedes its definition when it differs from the first's. Nothing is written; no flag resolves it. |
| `undeclared posts.legacy_1  { legacy: 1 } (kept; --prune drops it)` | A live index no registered model declares. The `_id_` index is never reported. |
| `error      posts.slug_1  <server message> (DuplicateKey, code 11000)` | The server refused to create or drop that index — for a unique index, because duplicates exist. The run stops here. Under `--force` the message can name `cumulus_prepare_slug_1`: the server refused the proof build, and no conflicting index had been dropped. |
| `restore    posts.slug_1  { slug: 1 } with expireAfterSeconds` | `--force` dropped that live index, the server then refused a step of its unfinished replacement, and the index was put back exactly as it was listed (every option and its value). One line for each index put back, in drop order, after the `error` line. |
| `lost       posts.b_1  { a: 1 }; dropped, and the server refused to put it back: <server message> (IndexOptionsConflict, code 85)` | As `restore`, but the server refused to recreate that index too: the collection no longer has it. One line for each such index, among the `restore` lines in drop order. Either another declared index over the same keys was created earlier in the run, and the keys are still covered by it (this example, code 85), or a write between the drop and the refused create of a sparse or text index made the put-back fail as well, and nothing covers the keys. Recreate it by hand, or fix the data and rerun `--force`. |

A duplicate declaration — two models on one collection declaring the same
index with the same options — is created once and reported once.

A definition is the key document in declaration order (`{ status: 1,
publishedAt: 1 }`) followed by `unique` and/or `sparse` when set, and — for
a live index only — `with` and the names of any options a declaration
cannot express, sorted (`{ createdAt: 1 } with expireAfterSeconds`). A
text index prints its text form in place of the key document — `text`, its
fields' weights sorted by field (`text { bodyPlain: 1, subtitle: 5, title:
10 } in english`), the default language, and ` overridden by <field>` when
its `language_override` is not Mongo's default `language` — then `with` and
any options as above. A compound text index, whose listed keys are more than
`_fts`/`_ftsx`, prints its key document first, `_fts` spelled `text`, then
the text form (`{ a: 1, _fts: text, _ftsx: 1 } text { body: 1 } in
english`). `textIndexVersion` is ignored. Mongo
omits a `false` option it was not sent and lists one it was sent; both read
as `false`, so neither is a phantom conflict. A persisted `background`
(sent by older servers and apps) is ignored, as the server ignores it.

## Summary lines

| Line | When |
| --- | --- |
| `no models registered in app.cumulus.models` | No collection is registered: `app.cumulus.models` is empty and no framework collection is (`app.cumulus.queue.jobs` is not set). |
| `created N index(es)` / `dropped N index(es)` | Something was created/dropped. |
| `restored N index(es)` | After `dropped N index(es)`: dropped indexes were put back after a refused rebuild, one per `restore` line (`restored 1 index`, `restored 2 indexes`). |
| `--check: N change(s) pending` | `--check` and anything would be created or dropped. |
| `N conflict(s); rerun with --force to drop and recreate (data-affecting)` | Any conflict is unresolved. |
| `N declaration conflict(s); fix the models (no flag resolves it); nothing was written` | Any declaration conflict. Nothing was planned against the server. |
| `stopped at the error; dropped before it: posts.legacy_1, …; created before it: posts.a_1, …` (each list `nothing` when empty) | After an `error` line (and any `restore`/`lost` line). Every drop and create the run made before the error, across all collections; they stay — Mongo has no transaction for index builds. Each dropped index that was put back is followed by ` (restored)`: `dropped before it: posts.slug_1 (restored)`, or after a swap `dropped before it: posts.a_1 (restored), posts.b_1 (restored)`. |
| `nothing to do` | No collection has anything to create, drop, or resolve. Kept undeclared indexes do not count as a change. |

## Exit status

| Status | When |
| --- | --- |
| `0` | Every declared index is in place (or was just created). Kept undeclared indexes do not change this. |
| `1` | A declaration conflict, a server error, an unresolved conflict, or — under `--check` — any pending create or drop. Also: no database connection, or the connection failed mid-run (printed as `error: …`). |

The command calls `exit(1)` itself rather than throwing: an error escaping
the generated `Entrypoint.main` traps (`Fatal error: Error raised at top
level`, exit 133 on macOS / 132 on Linux), which no gate can read.

## Container start

`bin/docker-entrypoint` (#119) is `set -e`. When argv is exactly
`./App serve …` it runs plain `./App db prepare`, then `exec "$@"`; any other
command (`docker compose run --rm app ./App routes`) skips it. A prepare that
exits 1 therefore ends the container, with status 1, before the server
starts. The generated README's "When `db prepare` fails at start" section
tells the operator the following.

- `docker compose up -d` exits 0 whether or not prepare failed;
  `docker compose ps` lists only `mongo`; `ps -a` shows `app  Exited (1)`;
  `GET /up` gets no answer; `docker compose logs app` holds the `conflict` or
  `error` lines. Evidence: `docs/demos/m2/index-migrations/transcript.txt`,
  S2b (option conflict) and S3 (duplicate emails). Indexes created before the
  failure stay (S2b: `created 2 indexes`).
- `docker compose up -d --wait` exits 1 (`container ... exited (1)`) when
  prepare fails, however long prepare ran first (#275): the generated compose
  file gives `app` a healthcheck, `bin/docker-healthcheck`, which asks
  `GET /up`, so `--wait` returns 0 only once `/up` answers 200. A prepare
  that outlasts the healthcheck's `start_period` (10 minutes) makes `--wait`
  exit 1 with `is unhealthy` while the container carries on; the README says
  how to raise it. Evidence: `docs/demos/m2/compose-wait-healthcheck/`.
- Attached `docker compose up` prints prepare's lines and `app-1 exited with
  code 1`, and keeps running with `mongo`.
- `docker compose run --rm app ./App db prepare --check` shows a conflict;
  for duplicate data it shows only `would create` and cannot foresee the
  refusal, so the duplicated value is read from the log. `--force` resolves a
  conflict with a live index (by hand, see "How `--force` replaces an index"),
  a declaration conflict needs a model fix; duplicates need a data fix (S3).

Probed for #275 against the real image: `docs/demos/m2/compose-wait-healthcheck/`
(the transcript is the source; its README reads it). Without a healthcheck,
`--wait` accepted a container that then exited 1 (#257's busybox run: `Healthy`,
exit 0); with the generated healthcheck it exits 1.
