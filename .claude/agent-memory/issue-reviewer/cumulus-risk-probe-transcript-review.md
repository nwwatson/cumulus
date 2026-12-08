---
name: cumulus-risk-probe-transcript-review
description: How PR #259 (issue #214, kind:risk index-migration probe — script + transcript + README, no Swift) was reviewed without running Docker; forensic checks that a transcript is the script's real output, and the recurring weak spots of probe write-ups
metadata:
  type: project
---

PR #259 (issue #214, 2026-12-07) had no Blocking: a bash probe, its
transcript and a README under `docs/demos/m2/index-migrations/`, gaps #257
and #258, a decision comment on #212. The reviewer was forbidden to run the
probe (20 min of Docker on a shared machine), so the review was forensic.

**Why:** `kind:risk` issues deliver a transcript, not code. The contract is
"the README says only what the transcript shows, and the gap issues say only
what the transcript and the code show".

**How to apply — checks that worked without running anything:**

- **Transcript authenticity.** (1) `mongosh` ObjectIds printed in the
  transcript carry a timestamp: `date -u -r $((16#<first 8 hex>))` must fall
  between the neighbouring `logs --since` stamps. (2) `diff -u` headers of
  `git archive`d trees show the archived commit's commit time as mtime —
  compare with `git -C <repo> log -1 --format=%ci <sha>` (read-only). (3)
  `stat` the script and transcript: script mtime before the header's date
  line, transcript mtime at the last stamp. (4) Walk the script top to
  bottom against the transcript's section order.
- **Report-line order is derivable** from `IndexReport.lines` in
  `Sources/CumulusData/IndexPreparer.swift`: per collection drops, creates,
  conflicts, undeclared; then error + "stopped at"; then the conflict
  summary; then dropped/created counts. Any transcript order can be checked
  against that.
- **Verify every side deliverable with `gh`**: the decision comment by id
  (`gh api repos/<o>/<r>/issues/comments/<id>`), epic notes, labels of each
  filed gap, ledger boxes. Plans name the wrong epic sometimes (#214's plan
  said #20; the TTL cache-store item is on #21).

**Weak spots found, likely to recur in probe write-ups:**

- **A claim proven for one scenario is stated generally.** `up -d --wait`
  "does notice" was run only for the instant conflict case; the app service
  has no healthcheck, so `--wait` accepts a container that is still running
  at its poll. A slow failing index build would pass it.
- **The gap issue says "following the generated README" but the probe ran a
  different command.** The template README documents attached `docker
  compose up`; the probe ran `up -d`. Check the documented command before
  accepting "the operator cannot predict this".
- **A failure scenario with no recorded recovery** gets an inferred one
  ("until the data is fixed by hand"). Ask whether redeploying the previous
  image is a second way out; here plain `db prepare` from the old image
  would recreate the dropped index.
- **Planner memory shipped in the PR keeps the plan's pre-run beliefs**
  (wrong epic, "not build-verified") after the run corrected them.

`bin/check` reads nothing under `docs/demos/`, `docs/issues/` or
`.claude/agent-memory/`, so a docs-and-script PR does not need the gate
re-run to be judged. Related: [[cumulus-deploy-template-probes]],
[[cumulus-dev-supervisor-probes]], [[cumulus-doc-contract-review]],
[[cumulus-review-workflow]].
