---
description: Expand the current milestone's epic into drafted or filed GitHub issues
argument-hint: [milestone-number 0-6] [draft|file]
allowed-tools: Read, Write, Grep, Glob, Bash(gh:*), Bash(ls:*), Bash(git:*), Bash(echo:*), Bash(tr:*), Bash(head:*), Agent
model: fable
---

# Context

- Ladder & doctrine: @docs/PLAN.md
- PRD milestone detail: @docs/PRD.md
- Epics: !`gh issue list --label kind:epic --state all --json number,title,state 2>&1 || true`
- Open issues: !`gh issue list --state open --limit 200 --json number,title,labels 2>&1 | head -c 4000 || true`
- Repo labels: !`gh label list --limit 100 --json name -q '.[].name' 2>/dev/null | tr '\n' ' ' || true`
- Existing drafts: !`ls docs/issues/ 2>/dev/null || echo "NONE" || true`

# Task

Expand milestone M$0 into GitHub issues. Mode is `$1`; if `$1` is
blank, the mode is `draft`. If `$0` is not a milestone number 0–5, stop
and show usage: `/expand-milestone <0-6> [draft|file]`.

`draft` writes issue files to `docs/issues/m$0/` for review and files
nothing. `file` reads those drafts and creates the issues. Always run
`draft` first — editing a markdown file is cheaper than editing twenty
filed issues.

This command exists inside PLAN.md's doctrine: **only the current
milestone is expanded**. Issues written ahead of the port that reveals
them are stale guesses. Do not expand a milestone whose predecessor's
epic is still open unless the user explicitly says to — and if they do,
say in your report that the expansion is early.

## Sources for the issue list

In order of authority:

1. The milestone's epic (M$0's tracking issue in the ladder table of
   docs/PLAN.md) — its coarse checklist is the seed list.
2. docs/PRD.md §5's milestone description and acceptance line.
3. PLAN.md's "Standing risks" — pull in any risk whose milestone this is.

Survey the codebase (delegate to Explore if needed) before sizing
anything: an issue that rebuilds something already in Sources/ is a
wasted issue. Compare seed titles against open issues and the epic's
checklist — if it is already filed, skip it and say so. Never create a
duplicate.

## Labels

Use PLAN.md's taxonomy exactly: `area:*` (templates, odm, core, view,
queue, mail, assets, cli, ci, docs, port), `kind:*` (feature, api-design,
gap, risk, chore), `blocked`, `needs-adr` — plus the routing axis
`complexity:low|medium|high` (exactly one per issue). Create any missing
`complexity:*` label and report it; do not invent new areas.

Apply `needs-adr` to any issue that introduces new app-developer-facing
API (a template directive, an ODM capability, a queue feature) with no
accepted ADR in docs/adr/ covering it. `/implement-issue` refuses those
until `/design-api` has run — that is the point.

## Sizing rubric

Assign exactly one `complexity:` label. This is the same rubric
`/implement-issue` routes models on, so applying it loosely is what puts
a compiler codegen change on the small model.

**low** — one file or a few changing the same way; follows an existing
pattern in Sources/; the test is obvious from the change.

**medium** — several files; a new component on established patterns;
needs integration or golden coverage; some design latitude but the shape
is clear.

**high** — any of: template compiler codegen or syntax changes (golden
blast radius); ODM data migrations or index semantics; auth, sessions,
sanitization, or anything security-adjacent; concurrency/locking (queue
claiming); a new external integration; `breaking-change`; requirements
still ambiguous after reading the code. Between medium and high, choose
high — over-routing costs tokens, under-routing costs a bad migration.

## Issue body

Follow the repo issue template (.github/ISSUE_TEMPLATE/task.md) — PLAN.md's
issue anatomy, pickup-ready cold:

- **Milestone & why now** — the Prose need that pulls it (no named need,
  no issue)
- **App-developer API** — the code someone writes in the port, before
  implementation
- **Rails analogue / deliberate divergence**
- **## Acceptance Criteria** — observable, testable checkboxes covering
  failure paths, naming the tests that must exist (this exact heading is
  required; `/implement-issue` refuses to run without it)
- **Tests** — golden file, Mongo integration, generator-builds-output, or
  unit
- **Out of scope** — the anti-speculation fence

Write acceptance criteria a reviewer who has not read the PRD could
grade. "Works correctly" is not a criterion; "unterminated interpolation
produces a diagnostic naming the template line" is.

## Mode: draft

Write one file per issue to `docs/issues/m$0/<nn>-<kebab-title>.md`, in
dependency order, with a YAML header:

```
---
title: <issue title>
labels: [complexity:medium, area:templates, kind:feature]
depends_on: [01-earlier-draft-slug]
---
<body per the template above>
```

Also write (or update) the ledger `docs/issues/m$0/README.md` (no YAML
header — that marks it as not a draft). It must contain a
`## Progress — suggested order of work` checklist: one `- [ ]` box per
issue in dependency order, including already-filed issues (ticked `[x]` if
closed), then boxes for running the milestone demo, ticking the epic, and
expanding the next milestone. Drafts appear by slug until filed. This is
the checklist CLAUDE.md → Workflow says to tick as tasks complete.

Report a table of title / complexity / area / needs-adr / dependencies,
then stop. Tell the user to edit the drafts and re-run with `file`.

## Mode: file

1. Read every draft under `docs/issues/m$0/`.
2. Create issues in dependency order:
   `gh issue create --title "<title>" --body-file <path> --label <labels>`
3. Second pass: for each draft with `depends_on`, append a `## Blocked By`
   section with the real issue numbers via `gh issue edit`.
4. Update the M$0 epic: check off or link each filed issue on its
   checklist so the epic remains the index and re-runs stay idempotent.
   In the ledger's Progress checklist, replace each draft slug with its
   filed issue number (keep the order; never re-add a box that exists).
5. Report: filed issues as a table with numbers and URLs, the count per
   complexity, any `needs-adr` issues (those go to `/design-api` first),
   and any seed skipped as already filed.

Do not start work on any issue — that is `/implement-issue`, one issue at
a time, starting with a plan.
