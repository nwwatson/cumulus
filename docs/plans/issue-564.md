# Issue #564: Chore: persistent build cache for Linux (swift:6.2-noble) gate runs

## Understanding

CI is disabled, so every session proves Linux behaviour by piping a tree into a
fresh `swift:6.2-noble` container (`tar … | docker run -i --rm …`) and building
from nothing. That costs many minutes per run and holds one of the two machine
gate slots throughout.

The issue asks for one script, `bin/linux-check`, that does the same proof but
keeps the build products between runs:

- sources are **copied** onto the container's native (case-sensitive)
  filesystem, never bind-mounted;
- the build directory lives in a named Docker volume, one per worktree;
- it runs `swift build --build-tests` and then a test command;
- it works for cumulus alone and for a prose-swift worktree built against a
  cumulus checkout;
- CLAUDE.md documents it, and the PR reports a cold time and a warm time.

**Interpretation flagged for the owner.** The issue says "only the build
directory persists". This plan persists a **synced mirror of the sources in the
same volume** as well, with `.build` inside it. Reason: SwiftPM's native build
system and the Swift driver decide what to rebuild from file stat data. A fresh
extraction on every run gives every file a new inode (probed: a second
extraction of the same tar yields a different inode), and a `tar` extraction
over an existing tree rewrites every file. Either would defeat the cache. The
mirror is not a bind mount and is brought to exactly the host's tree on every
run (changed files copied, removed files deleted), so the "case-sensitive
native filesystem" and "sources are synced" requirements hold. Step 6 below is
the check that this assumption pays off; if a no-op rerun still recompiles,
stop and report rather than ship.

Facts established while planning (2026-12-17, this machine):

- `swift:6.2-noble` has **no `rsync`** and no `curl`. It has GNU `tar` 1.35,
  `cmp`, `find`, `sha256sum`, `git`, and runs as uid 0. So the sync is written
  with `cmp`/`cp`, with no `apt-get` and no derived image.
- A `cmp`-based sync of the 1,841-file cumulus tree took 0.83 s in the
  container; it copied one edited file, fixed one exec bit, deleted one stale
  file, left `.build` alone, and left an unchanged file's mtime and inode
  untouched.
- `host.docker.internal` resolves inside the container on Docker Desktop with
  no extra flag.
- `git ls-files -co --exclude-standard -z | COPYFILE_DISABLE=1 tar --no-xattrs
  --null -T - -cf -` (macOS bsdtar 3.5.3) produces a 17.8 MB stream in 0.36 s
  with no `.build`, no `.git`, no AppleDouble `._*` entries, and GNU tar
  extracts it with zero warnings.
- prose-swift's `Package.swift` depends on cumulus as
  `.package(name: "cumulus", path: "../cumulus")`. Both repos read
  `CUMULUS_TEST_MONGO_URL` for their Mongo-gated suites.
- Neither repo has tracked symlinks today. No test needs a `.git` directory.
- Docker's local volumes already hold 27 GB (141 volumes) and the VM disk
  filled once on 2026-12-16; the VM has 7.75 GiB of memory shared with the
  sessions' Mongo containers.

Not established (no Docker build was allowed during planning): the cold and
warm times, peak memory, and whether a no-op rerun recompiles nothing. The
implementer measures these (steps 6 to 8).

## Milestone

