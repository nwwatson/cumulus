# `db seed` output contract

`App db seed` (and `cumulus db seed`, which builds the app and runs it)
runs the function in `app.cumulus.seeds`, then prints one line to
**stdout** (through the console) and exits 0; every refusal or failure is
one `error: …` line on the same stream and exit status 1 (#127, ADR 0025). The lines are computed by
`SeedReport.lines`, the refusals by `SeedRefused.description`, both in
`Sources/CumulusData/Seeds.swift` and both without I/O; the wording is
pinned by `Tests/CumulusDataTests/SeedTests.swift`, against a real server by
`SeedIntegrationTests`, and through the real `exit(1)` paths of a generated
app by `NewCommandTests` "generated app builds and serves the page"
(`CUMULUS_GENERATOR_BUILD=1`). Change the pins first. prose-swift's
`bin/demo-m1` greps the `seeded:` line and the production refusal.

`cumulus db seed` forwards exactly the flag it was given and exits with the
app's status; the `swift build` it runs first writes to the same stream, so
a reader must not assume the lines below are the only ones.

## Flags

| Flag | Effect |
| --- | --- |
| *(none)* | Run the seeds function, unless the environment is production. |
| `--allow-production` | Run it in production too. Seeds are development data; the M1 demo container is the one place this belongs. |

`db seed` creates no indexes; `bin/setup` runs `db prepare` first. The
generated `Dockerfile` and `bin/docker-entrypoint` never run `db seed`;
`NewCommandTests` "bin/setup seeds after db prepare; the image never seeds"
scans both.

## Success lines (stdout, exit 0)

| Line | When |
| --- | --- |
| `seeded: posts 14, categories 4, tags 9` | The function returned. One `<collection> <count>` per distinct collection in `app.cumulus.models`, in registration order (a collection two models share appears once, at its first position). The counts are of every document in the collection after the run, so a second run prints the same line. |
| `seeded: no models registered in app.cumulus.models` | The function returned and `app.cumulus.models` is empty. |
| `no seeds registered in app.cumulus.seeds` | `app.cumulus.seeds` is `nil`. Nothing ran. Not an error, in any environment (checked before the production guard), so `bin/setup` never fails on an app without seeds. |

## Error lines (exit 1)

| Line | When |
| --- | --- |
| `error: refusing to seed: the environment is production and seeds are development data (pass --allow-production to seed anyway)` | `SeedRefused.production`: the environment is production and `--allow-production` was not given. Nothing was called and nothing written. |
| `error: the seeds function threw: <error> (documents written before the error stay written; re-running continues from there)` | `SeedRefused.failed`: the function threw `<error>` (its `description`). Writes before the throw stay; `firstOrInsert` makes a re-run safe. A `SeedMismatch` or `InsertFailed` from `firstOrInsert` arrives here. |
| *(a trap, or the asset error)* | Not this command's: in production every `App` command but `assets` boots only with `public/assets/.manifest.json` present (ADR 0011). The image has one; a bare checkout needs `App assets build` first. |
| `error: <error>` | Counting a collection failed after the function returned (for example the connection dropped). |
| `db seed needs a database: call app.cumulus.database.connect() in configure(_:)` | No connection was made in `configure`. |

The command calls `exit(1)` itself rather than throwing, after closing the
pool: an error escaping the generated `Entrypoint.main` traps (`Fatal
error: Error raised at top level`, exit 133 on macOS / 132 on Linux), which
no script can read. See `docs/cli/db-prepare-output.md`.
