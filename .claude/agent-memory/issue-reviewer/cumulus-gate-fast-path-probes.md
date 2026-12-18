---
name: cumulus-gate-fast-path-probes
description: PR #572 (#565, docs-only fast path in bin/check) no Blocking; the throwaway-repo probe loop, which inputs fail closed, and the two local opt-outs that slip through
metadata:
  type: project
---

PR #572 (issue #565, 2026-12-17): `bin/check` skips lint/build/test/soak
when every changed path against the merge base with `origin/master` is
`docs/**` (not `docs/cli/**`), `.claude/**`, root `CLAUDE.md` or
`README.md`. No Blocking. See also [[cumulus-gate-and-golden-mode-probes]]
and [[cumulus-bench-script-probes]] (stub-swift loop).

**Probe loop (under a minute, no build):** `git show <branch>:bin/check`
into a scratch dir; a `mk` shell function that seeds a repo (docs/a.md,
docs/cli/c.md, Sources/a.swift), sets `refs/remotes/origin/master`, and
branches; a stub `swift` on PATH appending to `swiftlog`. Export
`GIT_CONFIG_GLOBAL=/dev/null`. "swiftlog absent" = fast path, 4 lines =
full gate.

**Fails closed (verified):** renames either direction (`--no-renames`),
deletions, mode-only change, `git add -N`, nested untracked repo, leading
space dir, newline in a filename (git quotes it), unrelated histories,
corrupt `.git/index`, `CUMULUS_FULL_GATE=0`.

**Slips through (Non-blocking, local opt-outs only):** a source file in
`.git/info/exclude` or a global excludes file, and a tracked source under
`--assume-unchanged`. Neither can reach a PR.

**Why:** the next change to the allowlist or to the diff computation
should be re-probed with the same matrix, and a new test reader of
`docs/` or `.claude/` must extend the carve-out (CLAUDE.md rule).

**How to apply:** for any PR touching `bin/check`'s `docs_only`, rerun
the matrix and `git grep` Tests/Sources/Plugins/Package.swift for new
readers of `docs/` or `.claude/`. Unpinned at review time: a failing
`git diff` (only `ls-files` failure is stubbed), and the tripwire test
scans `Tests/` only. Also compare the PR body's quoted banner with what
the script prints; #572's body quoted a banner that did not exist.
