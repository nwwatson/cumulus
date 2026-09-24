---
name: cumulus-review-workflow
description: How reviews are requested and delivered in the cumulus repo — worktrees, report location, report-only stage, the PR-body follow-up check, and agent-memory files inside implementation PRs
metadata:
  type: project
---

Review requests arrive as: a git worktree under `.claude/worktrees/`, an issue
number whose acceptance criteria are the contract, and a plan under
`docs/plans/issue-N.md` that is explicitly context-only. Findings go wherever the request says —
`docs/reviews/issue-N-pr-M.md` in early reviews, the session scratchpad on PRs #39 and #46
— and the working tree must be left clean either way. Since #85 the
reviewer's operating constraints forbid writing report files at all: return
findings inline and tell the parent the conventional path
(`docs/reviews/issue-N-pr-M.md`) if they want to file it.

**Why:** `/implement-issue` runs plan → build → review as separate stages with
approval gates; the review stage reports and does not fix, so an edit at this
stage would jump a gate.

**How to apply:** never fix what you find, even trivially. If empirical
probing is needed (running the code under test), add a scratch file inside the
test target, run it, then delete it and confirm `git status` — a scratch test
in the real target is the only way to exercise `internal` types in this repo,
since `@testable import` is required. Verified working approach; the parent
agent asked for exactly this.

Two process checks that have produced findings:

- **"Follow-ups to file" in a PR body are usually not filed yet.** PR #46
  named a `Layouts.<Name>` follow-up that "blocks #10"; `gh issue list`
  showed nothing and `docs/issues/m0/README.md` had no box. CLAUDE.md wants a
  box for every follow-up filed against the milestone, so run `gh issue list
  --state open` against each named follow-up and report the gap as
  Should Fix.
- **`.claude/agent-memory/<agent>/*` changes inside an implementation PR are
  expected**, not a leak: the repo versions agent memory on purpose
  (`issue-planner/project_agent_memory_versioned.md`), and the planner's
  notes land in the same commit as `docs/plans/issue-N.md`. Judge them on
  accuracy against the code, not on presence.

- **Do not file nits that ask to edit an accepted ADR.** `docs/adr/README.md`
  says ADRs are never edited after acceptance; the #53 review's ADR 0006
  `config/routes.swift` nit became an AC box on #54 that PR #77 then had to
  decline on purpose (plans #54 and #74 both cite the rule; the planner now
  keeps `project_adr_nits_declined.md`). When such a box appears in an
  issue's AC, grade it "not met as written, accepted deviation" and ask for
  the decision in the closing comment — never Blocking.

- **Chores filed from a review line carry fewer shapes than the line.**
  #66's body named `(User?)`; the cited review line (`issue-35-pr-63-round-2.md`
  L132) named `(User?)` / `(Optional<User>)`. PR #88 (clean, 2026-09-23) did
  both. Always open the cited `docs/reviews/…` line and grade against its
  full set, not the issue body's abbreviation. When an AC says "document
  the miss OR extend detection", the doc route is the one the "out of
  scope: the contract itself" fence points at — do not push for the
  extension, and the pinning test row must assert the *current* value so
  a future "helpful" extension trips it.

Related: [[golden-review-verification]], [[cumulus-lexer-fragile-areas]],
[[cumulus-codegen-probes]].
