---
name: cumulus-port-repo-facts
description: Cross-repo facts for planning any area:port issue — where prose-swift and prose-rails sit, that prose-rails is not a git repo, how `cumulus new --path` resolves (cwd-relative, then relativized) and why the issue-body spelling `--path ../cumulus` fails, that the main checkout (not a worktree) is the port's dependency, first-commit-before-build so Package.resolved stays out of it, tailwind rbenv shim line under `cumulus dev`
metadata:
  type: project
---

Established 2026-09-29 while planning #120 (prose-swift bootstrap).
Verify paths still exist before citing.

- Layout: `~/Projects/full-stack-vapor/{cumulus,prose-rails,prose-swift}`
  are siblings. `prose-rails` is a **plain copy, not a git repository**
  (`git log` there fails) — plans must not propose `git -C prose-rails`
  anything. `prose-swift` (once #120 lands) consumes cumulus via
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
