---
name: cumulus-stop-budget-probes
description: How PR #372 (#345, generated app's 30 s stop budget, ADR 0040 §7 amendment) was reviewed — Vapor shutdown-order citations, the in-place grace mutant that works, and the health-check-only run that contradicts the ADR's mechanism sentence
metadata:
  type: project
---

PR #372 (#345, 2026-12-10): no Blocking. `stop_grace_period`,
`DevRunner.gracePeriod` and the README figures 15 → 30 s; worst case
2 + 8 + 2 + 10 = 22 s pinned through `Tests/CumulusCLITests/StopBudget.swift`.

**Why:** the criteria rest on an ADR's claims about Vapor's shutdown and on a
Docker transcript that takes about 8 minutes to reproduce.

**How to apply — on any later stop-timeout or shutdown-order PR:**

- **Vapor citations (4.122.1), re-check on a bump:** `Application.swift`
  `asyncShutdown()` runs lifecycle handlers, then `storage.asyncShutdown()`;
  `Storage` iterates a dictionary, so the order of storage shutdowns (HTTP
  server, database) is not defined, only "after the handlers".
  `HTTPServer.swift` `shutdown()` waits `shutdownTimeout`, default 10 s in
  four initialisers; the listener closes only when quiescing starts.
- **The in-place mutant was allowed here** (the request asked for it):
  copy the file to the scratchpad, `sed` the value, run
  `swift test --filter 'DevRunnerTests|NewCommandTests'` (about a minute,
  warm), copy back, `git diff --quiet`. 26 s failed three tests.
- **Read the control rows against the ADR's mechanism, not only the headline
  row.** The ADR blamed the compose health check for the in-flight request;
  the health-check-only run (P2) took 10.25 s with no `Could not stop HTTP
  server` line. Only the probe's held connection reached 22 s.
- **A probe's timing window is not the feature's.** "Needs SIGTERM within
  8 s of the outage" was true of one held request, not of an app with traffic.
- Provenance without a tree hash: compare source mtimes with the transcript's
  `date:` line and the commit time; `Config.StopTimeout` in the transcript
  proves the compose value that was probed.
- Recurred: untracked planner files from another issue sitting in the
  worktree. New this time: the follow-up (prose-swift#25) was filed and boxed.

Related: [[cumulus-bounded-stop-probes]], [[cumulus-jobs-under-dev-probes]],
[[cumulus-queue-claiming-risk-probes]].
