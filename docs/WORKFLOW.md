# Cumulus — the working loop

How a feature travels from PRD to merged PR using the repo's commands and
agents. [PRD.md](PRD.md) says *what*, [PLAN.md](PLAN.md) says *how work is
organised*, [CLAUDE.md](../CLAUDE.md) sets the rules; this file is the
operator's runbook. Commands live in `.claude/commands/`, agents in
`.claude/agents/`.

## The pipeline at a glance

```
PRD §5 milestone ladder (M0–M5, epics #17–#22)
        │
        ▼
/expand-milestone <n>          expand the CURRENT milestone's epic
   draft → edit drafts → file        into issues (only the current one)
        │
        ▼                      ┌─ issue has needs-adr / new API surface?
per issue:                     │
/design-api <feature> ◄────────┘   DX before plumbing → accepted ADR
        │
        ▼
/implement-issue <n> plan      issue-planner (Fable) writes docs/plans/issue-<n>.md
        │   ← you approve the plan (posted to the issue)
        ▼
/implement-issue <n> build     issue-implementer (opus/sonnet by routing table)
        │                      → branch, code, tests, draft PR
        ▼
/implement-issue <n> review    issue-reviewer (Fable) grades against
        │                      acceptance criteria; findings on the PR
        ▼
fix = amended plan + build re-run · merge when CI green · epic checkbox ticked
```

Hand-work outside the pipeline uses the craft commands directly:
`/tdd` for a red-green loop, `/golden` for template-compiler cases,
`/port` for translating a Prose Ruby file, `/preflight` before any commit.

## Which command, when

| Situation | Command |
|---|---|
| A milestone just closed; the next epic is coarse | `/expand-milestone <n> draft`, edit drafts, then `file` |
| An issue introduces new app-developer API (or wears `needs-adr`) | `/design-api <feature>` — lands the ADR, unblocks the pipeline |
| Starting any filed issue | `/implement-issue <n>` (plan is the default stage) |
| Plan approved | `/implement-issue <n> build` |
| Draft PR open | `/implement-issue <n> review` |
| Trivial issue, plan pre-approved or `complexity:low` | `/implement-issue <n> all` |
| Exploratory/manual coding in a session | `/tdd <feature>`; `/golden <case>` for compiler behavior |
| Bringing a Prose file across | `/port <path> survey` to census and file the gaps; `/port <path> execute` once nothing blocks |
| About to commit anything | `/preflight` |

## A milestone, start to finish

1. **Open the milestone.** Predecessor epic closed? Run
   `/expand-milestone <n> draft`. Read the draft table it reports —
   complexity routing and `needs-adr` flags are decided here, so this is
   the review that matters. Edit `docs/issues/m<n>/*.md`, then
   `/expand-milestone <n> file`.
2. **Burn down ADRs first.** Every issue filed with `needs-adr` gets a
   `/design-api` session before anything else — batching the design work
   up front keeps build stages unblocked all milestone. Each session ends
   with an accepted `docs/adr/NNNN` and the label removed.
3. **Work issues one at a time,** dependency order:
   `plan` → approve → `build` → `review` → fix-or-merge. Approval between
   stages is deliberate; skip it only via `all` on low-complexity issues.
   Review findings never get fixed in the review stage — amend the plan,
   re-run `build`, so the diff stays traceable.
4. **Port-driven pull.** For app-facing milestones (M1+), start from the
   Prose side with `/port <file> survey` — it censuses the gaps, files
   them (`kind:gap`, `needs-adr` where the API is new), and returns
   BLOCKED or CLEAR. Blocking gaps run through `/design-api` and
   `/implement-issue`; then `/port <file> execute` writes the port. App
   code never contains framework workarounds.
5. **Close the milestone** when its epic's acceptance line (PRD §5) demos:
   run the demo script (`bin/demo-m0`; the by-hand walkthrough is
   `docs/demos/m0.md`), paste its macOS and Linux output on the epic, tick
   the epic, and only then expand the next one.

## Rules the loop enforces (so you don't have to remember them)

- **No plan, no build; no acceptance criteria, no review.**
  `/implement-issue` refuses rather than improvises.
- **Exactly one `complexity:` label** — it routes the model
  (opus for `high`, or `medium` touching templates/odm/security/breaking
  changes; sonnet otherwise). Disagreements between planner and label get
  surfaced, not silently resolved.
- **ADR gate:** new public API without an accepted ADR stops the pipeline.
- **Verification never belongs to the author** — the orchestrator re-runs
  format/build/test after the implementer; the reviewer grades the
  acceptance criteria, not the plan.
- **Only the current milestone is expanded.** Future issues written today
  are stale guesses (PLAN.md).

## Worked example

M0 issue "Parser: @if/@for directive blocks" (`area:templates`,
`complexity:high`, `needs-adr` — new syntax surface):

```
/design-api directive blocks        → ADR 0004 accepted, label removed
/implement-issue 23                 → plan posted to issue; you read it,
                                      reply "approved"
/implement-issue 23 build           → routed to opus (high), branch
                                      issue-23-directive-blocks, goldens
                                      added via the plan's test strategy,
                                      draft PR opened
/implement-issue 23 review          → reviewer flags a Blocking: no golden
                                      for unterminated @if diagnostics
(amend plan, /implement-issue 23 build)  → gap covered, re-review clean
merge → tick the checkbox on epic #17
```
