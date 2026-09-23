---
name: cumulus-adr-nits-declined
description: Review nits that ask to touch an accepted ADR (sample-comment paths, stale mentions, historical aliases) are declined in the plan, not edited — docs/adr/README.md forbids post-acceptance edits; record the decision in the PR body/closing comment instead
metadata:
  type: project
---

Reviewers periodically file "one-line touch-up" nits against accepted
ADRs (PR #53 review → #54: ADR 0006's `// config/routes.swift` sample
comment; #74: scrub alias mentions from ADR 0007). Both plans declined the
edit under `docs/adr/README.md` ("never edited after acceptance —
superseding decisions get new records") and satisfied the issue box by
stating the decision in the plan's Understanding and the PR body. An
`extends` record is reserved for real decisions, never for a sample path
or a comment.

**Why:** The #12 plan's own wording ("the comment becomes … no ADR
change") was misread by a reviewer as a promise to edit the ADR; without
a recorded rule the same nit would be re-litigated every cycle.

**How to apply:** When an issue's acceptance criteria include an ADR
wording nit, list the ADR under "Not touched" in Files to Touch, add an
explicit Non-Goal, and tell the implementer to note the decision in the
PR body. Related: [[cumulus-issue-overlap]], [[cumulus-project-shape]].