M5 (first production deploy of the Prose port). The Prose need: the port
deploys on Linux, and port issues keep finding faults only Swift 6.2 on Linux
shows (#447's type-check timeout, filed as #543; #473's `async let` crash;
#436's array-literal typing). Each of those needs repeated Linux runs of
prose-swift against a cumulus checkout, and each run currently starts cold.

## ADR Coverage

No new API surface. The script is developer tooling in `bin/`; it adds no
package dependency (Docker is already required by `bin/check-docker`, and
nothing is installed into the image).

## Files to Touch

- `bin/linux-check` — new, executable (mode 755). The script described below.
- `bin/check` — header comment only: one sentence beside the existing
  `bin/check-docker` sentence saying `bin/linux-check` is the opt-in Linux
  proof (#564) and is never run by the gate.
- `CLAUDE.md` — the Workflow bullet's Linux sentence (the one that starts
  "Linux-only faults (case-sensitive paths, Glibc)…"): name the script, the
  volume naming, and how to drop a volume.
- `docs/issues/m5/README.md` — insert `- [x] #564 — persistent Linux build
  cache (bin/linux-check)` on its own line directly after the line that starts
  `- [ ] #346 — MongoKitten upstream report`. Keep exactly that placement;
  sibling PRs insert elsewhere in this file.

No Swift source, no `Package.swift`, no test target, no `.dockerignore`
change.

## Order of Operations

0. Branch from current `origin/master` (`git fetch origin master` first; the
   planning checkout was four commits behind and the ledger line had moved
   from 519 to 521).

1. **Write `bin/linux-check`: interface and validation.** Bash, portable to
   macOS bash 3.2 (no `timeout`, no `date +%N`, no `sed -i`, no associative
   arrays), `set -euo pipefail`, header comment in the style of
   `bin/check-docker` (what it does, knobs, cleanup). Header comments state no
   measured figures.

   ```
   bin/linux-check [--app <dir>] [--cumulus <dir>] [--clean] [-- <test command…>]
   bin/linux-check [--app <dir>] --drop
   bin/linux-check --list
   ```

   - No `--app`: check the cumulus checkout. With `--app <dir>`: check that
     app, built against the cumulus checkout.
   - The cumulus checkout is the one the script lives in
     (`$(dirname "$0")/..`), unless `--cumulus <dir>` names another. That
     option exists so a session can use this script from a checkout that has
     it against a cumulus worktree cut before it merged.
   - Test command default: `swift test --skip-build`. Everything after `--`
     replaces it (for example `-- swift test --skip-build --filter Foo`).
   - Knobs (env): `CUMULUS_LINUX_MEMORY` (default `4g`, passed to
     `--memory`), `CUMULUS_LINUX_JOBS` (unset by default; when set, adds
     `-j N` to `swift build`; digits only, validated by a `case` glob).
   - Validate before touching Docker: unknown option; `--app`/`--cumulus`
     directory missing or without `Package.swift`; an `--app` manifest that
     does not contain `path: "../cumulus"` (the in-container layout depends on
     it; the message says so); `CUMULUS_UPDATE_GOLDENS` set (refuse, as
     `bin/check` does: goldens written in the mirror never reach the host).
     Then `docker` on PATH and the daemon answering.

2. **Volume identity.**
   - Primary directory = the app directory in app mode, else the cumulus
     directory; resolve with `cd … && pwd -P`.
   - Name: `cumulus-linux-<basename>-<hash>`, where `<basename>` is the
     directory's last component with every character outside `[A-Za-z0-9_.-]`
     replaced by `-`, and `<hash>` is the POSIX `cksum` CRC of the resolved
     absolute path printed as 8 hex digits (`printf '%08x'`). `cksum` is on
     macOS and Linux with identical output; no `shasum`/`sha256sum` split.
   - Create with `docker volume create --label cumulus.linux-check.path=<abs
     path>`. On reuse, read the label and exit non-zero naming both paths if
     it differs (a CRC collision or a moved directory must not share a cache).
   - Record whether this invocation created the volume: that is "cold".
   - `--clean`: remove the volume first, then run (forces a cold run).
     `--drop`: remove the volume and exit 0 (also 0 when it does not exist).
     `--list`: print every volume with the label
     (`docker volume ls --filter label=cumulus.linux-check.path`), its path,
     and `missing` when that path no longer exists on the host. No automatic
     pruning.

3. **Sync (one short container per tree).** In-container layout, fixed so
   paths embedded in build products never change: volume at `/work`, cumulus
   at `/work/cumulus`, the app at `/work/app` (so `../cumulus` resolves).
   - Host side, per tree, from the tree's root: the `git ls-files -co
     --exclude-standard -z` list (tracked plus untracked-not-ignored: the
     working tree, as `bin/check` sees it on macOS), filtered to paths that
     exist (a tracked file deleted in the working tree must not fail `tar`),
     piped to `COPYFILE_DISABLE=1 tar --no-xattrs --null -T - -cf -`, piped to
     `docker run --rm -i -v <volume>:/work swift:6.2-noble bash -c '<sync>'`.
     The in-container script is a quoted heredoc held in a shell variable;
     nothing from the host is interpolated into it (paths arrive as
     positional arguments).
   - Container side: extract into a staging directory on the container's own
     filesystem (not the volume). Then, for every file or symlink in staging:
     copy it into the mirror when the mirror lacks it, when either side is a
     symlink, or when `cmp -s` reports a difference (plain `cp -P` after
     `rm -f`, so the copy gets a new mtime); otherwise, when only the exec bit
     differs, `chmod --reference`. Then delete every file or symlink in the
     mirror that staging lacks, pruning the mirror's top-level `.build` from
     that walk. Remove directories left empty, again never inside `.build`.
     An unchanged file is never written, so its mtime and inode stay put.
   - Print one summary line per tree (`copied N, deleted N`), not one line per
     file on a cold run.
   - In app mode sync cumulus first, then the app.

4. **Run.** One container, no `--rm`:
   `docker run --name <volume name> --init --memory "$CUMULUS_LINUX_MEMORY"
   -v <volume>:/work -w /work/cumulus|/work/app <env> swift:6.2-noble
   bash -c '<run>' …`.
   - `--name` equal to the volume name is the lock: if a container of that
     name exists, exit non-zero before the sync with a message naming it and
     the command to remove a leftover (`docker rm -f <name>`). Never remove a
     pre-existing container automatically.
   - `--init` so a signal ends the whole process tree. An `EXIT` trap (plus
     `trap 'exit 130' INT TERM`) reads `{{.State.OOMKilled}}` and then runs
     `docker rm -f` on this run's own container by exact name. Nothing is
     killed by pattern.
   - The run script: `swift build --build-tests [-j N]`, then the test
     command, each under an `== build ==` / `== test ==` banner, each timed
     with `SECONDS`, stopping at the first failure.
   - Environment: every host variable whose name starts with `CUMULUS_`
     except `CUMULUS_LINUX_*` is passed through (covers
     `CUMULUS_GENERATOR_BUILD`, `CUMULUS_QUEUE_SOAK`). `CUMULUS_TEST_MONGO_URL`
     is special: when unset, pass
     `mongodb://host.docker.internal:27017/cumulus_test`; when its host is
     `localhost` or `127.0.0.1`, replace just that host with
     `host.docker.internal` (port, database and options kept); otherwise pass
     it verbatim. Print the URL in use. With no Mongo reachable the suites
     skip themselves, as on the host.
   - Exit status is the container's. When the container was OOM-killed, print
     a line saying so and naming `CUMULUS_LINUX_MEMORY` and
     `CUMULUS_LINUX_JOBS`; a killed compiler otherwise reads as a build error.
   - Do not filter or grep build output. The ADR 0017 line
     (`Internal Error: dataCorrupted … "Corrupted JSON"`) can appear on a cold
     build and is harmless; the header comment says so and points at ADR 0017.
   - Last line on success or failure:
     `linux-check: <cold|warm> volume=<name> sync=<s>s build=<s>s test=<s>s`.

5. **No-Docker checks.** `bash -n bin/linux-check`; run each validation error
   from step 1 and confirm a one-line message and non-zero exit;
   `bin/linux-check --drop` on a worktree with no volume exits 0;
   `bin/linux-check --list` prints only labelled volumes.

6. **Cache proof on cumulus (gated).** Before any heavy run: `docker system
   df` and `docker stats --no-stream` to confirm the VM has room; run every
   heavy command through
   `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh
   linux-564 bin/linux-check …` (the script is a plain foreground command with
   a truthful exit status, which is all the wrapper needs).
   - Cold: `bin/linux-check --clean`. Record the summary line and the peak
     memory seen in `docker stats` for the container.
   - No-op: run again unchanged. The build phase must print no `Compiling`
     line. If it recompiles, the mirror assumption in Understanding is wrong:
     stop and report.
   - Warm: append a comment line to one library source file (name it in the
     PR; a `Sources/CumulusCore` file is the honest case because downstream
     modules rebuild), run, record the summary line, then restore the file
     (`git checkout -- <file>`) and confirm `git status` is clean.
   - If the cold build is OOM-killed at the default `4g`, set a default for
     `CUMULUS_LINUX_JOBS` and re-measure; do not raise the memory default
     above 4g (two gate slots plus the Mongo containers share 7.75 GiB).

7. **Sync proof.** With the warm volume: add an untracked file, delete a
   tracked file, `chmod +x` a file, rename a file changing only letter case;
   run with `-- true` as the test command if the build tolerates the change,
   or inspect the mirror with a one-off `docker run --rm -v <volume>:/work
   swift:6.2-noble ls …`; confirm each change arrived and `.build` survived.
   Restore the working tree. Run two invocations at once and confirm the
   second refuses on the container name. Send Ctrl-C mid-build and confirm
   `docker ps -a` shows no leftover container and the volume remains.

8. **App proof (gated).** From this checkout:
   `bin/linux-check --app <a prose-swift worktree> --clean`, then a one-file
   edit in the app and a second run. Use a per-session Mongo URL so the run
   does not share a test database with another session. Record both summary
   lines. Confirm the app's volume name carries the app directory's basename.

9. **Docs.** Edit CLAUDE.md's Linux sentence, add the `bin/check` header
   sentence, insert the ledger line. CLAUDE.md text must cover: run
   `bin/linux-check` (and `--app <dir>` for an app beside a cumulus
   checkout); sources are synced, not mounted; the cache is the Docker volume
   `cumulus-linux-<directory name>-<8 hex of the path's checksum>`; drop it
   with `bin/linux-check --drop` (or `docker volume rm <name>`), list all with
   `--list`; drop the volume when a worktree is removed or after the
   `swift:6.2-noble` image is re-pulled. Keep the existing ADR 0017 sentence
   and the `gh workflow enable CI` sentence. Quote no timings in CLAUDE.md.

10. `bin/check` (the script touches no Swift, but the gate is the rule), then
    the PR. PR body: the four summary lines (cumulus cold/warm, app
    cold/warm), the no-op result, peak memory, the file edited for each warm
    run, the host and toolchain, the `bin/check` result, and the flagged
    interpretation from Understanding.

## Test Strategy

`bin/` scripts in this repo have no Swift Testing suites (`bin/check-docker`,
`bin/bench-rebuild`, `bin/demo-m0` are proved by recorded runs), and a test
that needs a Docker daemon and a multi-minute build does not belong in
`swift test`. So no test target changes, no goldens change, and no existing
test is affected. The proof is the recorded runs of steps 5 to 8, in the PR
body:

| Check | Expected |
|---|---|
| `bash -n bin/linux-check` | exit 0 |
| each bad invocation in step 1 | one-line `error:` and non-zero, no container started |
| cumulus cold run (`--clean`) | exit 0, summary line says `cold` |
| cumulus no-op rerun | exit 0, `warm`, no `Compiling` line |
| cumulus one-file warm run | exit 0, `warm`, build time markedly below cold |
| a deliberately failing test command (`-- false`) | script exits non-zero, container removed, volume kept |
| app cold and warm runs | exit 0 each, warm markedly below cold |
| Mongo reachable through `host.docker.internal` | the run reports no "MongoDB unreachable" skips |
| sync cases in step 7 | each change present in the mirror, `.build` intact |
| concurrent second run | refuses, first run unaffected |
| Ctrl-C mid-build | no leftover container |
| `--drop`, `--list` | volume gone; list shows path labels |

"Markedly faster" is judged on the build phase of the summary lines; both
full lines go in the PR as the acceptance criterion asks.

## Non-Goals

- Not part of `bin/check`, and `bin/check` does not call it.
- No call to `.m5-gate/run-gated.sh` from inside the script. That file is
  machine-local and outside the repo; callers wrap the script with it.
- No `rsync`, no `apt-get` in the run, no derived or cached image, no
  `Dockerfile`, no compose file.
- No bind-mounted sources and no bind-mounted `.build`.
- No swift-format lint and no queue soak step inside the container; the
  default is exactly build plus test. Other commands go after `--`.
- No Mongo container management: the script starts, stops and names no Mongo.
- No image, platform or network knobs (`linux/amd64`, another tag,
  `--network`); no support for Linux hosts' `host-gateway` mapping.
- No app layouts other than a manifest with `path: "../cumulus"`.
- No automatic pruning of volumes for removed worktrees (`--list` shows them;
  removal stays a deliberate act). If disk pressure recurs, file a follow-up
  for a `--prune`.
- No change to prose-swift (its CLAUDE.md or `bin/`); a pointer there is a
  follow-up in that repo.
- No re-enabling or editing of `.github/workflows/ci.yml`.
- No change to `bin/check-docker`, and no shared helper extracted from it.
- No filtering of the ADR 0017 line from the output.

## Risks

- **The mirror may not be enough for a no-op build.** Unprobed. Step 6's
  no-op run decides it. If plugin outputs or resource copies still rerun but
  compiles do not, that is acceptable; report what reran.
- **Disk.** Each volume holds a debug build with tests (several GB) and there
  are about fifteen live worktrees; the Docker VM disk filled on 2026-12-16
  and took the shared Mongo down with it. Check `docker system df` before the
  cold runs, and drop the volumes this issue's own measurements created for
  scratch worktrees when done.
- **Memory.** A container at ~4 GiB got another session's Mongo OOM-killed on
  2026-12-16. `--memory` makes this run the victim instead, which then looks
  like a compiler crash; hence the OOMKilled message. The right default is
  only known after step 6.
- **Stale cache after an image update.** `swift:6.2-noble` is a moving tag.
  Products from an older compiler can fail with a module-version error; the
  remedy is `--clean`, and CLAUDE.md says so.
- **Shared test database.** A Linux run and a macOS `bin/check` using the
  same `CUMULUS_TEST_MONGO_URL` at once will interfere; sessions already use
  per-session databases and must pass theirs.
- **Working tree, not the index.** The sync ships untracked-not-ignored files
  and uncommitted edits (unlike `bin/check-docker`, which ships the index).
  Ignored files (`.env`, `storage/`, `public/assets/`) are not shipped, as in
  a clean checkout.
- **Killing only the wrapper.** `run-gated.sh` frees its slot when it gets
  the signal, but a `kill` aimed at the wrapper's pid alone leaves the script
  and its container running. Ctrl-C (process group) is fine.
- **File names with newlines** are not supported by the `-z`/`read -d ''`
  loops only if written carelessly; keep every list NUL-delimited end to end.
- **Parallel edits to the ledger and CLAUDE.md** by sibling sessions: keep
  the ledger insertion to its single line and the CLAUDE.md edit to the one
  Workflow bullet to limit conflicts.

## Complexity Assessment

medium — one new shell script with no Swift changes, but it has a sync
algorithm, volume and container lifecycle, signal handling, and an acceptance
criterion that can only be met by four long, gated Docker builds on a
memory- and disk-constrained shared machine.

## Amendment: review fixes (owner-approved 2026-12-17)

From the review on cumulus#577 (https://github.com/nwwatson/cumulus/pull/577#issuecomment-7825814323):

1. **Lock race.** Take the lock before the sync, atomically (for example `docker create --name "$VOLUME"` up front, or another atomic primitive the script already relies on), so two runs started together cannot both pass. Cleanup removes only a container this run created, matched by the container id it got back, never by name alone.
2. **File replaced by a directory of the same name.** The sync must replace the mirror's file with the directory instead of failing on `mkdir -p` every run.
3. **Symlink-to-directory replaced by a real directory.** The sync must replace the stale symlink so the mirror equals the host tree.
4. **CLAUDE.md `--drop` wording.** `--drop` resolves the directory, so after a worktree is removed only `docker volume rm <name>` works (find the name with `--list`); say so, and say an app volume is dropped with `--app <dir> --drop`.
5. **Linux-host Mongo address.** Pass `--add-host host.docker.internal:host-gateway` to `docker run` (harmless under Docker Desktop) and note it in the script header.

Tests: reproduce 2 and 3 against the embedded sync locally (scratch trees) before and after; reason through 1 and probe it without a full build (e.g. `-- true` runs started together, after a warm volume). No new dependencies.
