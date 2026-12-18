---
name: gate-script-facts
description: Facts for planning changes to bin/check and other repo shell tooling — which docs paths tests read, fail-closed git idioms, how to test a bin script, sandbox rm guard
metadata:
  type: project
---

Verified 2026-12-17 while planning #565 (docs-only fast path), macOS
`/bin/bash` 3.2.57 and `swift:6.2-noble` (bash 5.2.21, git 2.43.0).

- **Which non-code paths the test suite reads.** Only `docs/cli/`
  (`db-prepare-output.md`, `dev-output.md`, both from
  `Tests/CumulusCLITests/NewCommandTests.swift` via `repoRoot`). Nothing
  under `.claude/`, not root `README.md` or `CLAUDE.md`. Re-grep
  `Tests/**/*.swift` for `"docs/` and `".claude/` before relying on this.
- **"Any Markdown is docs" is false here.** `Sources/cumulus/AppTemplate/README.md`
  is a bundled resource that generator tests pin; `Tests/**/README.md` sit
  beside goldens.
- **No docs checks exist** (no markdown lint, link check). Do not plan one
  unless an issue asks.
- **Two `bin/check` files.** The repo gate and
  `Sources/cumulus/AppTemplate/bin/check` (generated apps). An issue about
  "bin/check" means the first unless it says otherwise.
- **Fail-closed git idioms that worked.** `git merge-base origin/master HEAD`
  for the base; `git diff --name-only --no-renames "$base"` (working tree vs
  base) plus `--cached` plus `git ls-files --others --exclude-standard`;
  leave git's path quoting on so odd names start with `"` and match no
  allowlist pattern; `{ a && b && c; } | sort -u` inside `$( )` fails the
  assignment under `pipefail` when any git call fails.
- **Testing a bin script without a dry-run flag.** Copy the script into a
  throwaway repo, `git update-ref refs/remotes/origin/master HEAD` (no
  remote needed), and put a stub `swift` first on `PATH` that logs its
  arguments. The child environment must drop the script's own control
  variables (the outer gate may set them) and `GIT_DIR`/`GIT_WORK_TREE`/
  `GIT_INDEX_FILE`, and set `GIT_CONFIG_GLOBAL=/dev/null`,
  `GIT_CONFIG_NOSYSTEM=1`.
- **`bin/setup` calls `bin/check`** to verify a machine, so any
  skip-something mode in the gate needs `bin/setup` to opt out of it.
- **Planner sandbox:** `rm -rf` with a variable or `*` after a `cd` is
  refused by a safety check. In probes, make a fresh `mktemp -d` per case
  and never remove.

**Why:** the allowlist and carve-out in the gate depend on these facts, and
they go stale when a test starts reading a new docs path.
**How to apply:** for any plan touching `bin/`, the gate, or "skip when only
X changed" logic, start from this list and re-verify the first bullet.
See [[project_process_and_watch_facts]] for portable-shell facts and
[[project_fixture_and_test_facts]] for the subprocess helper rules.
