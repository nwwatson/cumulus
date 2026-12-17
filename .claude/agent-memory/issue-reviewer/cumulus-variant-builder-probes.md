---
name: cumulus-variant-builder-probes
description: Reviewing VariantBuilder (vips child builds) concurrency PRs — the grant-vs-expiry race probe, what the suite does not exercise, and doc places that go stale
metadata:
  type: project
---

PR #542 (#535, ADR 0084 amended 2026-12-16: 10 s slot-wait deadline, 10 min
timeout memory) reviewed 2026-12-16: no Blocking.

**Why it was clean:** every queue mutation (`acquireSlot`, `expire`,
`releaseSlot`) is actor-isolated and removes the waiter from `waiting`
before resuming it, so the continuation is resumed once; the timer `Task`
inherits the actor, so it cannot run before `withCheckedContinuation`'s body
has appended the waiter, even with a zero wait.

**How to apply (next builder PR, e.g. #536 on `runChild`):**

- The suite's slot tests only cover "all waiters expire" and "nobody waits".
  The grant-vs-expiry race near the deadline needs a scratch probe: a
  `ZZScratchProbe` suite in `Tests/CumulusCoreTests`, `.copy(milliseconds: 20)`
  fake, concurrency 2, 40 stored PNGs x 2 requests each, `slotWait` of
  0/1/20/40/80/160 ms, three rounds; assert every outcome is nil or
  `.slotWaitTimedOut`, `builder.load == (0, 0, 0, 0)`, and fake `count` lines
  == variant files on disk. Runs in about 1 s with
  `--filter "ZZScratchProbe535|VariantBuilderTests"` through the M5 gate.
  Under parallel test load a "20 ms" fake child takes well over 100 ms, so
  small waits build almost nothing; 160 ms is where grants and expiries mix.
- `rememberTimeout`'s expired-entry filter is behaviourally redundant with
  its soonest-first eviction (expired entries are the soonest); only
  `load.rememberedTimeouts` could observe it. A surviving mutant there is
  equivalent, not a test gap.
- Places that restate builder failure behaviour and go stale: the
  `docs/adr/README.md` index title for 0084 ("no negative cache"),
  `AttachmentMiddleware`'s type doc, `VariantBuilder`'s type doc, and
  `.claude/skills/cumulus-conventions/SKILL.md` (~line 1200).
- The reviewer's own constraints forbid report files even when the caller
  asks for `docs/reviews/pr-N.md`: return inline, name the path.

Related: [[cumulus-review-workflow]], [[cumulus-process-wait-probes]].
