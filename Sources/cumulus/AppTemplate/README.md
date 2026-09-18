# __APP_NAME__

A Cumulus application.

## Setup

```
bin/setup
```

Checks the Swift toolchain and runs `bin/check` (format lint, build with
tests, test).

## Run

```
swift run App serve
```

Then open http://localhost:8080.

`cumulus dev` (hot rebuild + Tailwind watcher) is not available yet — it
lands with #13. Until then, edit a template or a controller and re-run
`swift run App serve`. The `cumulus` binary itself is not installed on
`PATH` in M0; run it from a Cumulus checkout with `swift run cumulus …`.

## Test

```
bin/check
```

or, directly:

```
swift test
```
