---
name: cumulus-test-script-etxtbsy-probes
description: How PR #570 (issue #531, TestScript helper writing test scripts from a /bin/sh child to avoid ETXTBSY on Linux) was reviewed read-only — site grep, non-sites, shell-line checks, merge-tree overlap check
metadata:
  type: project
---

PR #570 (issue #531, 2026-12-17) had no Blocking findings in a read-only
review (no build allowed; the five Linux runs were pending a gate slot).
`TestScript.write`/`rewrite` in `Tests/CumulusTestSubprocess` write a script
through a `/bin/sh` child so the test process never holds a write descriptor
on an inode it execs.

**Why:** any later test that writes a script and runs it must use the helper,
and reviews of such tests repeat these checks.

**How to apply:**

- **Site grep on an exported tree** (`git archive <branch> Tests .swift-format
  | tar -x -C <scratch>`): `posixPermissions|0o7..|chmod|createFile(|#!/bin`,
  plus `copyItem` and every `Process()`/`TestSubprocess.run`/`ChildProcess`.
  Known non-sites (located, never run): `TailwindTests.executable(at:)` and
  `VipsCommandTests.findsVipsOnPath`. Binaries built by a `swift build` child
  are not sites.
- **Shell line facts:** `TestSubprocess.run` goes through `/usr/bin/env`, so a
  failed exec shows as status 126, not a throw; env stops parsing at the
  command, so `=`/`-` in later arguments is data. Contents as one argv string:
  NUL truncates silently, Linux caps one argument at 128 KB.
- **Opt-in stress tests:** check the stop flag is set in a `defer`; #570's was
  not, so a throw leaves spawn threads running for the rest of the process
  (Should Fix).
- **Overlap between two open PRs:** `git merge-tree --write-tree --name-only
  origin/A origin/B` prints the conflicted files without touching the
  worktree; `git show <tree>:<path> | grep -A20 '^<<<<<<<'` shows the hunks.
  #570 vs #569 conflicted in `AttachmentBootTests` and the M5 ledger
  (adjacent tick lines always conflict). A sync-to-async signature change
  makes a wrong resolution a compile error, which is worth saying.
- Lint a copy outside the repo with `--configuration .swift-format`.

Related: [[cumulus-process-wait-probes]], [[cumulus-variant-builder-probes]],
[[cumulus-source-scan-policy-probes]].
