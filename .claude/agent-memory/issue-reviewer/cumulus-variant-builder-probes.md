---
name: cumulus-variant-builder-probes
description: How PR #532 (issue #438, ADR 0084, the vips child-process variant builder) was reviewed — standalone ChildCommand replica probe, what held, and the three unfiled design gaps
metadata:
  type: project
---

PR #532 (issue #438, 2026-12-16) had no Blocking findings. It added
`ChildCommand` (Foundation `Process` + continuation + Dispatch timer +
`Mutex` tracker), the `VariantBuilder` actor (in-flight table, FIFO slots),
`VipsCommand`, `VariantBuildError`, and the boot refusal `vipsUnavailable`.

**Why:** #449/#450 build on this, and any later change to the child runner
or the builder repeats the same questions.

**How to apply:**

- **Replica probe, about 30 s, macOS only.** `ChildCommand.swift` is
  self-contained: copy it to the scratchpad beside a `@main` file, `swiftc
  -swift-version 6 -parse-as-library`. Rows that all behaved: 300
  concurrent `/bin/sleep 0.3` with timeouts 300-330 ms (226 exited / 74
  timedOut, no trap, no hang, so resume-exactly-once holds at the race);
  missing executable; unopenable stderr path; 2 MB of stderr; exact
  environment (`sh` adds `PWD`, `SHLVL`, `_`); `kill -9 $$`;
  `/dev/fd` count equal before and after (no descriptor leak).
- **The kill is by pid, not process group.** `sh -c "sleep 600; echo x"`
  times out and leaves the `sleep` orphaned. Harmless for real vips (no
  children); matters the day a wrapper script is the executable. Kill the
  orphan the probe leaves (`pgrep -fl "sleep 600"`).
- **Three design gaps left unfiled by the PR** (check whether they were
  filed before repeating them): (1) ADR 0084 G6's "no negative cache"
  evidence is a fast failure (0.06 s); a build that *times out* holds a
  slot 30 s per request, and two variants of one slow original hold both
  slots; (2) a request waiting for a slot has no deadline; (3) `purge`
  racing a build inside `removeItem` can leave a key directory holding
  only a variant, which `/uploads/` then serves (the on-disk check comes
  before the original check).
- **AC "gallery 800×600 / 1024×768"** is graded against ADR 0069's enum
  (`limit(width: 800)` only): the issue's override section makes the enum
  the contract, so the missing 1024 row is not a finding.
- `grep -i` with several alternations on `linux-tests.txt` printed
  nothing (non-ASCII test marks); read the file with `sed`/`tail` instead.
- Reviewer constraints forbid writing the report file even when the
  caller asks for `docs/reviews/pr-N.md`; return it inline and name the
  path. See [[cumulus-review-workflow]].

Related: [[cumulus-process-wait-probes]], [[cumulus-multipart-upload-probes]],
[[cumulus-milestone-demo-review]].
