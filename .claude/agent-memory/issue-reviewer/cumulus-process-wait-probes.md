---
name: cumulus-process-wait-probes
description: How PR #380 (issue #365, non-blocking swiftc wait in CompileFailTests / PublicTypeNameTests) was verified — standalone helper replica on macOS and swift:6.2-noble, the five behaviours to probe, and what #379 will need
metadata:
  type: project
---

PR #380 (issue #365, 2026-12-14) had no Blocking findings. It made
`CompileFailTests.swiftc` async (continuation resumed by
`terminationHandler`, stderr to a temp file), hoisted a per-line `Regex`
compile in `PublicTypeNameTests`, and marked both suites `.serialized`.

**Why:** #379 will apply the same helper to `SourceLocationTests` and the
CLI test helpers, and the review questions repeat.

**How to apply:** for any "wait for a child without blocking the pool" PR:

- **Replica probe, not an in-tree scratch test.** Copy the helper into
  `<scratchpad>/probe/main.swift` with the tool name and cwd as
  parameters, build with `swiftc -swift-version 6 -warnings-as-errors`,
  and run the same file in `swift:6.2-noble` (mount read-only, `cp` to
  `/w`). About 10 s per platform. Five cases, all passed on both:
  missing tool (`env` exits 127, so the skip trait reads false);
  `run()` failure via a non-existent `currentDirectoryURL` (throws once,
  no double resume trap); 1 MB of stderr (file, so no pipe deadlock);
  `kill -9 $$` (status 9, non-zero); 40 concurrent `sleep 1` with a
  10 ms ticker task (total about 1.04 s, ticker overshoot under 60 ms —
  the direct proof that pool threads are free).
- **Timing criterion:** `swift test --filter CumulusDataTests` three
  times and grep `refused host fails fast`; reviewer saw 0.19-0.29 s at
  load 4-12, target run 8.3-10.9 s, 361 tests, no skips. Grep
  `skipped` too: an async `.enabled` trait that read false would pass
  the gate silently.
- **Temp-file leak check:** `ls "$TMPDIR" | grep -c cumulus-swiftc-stderr`
  after a run must print 0.
- `.serialized` serializes inside one suite only; a comment saying "at
  most one compiler at a time" on one of two serialized suites is
  loose (two can run). Nit, not a finding.
- Not done by anyone on #380: the test target built and run in the
  Linux container (about 12 min). Linux is where the cross-target
  effect lives, so ask for it on #379.

Related: [[cumulus-database-boot-probes]], [[cumulus-codegen-probes]],
[[cumulus-dev-supervisor-probes]].
