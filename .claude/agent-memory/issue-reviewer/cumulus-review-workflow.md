---
name: cumulus-review-workflow
description: How reviews are requested and delivered in the cumulus repo — worktrees, report location, report-only stage
metadata:
  type: project
---

Review requests arrive as: a git worktree under `.claude/worktrees/`, an issue
number whose acceptance criteria are the contract, and a plan under
`docs/plans/issue-N.md` that is explicitly context-only. Findings go wherever the request says —
`docs/reviews/issue-N-pr-M.md` in early reviews, the session scratchpad on PR #39
— and the working tree must be left clean either way.

**Why:** `/implement-issue` runs plan → build → review as separate stages with
approval gates; the review stage reports and does not fix, so an edit at this
stage would jump a gate.

**How to apply:** never fix what you find, even trivially. If empirical
probing is needed (running the code under test), add a scratch file inside the
test target, run it, then delete it and confirm `git status` — a scratch test
in the real target is the only way to exercise `internal` types in this repo,
since `@testable import` is required. Verified working approach; the parent
agent asked for exactly this. Related: [[golden-review-verification]],
[[cumulus-lexer-fragile-areas]].
