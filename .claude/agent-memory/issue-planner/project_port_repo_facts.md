---
name: cumulus-port-repo-facts
description: Cross-repo facts for planning any area:port issue — where prose-swift and prose-rails sit, that prose-rails is a checkout of the public nwwatson/prose (was a plain copy before 2026-12-07), how `cumulus new --path` resolves (cwd-relative, then relativized) and why the issue-body spelling `--path ../cumulus` fails, that the main checkout (not a worktree) is the port's dependency, first-commit-before-build so Package.resolved stays out of it, tailwind rbenv shim line under `cumulus dev`
metadata:
  type: project
---

Established 2026-09-29 while planning #120 (prose-swift bootstrap).
Verify paths still exist before citing.

- Layout: `~/Projects/full-stack-vapor/{cumulus,prose-rails,prose-swift}`
  are siblings. `prose-rails` **is a git checkout of the public
  `nwwatson/prose`** as of 2026-12-07 (`master`, c176ff7); before that it
  was a plain copy, and older plans say so. Cite its SHA in a port plan.
  It is read-only for the port: an upstream bug goes to `nwwatson/prose`
  as an issue (public — describe Prose's code only). `prose-swift` (once #120 lands) consumes cumulus via
  `.package(name: "cumulus", path: "../cumulus")`, i.e. the **main
  checkout**, which must therefore be on `master` whenever the port is
  built; a worktree path there is ephemeral and wrong.
- `cumulus new <name> [--path <dir>]`: `name` is a path whose last
  component is the app name (dir and app name cannot differ);
  `--path` is validated **relative to the process cwd** (only
  `<dir>/Package.swift` exists) and then relativized from the
  destination into the manifest. Issue bodies that write
  `cd full-stack-vapor && cumulus new x --path ../cumulus` are wrong
  (resolves to `Projects/cumulus`); use absolute paths and grep the
  generated manifest for the exact `"../cumulus"` string.
- The CLI is not on PATH: `"$(swift build --package-path <cumulus>
  --show-bin-path)/cumulus"` (macOS: `.build/out/Products/Debug`).
  `bin/demo-m0` is the reference for driving `cumulus dev` from a script.
- Generated `.gitignore` does not ignore `Package.resolved`; the first
  build creates it. "Unmodified generated tree" commits must happen
  **before** `bin/setup`; the lockfile goes in the next commit.
- With `app/assets/tailwind/application.css` present, `cumulus dev` on
  this machine picks the rbenv `tailwindcss` shim from PATH and logs
  `tailwind exited (status N); continuing without it` — expected, not a
  generator defect.
- The generated `.github/workflows/ci.yml` is live the moment a repo is
  pushed to GitHub (cumulus's own CI is disabled by policy); creating a
  remote for a generated app is a separate decision to flag.
- The port repo is **never regenerated**; template changes are applied
  by hand, so commit messages there should carry the cumulus SHA they
  were generated from (the baseline for `git diff <sha> master --
  Sources/cumulus/AppTemplate`).

- **Template drift is pulled per owning issue, not all at once (verified
  2026-10-28):** as of #122 the port still had the #120-era template
  (no `app/javascript`, `vendor/`, `importmap.swift`, routes DSL, assets
  line). #123 pulls the view/asset half, #127 the deploy half
  (Dockerfile, compose, entrypoint, `/up`, `Entrypoint` exit path). Use
  `git diff --stat 81374178 origin/master -- Sources/cumulus/AppTemplate`
  for the exact list. prose-swift now has a GitHub remote
  (`nwwatson/prose-swift`), so its generated ci.yml is live on push.

**Why:** every M1 port issue (#121–#127) lands in prose-swift and the
planner for each needs the same invocation and layout facts; #120's
issue body had the `--path` spelling wrong.

**How to apply:** cite for any `area:port` plan, any plan that tells an
implementer to run `cumulus new`/`cumulus dev` by hand, and any change
to `Sources/cumulus/AppTemplate` (remember the port builds cumulus with
warnings-as-errors and applies template diffs by hand). Related:
[[cumulus-swiftpm-consumer-facts]], [[cumulus-process-and-watch-facts]].

**Added 2026-11-18 while planning #127 (seeds + M1 demo):**
- **Consuming an unmerged cumulus branch from the port:** the port's
  `path: "../cumulus"` is the main checkout and git refuses to check out a
  branch a worktree holds — use `git -C ../cumulus checkout --detach
  <branch>` (allowed), re-detach after each cumulus commit, restore
  `master` afterwards. Never edit the port's `Package.swift` to a worktree
  path. A worktree path IS fine as the Docker `--build-context cumulus=`.
- **Vapor's `app.directory.publicDirectory` is `Public/` (capital P)**;
  the apps serve lowercase `public/` from `workingDirectory + "public/"`.
  Any ADR/issue sketch writing `publicDirectory + "uploads/"` is wrong on
  Linux (ADR 0025's example has this erratum).
- As of 2026-11-18 the port still had the #120-era Dockerfile and no
  compose/entrypoint/`.dockerignore`/`HealthController`/`/up`; whichever
  issue first needs Docker there pays for the whole deploy-half pull.
- Demo docs live in cumulus (`docs/demos/m0.md`, `docs/demos/m1/`); the
  demo *script* for a port milestone lives in the port repo.
- prose-swift's local checkout can sit on a merged feature branch; `git
  checkout master && git pull --ff-only` before reading it.

**Added 2026-12-16 while planning #476 (retire the importer):**
- **Port issues run in per-issue sibling worktrees** (`prose-swift-<n>`,
  branch `issue-<n>-…`), several at once; the plain `prose-swift`
  checkout can be stale. `../cumulus` still resolves to the main cumulus
  checkout from any of them. To forecast collisions, read the siblings:
  `git -C ../prose-swift-<m> diff --name-only origin/master` plus
  `status --porcelain` (all were empty that day, so forecast from issue
  titles). Hot files every port issue touches: `README.md`,
  `app/config/configure.swift` (models list, commands, jobs),
  `Tests/AppTests/Support/*TestDatabase.swift`.
- **Deleting app code: grep the test target for its symbols first.**
  prose-swift's whole test harness was built on importer helpers
  (`ProseImporter.models`/`.counts`, `ImportDatabase.drop`,
  `ImportError.notConnected`) in 19 files the issue never named. An
  issue's "existing suite minus the deleted tests" is a claim to probe.
- **Scratch proof recipe for a port change (verified):** `git archive`
  cumulus HEAD and the prose-swift worktree HEAD into
  `<scratch>/w/{cumulus,prose-swift}` (keeps the `../cumulus` path dep);
  cold `swift build --build-tests` 195 s on macOS 6.4.4, incremental
  18 s; `swift test` 55 s for 520 tests against
  `docker run -d --rm -p 27476:27017 mongo:8` with
  `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27476/prose_swift_test`.
  Nothing listens on 27017 on this machine by default.
- **`db.mongo[name].drop()` compiles with only `import CumulusData`** and
  no MongoKitten dependency in the app's `Package.swift` (macOS 6.4.4;
  Linux 6.2.4 not probed). `Package.resolved` is unchanged by removing
  the direct dependency. The ODM has no bulk delete or collection drop,
  so test databases need that one escape-hatch call.
- The main cumulus checkout's `.build` can be stale against the SDK
  ("cannot load module … built with SDK macosx27.2 when using 27.3");
  a `swiftc -typecheck -I ../cumulus/.build/debug` probe then fails on
  the import. Do not rebuild a shared checkout; use the scratch recipe.
- `App --help` boots `configure`, so it needs a reachable Mongo
  (`MONGO_URL`).

## #471 amendment (2026-12-17): plans that wait on a framework gap

- When a gap a port plan carried is fixed, the port plan needs a step 0 that
  checks the shared `../cumulus` checkout holds the fix
  (`git -C ../cumulus merge-base --is-ancestor <merge> HEAD`) and stops if
  not; the coordinator moves that checkout, never the implementer.
- A per-issue prose-swift worktree with no commits falls behind fast
  (12 commits in two days here). Re-fetch on every amendment and plan a
  `merge --ff-only origin/master` before the build.
- `req.back(or:)` (ADR 0089) needs a `Host` header; the in-memory tester
  sends none. App tests add `Host` and `Referer` with `replaceOrAdd`
  (pattern: `backHeaders` in cumulus `RequestBackTests`); every "followed"
  case must assert a `Location` other than the fallback.
