---
name: cumulus-variant-builder-probes
description: Reviewing the VariantBuilder (vips child builds) — PR #532 ChildCommand replica probe, PR #542 slot probe, PR #551 purge-race stress probe and fake-vips record order
metadata:
  type: project
---

## PR #532 (#438)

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
- **Three design gaps left unfiled by the PR** (since filed: (1) and (2)
  as #535, fixed by PR #542; (3) as #536): (1) ADR 0084 G6's "no negative cache"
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

## PR #542 (#535)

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

## PR #551 (#536)

PR #551 (#536, ADR 0084 amended 2026-12-17: middleware refuses a variant
without its original, builder and purge each write-then-look, scratch in
`tmp/variants/` swept at `serve` boot) reviewed 2026-12-17: no Blocking.

**Why it was clean:** the look after the rename plus the purge's
unlink-then-list covers every interleaving, and the middleware rule covers
the instant between a builder's rename and its take-back.

**How to apply (next change to purge, the builder or `/uploads/`):**

- **Stress probe that mixes outcomes** (about 10 s through the gate):
  `ZZScratchProbe536`, `.serialized`, `.copy(milliseconds: 0/5/20/60)`,
  concurrency 8, 4 rounds x 30 stored PNGs x 2 variants x 2 requests in a
  row, one purge per image after `index * 37 % 600` ms. Assert: no key
  directory left, later GETs 404, `load == (0,0,0,0)`, `tmp/variants/`
  empty, no "could not be removed" log line. Purge delays under 250 ms give
  all 404s (a fake child takes longer than that under load): useless.
- **A request racing a purge can answer 500, not 404** (on master too, the
  original included): the middleware `stat`s, then Vapor's
  `asyncStreamFile` `stat`s again and throws `Abort(.internalServerError)`
  when the file went in between; if it goes after that, the body stream's
  `open` throws and VaporTesting records an Issue at the `sendRequest`
  line. The probe saw about 1 in 2,000 requests each way. Catch both in a
  probe or it traps on "shutdown not called".
- **Fake-vips record order** decides what a test may assert: `hangOn`
  writes `pids` in the prologue, before the `env` dump forks, and `count`
  after it; `hold` writes `count` before `pids`. So after `waitForPids`, a
  `count == N` read is safe with `hold` and racy with `hangOn`. Assert
  "no line names the other specs" instead.
- A timeout test that must act between the child's start and its timeout
  (purge, then expect a mapped outcome) is a wall-clock race at 1 s.

## PR #569 (#556, #557, #530 — flaky-test bundle)

Reviewed 2026-12-17 as a read-only code review (no build, no gate): one
Blocking, and it was formatting.

**Why:** test-only PRs that lengthen string literals or add a parameter
slip past the 110-column limit, and `bin/check` stops at
`swift format lint --strict` before any test runs.

**How to apply:**

- Run `swift format lint --strict <changed files>` on every PR, even when
  told not to build. It is read-only and takes seconds. Lint the
  `git show origin/master:<file>` copies with `--configuration
  .swift-format` to prove the warnings are new.
- Grading a "no child ran" filter over the fake's `count` file: it is
  sound only for specs not in `hangOn` (their child finishes and writes
  the line before the outcome returns). A positive filter
  (`contains(spec).isEmpty`) passes vacuously if the spec string drifts;
  the negated form fails loudly. Ask for a later `count == 1` on the same
  string when the test builds that variant afterwards.
- `count == N` after a `hangOn` child is the fault class; after `.hold`
  or an exited child it is fine.
