---
name: cumulus-increment-probes
description: Review of #392 (ADR 0066 FieldUpdate.increment, commit b74f358) — no Blocking; how to review beside a running bin/check, what the tests pin, the unpinned double-increment arm
metadata:
  type: project
---

#392 (ADR 0066, `FieldUpdate.increment`, 2026-12-15) reviewed at b74f358,
before a PR existed: **no Blocking**, all 6 AC met.

**Why:** #400 (loves port) and #410 (`delete` reporting a removal) build on
this; reviews of those should know what is pinned.

- **Reviewing while the implementer's `bin/check` runs:** do not build.
  Read the gate log the caller is writing (find its path with `ps aux |
  grep bin/check`), and wait on it with a bash `until grep … || ! pgrep`
  loop. Grep `✔ Test "<display name>"` per new test to prove none skipped;
  display names differ from function names ("decrements" does not contain
  "ncrement").
- Another agent's `swift-test --filter ZZProbe` may be in the same
  worktree; it is not yours to stop.
- The overlap trap in `FieldUpdate.updateDocument` is kind-agnostic, so
  one `.increment` + `.set` exit test pins the new kind. Unpinned: two
  increments on one path. Without the trap the `Document` subscript makes
  the last one win silently (no server code 40), so that arm matters more
  than set+set.
- Issues in this repo carry no GitHub milestone; "filed against M4" means
  a box in `docs/issues/m4/README.md`. Do not flag `milestone: null`.
- Status-line pointer on an older accepted ADR ("extended by 00NN") is
  precedent (0054 did it to 0046), not an ADR edit to flag.

**How to apply:** for #400, check the decrement is guarded by #410's
removal report and that `lovesCount` is in `readonlyFields`. Related:
[[cumulus-update-all-batches-probes]], [[cumulus-exit-test-probes]].
