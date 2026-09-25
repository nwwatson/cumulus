# __APP_NAME__

A Cumulus application.

## Setup

```
bin/setup
```

Checks the Swift toolchain, checks for a local MongoDB (`mongosh` ping),
and runs `bin/check` (format lint, build with tests, test).

MongoDB is required: the app connects at boot, in `app/config/configure.swift`.
Set `MONGO_URL` in the environment or in `.env` (copy `.env.example`; `.env`
is git-ignored). Development falls back to
`mongodb://localhost:27017/__DATABASE_NAME___development` when it is unset;
every other environment except testing refuses to boot without it. Tests
connect to `CUMULUS_TEST_MONGO_URL`, else
`mongodb://localhost:27017/__DATABASE_NAME___test` — never `MONGO_URL` — so
`swift test` needs a reachable server too.

## Run

The `cumulus` binary is not installed on `PATH` in M0; run `cumulus dev`
out of a Cumulus checkout, from this directory, either way:

```
"$(cd <cumulus> && swift build --show-bin-path)/cumulus" dev
swift run --package-path <cumulus> cumulus dev "$PWD"
```

Pass the app directory as an absolute path (`"$PWD"`) with
`swift run --package-path`: a relative one is resolved against whatever
working directory the CLI ends up in, not necessarily this one.

Then open http://localhost:8080.

`cumulus dev` builds the `App` product, serves it, and watches `app/`
(templates, controllers, config — everything but `app/assets/`) and
`Package.swift`. Save a file and it rebuilds and restarts the server,
printing how long each build took (`built in 84.2s`, then
`rebuilt in 2.9s`). A build that fails prints the compiler's errors and
leaves the previous server running (`build failed after 1.4s — still
serving the previous build`). Ctrl-C stops everything.

Tailwind is optional. When `app/assets/tailwind/application.css` exists,
`cumulus dev` also runs the Tailwind standalone CLI in watch mode, writing
`public/tailwind.css`. It uses `bin/tailwindcss` if present, else
`tailwindcss` on `PATH`; without either it prints one line and carries on
unstyled. Download the standalone binary for your platform from
https://github.com/tailwindlabs/tailwindcss/releases (no Node needed) and
save it as `bin/tailwindcss` (`chmod +x` it).

To serve without watching:

```
swift run App serve
```

## Test

```
bin/check
```

or, directly:

```
swift test
```
