# `cumulus dev` output contract

`cumulus dev` prints a handful of one-line status messages to **stdout**
(unbuffered, via `FileHandle.standardOutput.write`). The wording below is
frozen: #27's demo script (`bin/demo-m0`) greps it, so nothing here changes
without updating the pins in `Tests/CumulusCLITests/DevLoopTests.swift`
(or `DevRunnerTests.swift`, for the Tailwind lines) first.
The child `swift build`, the `App serve` process, and `tailwindcss`
inherit the parent's stdout/stderr, so their own output is interleaved on
the same stream — a reader must not assume the contract lines below are the
only lines it sees.

`swift build`'s stderr passes through a filter first (`BuildOutput`, #662;
`cumulus db` and `cumulus routes` build the same way). It leaves out the
failed compile command, and it turns the name swiftc has for a view
(`layouts.application.html:12:35:`) into the file's absolute path. Every
other line is printed as it came. SwiftPM's older `native` build system, the
default before Swift 6.4, writes compiler errors to stdout, which is not
filtered: there a template error keeps the dotted name.

## Contract lines

| Line | When | Pinned by |
| --- | --- | --- |
| `built in <N.N>s` | The first build succeeds. | `DevLoopTests` "the duration is printed every cycle" |
| `rebuilt in <N.N>s` | Any later build succeeds. | `DevLoopTests` "the duration is printed every cycle" |
| `build failed after <N.N>s — still serving the previous build` | A rebuild fails while a server from an earlier good build is still running. | `DevLoopTests` "a failed build keeps the previous server" |
| `build failed after <N.N>s — nothing to serve yet; save a change to rebuild` | The **first** build fails (nothing has ever served). | `DevLoopTests` "a failed first build serves nothing and says so" |
| `tailwind: no tailwindcss binary in bin/ or on PATH; skipping CSS (install the standalone CLI to build app/assets/builds/tailwind.css)` | The app has a Tailwind entry stylesheet but no `tailwindcss` binary can be located. | `DevRunnerTests` "a missing or old Tailwind is one line that says why" |
| `tailwind: <path> is Tailwind <version>, but app/assets/tailwind/application.css needs Tailwind 4 or later — download the standalone CLI from https://github.com/tailwindlabs/tailwindcss/releases and save it as bin/tailwindcss, which is used before PATH; skipping CSS` | The first `tailwindcss` found is older than version 4 (#664). | The same test |

#27's script starts `cumulus dev` cold, so the "nothing to serve yet" line
is the one it would see if the generated app failed to compile.

## Duration format

One decimal place, rounded half-up, an `s` suffix, no thousands separator.
Examples: `.milliseconds(349)` → `0.3s`; `.seconds(84.2)` → `84.2s`;
`.seconds(138)` → `138.0s`. Implemented by `DevLoop.format`, pinned by
`DevLoopTests`.

## Grep anchors for #27

The failure lines contain a Unicode em dash (`—`) and the start line a
Unicode ellipsis (`…`); anchor on these ASCII-only fragments instead of the
full line:

- `built in ` — first build succeeded.
- `rebuilt in ` — a later build succeeded.
- `still serving the previous build` — a rebuild failed but the old
  server is still up.
- `nothing to serve yet` — the first build failed; nothing is serving.

## Informational lines (not contract)

These may change wording without notice; #27 must not assert on them:

- `building App…` — printed once, when the loop starts.
- `server exited (status <N>); waiting for a change to rebuild`
- `port 8080 is in use by another program, so the app did not start — stop that program, then run `cumulus dev` again`
  — instead of the line above, when the server exited with an error and
  `127.0.0.1:8080` cannot be bound. An app that chose another port in
  `configure(_:)` and stopped for another reason also gets this line if
  something holds 8080; the app's own error is above it.
- `tailwind: watching app/assets/tailwind/application.css into app/assets/builds/tailwind.css`
- `tailwind: could not start <path> (<error>); continuing without it`
- `tailwind exited (status <N>); continuing without it`

## Stopping the server

On a rebuild, Ctrl-C or SIGTERM, `cumulus dev` sends the server SIGTERM and
waits up to 30 seconds before SIGKILL (`DevRunner.gracePeriod`). The
server's job workers use up to 8 of them (ADR 0040 §7): they give running
jobs that long, then cancel them and put them back to run again; the HTTP
server then waits up to 10 seconds for requests in flight. The worst case,
with MongoDB silent, is 22 seconds. The next
server starts only after the old one exited, so two sets of workers never
run at once. A rebuild with a job running therefore takes up to 8 seconds
longer to restart. The value is pinned by `DevRunnerTests` "the default
grace period outlasts the queue's and the HTTP server's worst-case stop".

## Numbers

The hand-measured `cumulus dev` build/rebuild times (PR #55's manual runs
of a `cumulus new` app, plus the 3.9–5.0 s rebuild range quoted from #57's
issue body) are recorded in `docs/perf/inner-loop.md` § History, in the
"PR #55 / issue #57" bullet. § Baseline of that doc is `bin/bench-rebuild`'s
`CumulusFixtures` table — a different app measured a different way — which
those hand-measured figures are compared against, not duplicated by. This
doc does not repeat either table.
