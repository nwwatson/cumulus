---
name: cumulus-dev-supervisor-probes
description: How to verify `cumulus dev` / child-process / signal-handling PRs (#13, PR #55, and the M3 worker host, `cumulus test`, #27 demo script) — the scripted e2e loop, the Linux signal-disposition trap that only holds because of a libdispatch detail, the reproduced waitUntilExit hang, and what PR #55 left open
metadata:
  type: project
---

PR #55 (issue #13, `cumulus dev`) was clean: all six criteria verified by
running the loop on a generated app, not by reading. What is worth keeping:

**Signal dispositions are the trap on Linux.** swift-corelibs-foundation
does *not* reset signal dispositions in spawned children (no
`POSIX_SPAWN_SETSIGDEF`; Darwin Foundation does). `SIG_IGN` survives
`execve`, so a parent that does `signal(SIGTERM, SIG_IGN)` and then spawns
gets children that ignore SIGTERM and whose `sh` cannot even `trap` it —
every `stop()` escalates to SIGKILL. The `SIG_IGN` + `DispatchSource
.makeSignalSource(...).resume()` pattern in `DevRunner.installSignalHandlers`
only works because, once the source is *resumed*, libdispatch on Linux
installs its own `sigaction` handler over the ignore, and handlers reset to
default on exec. Probed with a scratch binary in `swift:6.2-noble`: plain
SIG_IGN → children survived their own `kill -TERM`; SIG_IGN + resumed source
→ children died / trap honoured, identical to macOS.

**Why:** the invariant "no `Process.run()` between `signal(SIG_IGN)` and
`resume()`" is undocumented in the code and untested (the ChildProcess
tests never install the handlers). Any refactor that spawns earlier, makes
the source lazy, or adds a child before `run()` breaks clean shutdown on
Linux only, where nothing local catches it.

**How to apply:** on any PR that spawns children in a process that also
handles signals, replay the exact handler-install sequence in a scratch
Swift file on both platforms, spawn `sh -c 'kill -TERM $$; echo survived;
exit 9'` and `sh -c "trap 'exit 3' TERM; kill -TERM \$\$; sleep 1; exit 9"`,
and assert uncaughtSignal / status 3. Docker recipe: `docker run --rm
--platform linux/arm64 -v "$S":/s -w /s swift:6.2-noble bash -c 'swiftc -o
/tmp/x probe.swift && /tmp/x'` (~40 s). Compare `@convention(c)` handlers
by behaviour, not `==` (not Equatable).

**`Process.waitUntilExit()` straight after `run()` hangs on Linux** —
reproduced with a 5 s watchdog on `sh -c 'exit 5'`. Any first wait must go
through a termination-handler semaphore (`runToCompletion`, now in
`Sources/cumulus/Subprocess.swift` since PR #78 / #56). **Draining a pipe
first does NOT avoid it** — an earlier version of this note said it did;
the #78 review probe (`swift:6.2-noble` 6.2.4 arm64, `run()` →
`readDataToEndOfFile()` → `waitUntilExit()`) hung 4/4 under `timeout 8`,
handler-semaphore-first returned 4/4. Grep `waitUntilExit` in `Sources/`
*and* `Tests/` on every CLI PR and check each site is after a handler
wait; `CumulusTemplatesTests` cannot import `cumulus-cli`, so its
`SourceLocationTests.swiftc` carries a deliberate in-place duplicate.
PR #78 was clean (3/3 Linux passes, one pre-existing comment nit:
`ChildProcess` doc says the lock is never held while waiting, but `stop`
calls `waitUntilExit()` inside `withLock` — safe, returns at once).

**Linux recipe for a worktree:** `git clone /src` inside the container
fails (a worktree's `.git` is a file pointing at the main checkout's
gitdir, which is not mounted). Use `git archive HEAD -o $S/src.tar` on
macOS, mount only `$S`, `tar -xf /s/src.tar -C /work` — container-native
fs, no bind-mounted sources, no WIP commit needed. Cold `swift build
--build-tests` is ~4m45s; three `--skip-build` passes of the four
subprocess-related suites take ~1 s each.

