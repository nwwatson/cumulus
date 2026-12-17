---
name: cumulus-delete-result-probes
description: Review of PR #416 (#410, ADR 0067 delete(on:) returns Bool) — one-connection "concurrency" tests, the multi-connection scratch probe, try? warning facts
metadata:
  type: project
---

PR #416 (#410, ADR 0067: `Model.delete(on:)` is `@discardableResult -> Bool`)
reviewed 2026-12-15: no Blocking.

- **Task-group "concurrent" tests on one `Database` are not a server race.**
  MongoKitten's cluster hands every command the same pooled connection
  (`Cluster.next(for:)`), and mongod serves one connection's commands in
  order. So `withThrowingTaskGroup` over one `db` only interleaves client
  side. The same holds for `IncrementIntegrationTests`' 200-task case.
  **Why:** an AC that says "two concurrent X" is met in letter but the
  test cannot fail for a server-side race.
  **How to apply:** run the scratch probe — N `TestDatabase.connect(to:)`
  databases, one task per connection, a few hundred rounds, print a
  histogram, `close()` each. For #416 it gave `[1: 200]` over 8
  connections in 0.5 s. Report the one-connection shape as Should Fix,
  not Blocking, when the probe is green.
- `try?` on a `@discardableResult` call still warns ("result of 'try?' is
  unused"); grep `try\?.*\.delete\(on` in `Sources`, `Tests` and the
  sibling `prose-swift` checkout. A site deferred to another issue should
  be written on that issue, not only in the ADR and PR body.
- "amended by NNNN" on an accepted ADR's status line plus a one-line
  pointer has precedent (0031, 0032, 0046, 0048, 0061, 0063); it is not a
  breach of "never edited after acceptance".

Related: [[cumulus-increment-probes]], [[cumulus-update-all-batches-probes]],
[[cumulus-review-workflow]].
