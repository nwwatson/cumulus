# `db prepare` output contract

`App db prepare` (and `cumulus db prepare`, which builds the app and runs
it) prints one line per index it creates, drops, or notices, then a summary,
to **stdout**, and exits with a status a deploy gate can read (#106, ADR
0013 §8). The lines are computed by `IndexReport.lines(check:)` and the
status by `IndexReport.exitStatus(check:)` in
`Sources/CumulusData/IndexPreparer.swift`, both without I/O; the wording is
pinned by `Tests/CumulusDataTests/IndexPlanTests.swift` ("report lines and
exit status") and against a real server by `IndexIntegrationTests` and
`TextSearchIntegrationTests`. Change the pins first.

`cumulus db prepare` forwards exactly the flags it was given and exits
with the app's status; the `swift build` it runs first writes to the same
stream, so a reader must not assume the lines below are the only ones.

## Flags

| Flag | Effect |
| --- | --- |
| *(none)* | Create every declared index the database lacks. Never drops anything. |
| `--check` | Plan and report only; write nothing (not even the collection). |
| `--prune` | Also drop live indexes no registered model declares. Run it by hand, only after every instance of the previous app version is fully drained — a running old version may still be using the index. |
| `--force` | Resolve each conflict by dropping the live index and creating the declared one. **Data-affecting**: queries lose the index while it rebuilds, and a unique index stops enforcing uniqueness until it is rebuilt. Does not resolve a declaration conflict. |

Generated startup paths (`bin/setup`, and #119's container entrypoint) run
plain `db prepare` only, so two app versions can share a database during a
deploy; `NewCommandTests` "generated files never pass --prune or --force"
scans every generated file for either flag.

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
| `error      posts.slug_1  <server message> (DuplicateKey, code 11000)` | The server refused to create or drop that index — for a unique index, because duplicates exist. The run stops here. |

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
| `no models registered in app.cumulus.models` | `app.cumulus.models` is empty. |
| `created N index(es)` / `dropped N index(es)` | Something was created/dropped. |
| `--check: N change(s) pending` | `--check` and anything would be created or dropped. |
| `N conflict(s); rerun with --force to drop and recreate (data-affecting)` | Any conflict is unresolved. |
| `N declaration conflict(s); fix the models (no flag resolves it); nothing was written` | Any declaration conflict. Nothing was planned against the server. |
| `stopped at the error; created before it: posts.a_1, …` (or `nothing`) | After an `error` line. Indexes created before the error stay — Mongo has no transaction for index builds. |
| `nothing to do` | No collection has anything to create, drop, or resolve. Kept undeclared indexes do not count as a change. |

## Exit status

| Status | When |
| --- | --- |
| `0` | Every declared index is in place (or was just created). Kept undeclared indexes do not change this. |
| `1` | A declaration conflict, a server error, an unresolved conflict, or — under `--check` — any pending create or drop. Also: no database connection, or the connection failed mid-run (printed as `error: …`). |

The command calls `exit(1)` itself rather than throwing: an error escaping
the generated `Entrypoint.main` traps (`Fatal error: Error raised at top
level`, exit 133 on macOS / 132 on Linux), which no gate can read.

## Container start (#119)

This issue ships the command and the `bin/setup` step. The generated
`Dockerfile` has no entrypoint yet; #119 adds `bin/docker-entrypoint`, which
runs plain `./App db prepare` before `exec "$@"`. The generator scan above
covers that file as soon as it exists.
