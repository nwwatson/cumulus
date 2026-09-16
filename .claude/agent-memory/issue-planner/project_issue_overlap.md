---
name: cumulus-issue-overlap
description: M0 issue bodies were drafted before their predecessors landed, so later issues' acceptance criteria are often already satisfied on master — audit against the code before planning new work
metadata:
  type: project
---

The M0 issues (#2–#15) were all drafted at once on 2026-09-08, before any
of them was implemented, and each downstream plan (#14, #4) deliberately
absorbed criteria from the issues it unblocked to keep golden corpora
stable. Result: by the time an issue like #5 is planned, most of its
acceptance criteria and its "notes from expansion" (e.g. narrowing
`raw(String)`) are already done, sometimes more strictly than asked.

**Why:** Planning against the issue text alone would re-specify shipped
work, or worse, reopen a file a predecessor's plan fenced off (the #14 plan
fixed `HTMLBuffer` so #5 would never touch it).

**How to apply:** For every `area:templates`/`area:view` issue, start with
a criterion-by-criterion table: done on master (cite file + test) vs.
remaining. Read the predecessor plans in `docs/plans/` for explicit
hand-offs ("that is #N's decision") — those hand-offs, not the issue body,
are usually the real scope. Report complexity against the *remaining*
work, even when the label says otherwise. Related:
[[cumulus-view-runtime-contract]], [[cumulus-codegen-contract]].
