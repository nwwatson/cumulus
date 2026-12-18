---
name: cumulus-flaky-test-fix-probes
description: Reviewing "make a load-sensitive test wait on an event" PRs (#601 for #582/#583/#589/#592/#588) — what the added wait can and cannot fix, and the probes that showed it
metadata:
  type: project
---

PR #601 (2026-12-18, test-only, five flaky-test chores): one Blocking, on #583.

**The check that found it: ask whether the new wait can turn any old failing
run into a pass.** In `stopGivesUpOnAJobThatNeverReturns` the old read came
after `try await shutdown.value`, and `asyncShutdown` closes the app's Mongo
pool (`DatabaseConfiguration.connect` registers `setWithAsyncShutdown { close }`;
Vapor runs storage shutdown after the lifecycle handlers). The added wait is
on the "released to run again" warning, which needs the release acknowledged
through that pool. So acked-before-close already passed, and late-after-close
never logs the warning: the wait only makes the failure 60 s slower.

**Why:** the author could not reproduce the failure (load 6-24 against the
issue's 37-55), so "28/28 passed" proved nothing about the fix.

**How to apply:** for any "wait for X after shutdown" fix, find what shutdown
closes before trusting the wait. Probe: APFS clone to the scratchpad
(`cp -Rc`, remove the clone's `.git`), add
`await Task.detached { try? await Task.sleep(for: .seconds(2)) }.value` before
`store.release` in `WorkerLoop.releaseRunningJobs`, run the one test through
the gate wrapper. Full rebuild in the clone took about 8 minutes at load 8;
the test then failed at 60.9 s with "timed out … release was acknowledged".

Other things worth re-checking in this family:

- **A fake script's prologue runs for `--version` too.** In `.testing` the
  attachment middleware calls `builder.isAvailable()` (`vips --version`)
  before the first build, so a pid written in `FakeVips`'s prologue is first
  the version check's pid. `hangOn` filters on `$3` for this reason; `.hang`
  after #601 does not. A wait on the pid file then proves nothing about the
  build child.
- `passesCompleted` counts failed passes too, so "a pass finished" is not
  "the pass wrote its record"; #601's explicit record wait is right.
- Keepalive: the first one is written only after one full interval
  (`ServerSentEvents.serve`), so any keepalive in a window under 15 s proves
  the injected interval. Escalating windows are an accepted "longer bound".
- `#require(await eventually(...))` is the idiom for "a failed wait ends the
  test"; a bare `try await eventually` only records.
- Do not `git fetch` in the reviewed worktree; compare with `gh` or the
  refs already there.

Related: [[cumulus-queue-worker-probes]], [[cumulus-bounded-stop-probes]],
[[cumulus-queue-recurring-probes]].

**Round 2 (d7d890e): no Blocking.** The fix was a 2.8 s margin plus a branch
on the logged line (released, or "releasing it failed" with the record
either fully held or fully released). The author ran the delayed-release
mutant at 2 s and 5 s; a release on the closed pool fails quickly (test
ended at 5.26 s), not at the 30 s driver timeout. When a fix lengthens a
timing in a test, re-check every older ceiling in the same test against the
new minimum: here a 10 s `eventually` now sat over a 3 s floor.