**Scripted e2e loop (≈4 min cold, ≈40 s warm).** Generate into the
scratchpad with the worktree's built CLI (`.build/out/Products/Debug/
cumulus new $S/hello --path $W`), run `cumulus dev $S/hello > log &`,
`grep` the log for `built in ` / `rebuilt in ` / `build failed after`,
`curl` `<h1>` text between stages, append `{ @if broken` to
`app/views/pages/home.html` for the failure path, then `kill -INT` the
parent *only* and check `pgrep -lf "hello/.build|swift-build"` is empty and
`lsof -iTCP:8080` is free. The generated `home.html` has no "Welcome" —
the greeting comes from the controller — so edit `<h1>{ greeting }</h1>`;
a `sed` that matches nothing still rewrites mtime and triggers a rebuild,
which proves the watcher but not the served content. A fake
`bin/tailwindcss` (`trap 'echo got-TERM; exit 0' TERM; loop`) proves
Tailwind supervision without the real binary; the rbenv shim on this
machine's PATH exits 9 and exercises the "continuing without it" line.

**Left open on #55 (Should Fix, not filed as issues):** Ctrl-C during
`swift build --show-bin-path` throws `binaryNotFound` instead of a quiet
exit; `installSignalHandlers` needs the disposition comment/test above;
`DevRunner` glue (generation filter, `Package.resolved` absorption,
shutdown-during-build skip) has no unit seam. Re-check these on the next
`cumulus dev` change.

Related: [[cumulus-generator-probes]], [[cumulus-build-plugin-probes]],
[[cumulus-review-workflow]].

**#27 / PR #98 (`bin/demo-m0`, reviewed 2026-09-24).** Script and
walkthrough were sound on every AC except one Blocking sweep bug: the
EXIT-trap orphan sweep was `pkill -f "$(basename "$TMP")"`, safe for the
`mktemp` leaf but lethal with the documented `CUMULUS_DEMO_DIR` knob —
`pgrep -f x | wc -l` gave 547 on the dev Mac, so `CUMULUS_DEMO_DIR=…/x`
would signal the user's whole session. Rule for any `bin/` script with a
user-supplied scratch dir: the sweep pattern must be the *absolute app
path* (`$APP/`), never a basename, and relative knobs must be
absolutised before the trap is installed. Cheap checks that settled the
rest without a 3-min run: (1) diff the walkthrough's `create` list
against a real `.build/out/Products/Debug/cumulus new $S/x/hello --path
$W` (matched byte-for-byte; `find Sources/cumulus -newer <bin>` empty
proves the binary is current); (2) sibling-shape probe — copy only
`Package.swift` into `$S/sib/cumulus`, run `new ../hello --path .` from
there, expect `path: "../cumulus"` and `title: "hello"`; (3) `gh
workflow list --all` shows only `CI disabled_manually`, which is the
whole basis for declining the issue's `workflow_dispatch` Tests ask
(a new workflow file would be live). The `rebuilt in ` ⊃ `built in `
trap is a non-issue in the direction the script greps (`grep -c
'rebuilt in '` never matches the first-build line); the risk to watch is
the *reverse* — a first-wait on `built in ` ≥1 is satisfied by a
spurious early rebuild, harmless only because `wait_for_page` is the
real assertion. Bash trap fact re-confirmed: `trap 'exit 130' INT TERM`
is deferred behind a foreground `swift build` (minutes), so "SIGTERM
mid-run exits 130" claims only hold mid-`sleep`.

**#98 round 2 (3092e18, clean).** The fixed-string `ps -eo pid=,args= |
NEEDLE="$APP/" awk 'index($0, ENVIRON["NEEDLE"])'` sweep was verified with
five decoys (needle / `x-not-me` / unresolved `/tmp/…` form / no trailing
slash / worker-like `.build/x`): exactly the two carrying the canonical
needle died. Two probe traps that cost a retry: (1) on macOS `/bin/sh -c
'sleep N' <arg>` **execs** the single command, so `$0` never reaches
`ps` argv — the plan's decoy shape proves nothing; use `sh -c 'sleep N;
:' <arg>` and redirect the decoy's stdout or the tool shell hangs on the
orphaned pipe. (2) Never build a sweep probe with a heredoc in the tool
shell: the harness's `zsh -c` wrapper carries the whole command in argv,
the needle matches it, and the sweep TERMs your own session (exit 144).
Write the probe file with the Write tool and run it by path. Remaining
known gap, nit-grade: an ancestor shell whose argv literally contains
`$APP/` (a `bash -c '… bin/demo-m0; ls $APP/'` wrapper) is swept.
