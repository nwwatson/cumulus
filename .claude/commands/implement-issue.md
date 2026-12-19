---
description: Run one GitHub issue through plan (Fable) -> implement (model-routed) -> review (Fable)
argument-hint: [issue-number] [plan|build|review|all]
allowed-tools: Bash(gh:*), Bash(git:*), Bash(swift:*), Bash(ls:*), Bash(echo:*), Read, Grep, Glob, Agent
---

# Context

- Issue: !`gh issue view $0 --json number,title,body,labels,url,state 2>&1 || true`
- Existing plan: !`ls -la docs/plans/issue-$0.md 2>/dev/null || echo "NO PLAN YET" || true`
- Current branch: !`git branch --show-current`
- Repo default branch: !`gh repo view --json defaultBranchRef -q .defaultBranchRef.name 2>&1 || true`

# Task

Run stage `$1` of the delivery pipeline for issue #$0. If `$1` is blank,
the stage is `plan`. If `$0` is not a plausible issue number — the Issue
context above shows a gh error such as `invalid issue format` (e.g. the
command was invoked as `/implement-issue build`) — stop immediately and
show usage: `/implement-issue <issue-number> [plan|build|review|all]`.
Do not guess which issue was meant.

Do not do the work yourself. Your job is routing, sequencing, and
recording. All substantive work is delegated to subagents.

## Preflight (every stage)

1. If the issue does not exist, is closed, or `gh` returned an error, stop
   and report. Do not guess an issue number.
2. **The ADR gate.** If the issue carries `needs-adr`, or it introduces
   new app-developer-facing API (template directive, ODM capability,
   queue/mail/asset surface) with no accepted ADR in docs/adr/ covering
   it, stop: `/design-api` runs first — that is CLAUDE.md's prime
   directive, DX before plumbing. Resume this pipeline only once the ADR
   is accepted and the label removed.
3. Read the labels. You need exactly one `complexity:` label. If there is
   none, or more than one, stop and ask which to apply. Do not pick one
   yourself and do not proceed with a default.
4. Confirm the issue body contains an `## Acceptance Criteria` section. If
   it does not, stop: the reviewer has nothing to review against. Offer to
   draft one for approval.

## Model routing table

All implementation is delegated to the `issue-implementer` agent
(`model: inherit`); the labels decide which **model** you pass as the
Task/Agent tool's per-invocation model parameter when delegating — that
parameter takes priority over the agent's frontmatter. This is a lookup,
not a judgment call — do not override it based on your own read of the
issue.

| Labels                                                                 | Model  |
| ---------------------------------------------------------------------- | ------ |
| `complexity:high`                                                       | opus   |
| `complexity:medium` + any of `area:templates`, `area:odm`, `breaking-change`, or anything auth/security-adjacent | opus   |
| `complexity:medium` (otherwise)                                         | sonnet |
| `complexity:low`                                                        | sonnet |

State the resolved model and the labels it came from before you delegate,
so the routing decision is visible in the transcript.

---

## Stage: plan

1. Delegate to the `issue-planner` subagent. Give it the issue number,
   title, body, and labels verbatim in the delegation prompt — the
   subagent starts with a fresh context window and cannot see this one.
2. When it returns, verify `docs/plans/issue-$0.md` exists and contains
   all of: Milestone, ADR Coverage, Files to Touch, Order of Operations,
   Test Strategy, Non-Goals, Complexity Assessment. If a section is
   missing, send the subagent back for it rather than filling it in
   yourself.
3. If the planner's Complexity Assessment disagrees with the issue's
   `complexity:` label, say so explicitly and ask whether to relabel with
   `gh issue edit $0 --remove-label <old> --add-label <new>`. The planner
   has read the code; the labeler had not. Do not relabel without a yes.
   The same applies if the planner reports missing ADR coverage: that is
   a `needs-adr` label and a stop, per the gate above.
4. Post the plan to the issue as a durable record:
   `gh issue comment $0 --body-file docs/plans/issue-$0.md`
5. Stop. Tell the user the plan is ready for approval and that
   `/implement-issue $0 build` runs the next stage. Do not continue.

## Stage: build

1. Refuse to run if `docs/plans/issue-$0.md` does not exist. The plan is
   the interface between stages; there is no implementing without one.
2. Create the branch from the default branch:
   `git checkout -b issue-$0-<short-kebab-slug-of-title>`
3. Delegate to `issue-implementer` with the model from the routing table.
   The agent works on this branch in this checkout — no worktree. In the
   delegation prompt, pass the plan file path, the issue number, and the
   acceptance criteria text. Instruct it to follow the plan exactly and
   to stop and report rather than improvise if the plan turns out to be
   wrong.
4. When it returns, run the gate yourself and report the results — do not
   delegate verification to the agent that wrote the code: `bin/check`
   (format lint, build with tests, test, or the docs-only fast path, which
   the report must name; the gate fails when MongoDB is unreachable; report a
   `CUMULUS_TEST_REQUIRE_MONGO=0` run as such).
5. Tick the issue's box in the milestone checklist
   (`docs/issues/m<n>/README.md`, CLAUDE.md → Workflow) as part of the
   commit, and add boxes for any follow-up issues filed along the way.
   Commit and open a draft PR linked to the issue; the body names the
   milestone the work serves (CLAUDE.md):
   `gh pr create --draft --title "<title>" --body "Closes #$0" --fill`
6. Stop. Report the PR URL and that `/implement-issue $0 review` is next.

## Stage: review

1. Resolve the PR for this issue: `gh pr list --search "$0" --json number,headRefName,url`
2. Delegate to the `issue-reviewer` subagent. Pass it the PR number, the
   acceptance criteria from the issue body, and the plan file path — in
   that order of authority. The contract is the acceptance criteria; the
   plan is context only.
3. Post its findings: `gh pr comment <pr> --body-file <reviewer output>`
4. Summarize the Blocking findings inline for the user. If there are
   none, say so plainly rather than manufacturing concerns.
5. Do not fix the findings in this stage. Fixing is a `build` re-run
   against an amended plan, so the change stays traceable to a plan.

## Stage: all

Only run this when the user has explicitly said the plan for this issue is
pre-approved, or the issue is labeled `complexity:low`. Run plan, then
build, then review, without stopping between them. Announce at the start
that you are skipping the approval gate and why.
