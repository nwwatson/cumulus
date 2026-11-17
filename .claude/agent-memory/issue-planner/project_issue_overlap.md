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

**Hand-off chores (added 2026-09-23):** `kind:chore` issues filed from a
PR review to "hand X to #A / #B" are often half-closed by the time they
are planned — the receiving issue absorbed its half and left a comment on
the chore saying so ("#26's half of this is done"). Check
`gh issue view <n> --json comments` and the receiving issues' state
first; then plan only the orphaned half. When the receiving issue is
still open and unimplemented (e.g. a demo script), the closable form of
"consumer asserts against the doc" is: durable doc + code comments that
cite it + an issue comment on the consumer naming the anchors — not a
doc-reading test. Also: transcribe printed strings from `grep '\.print(\|say('`
on the source, never from the issue body — issue bodies abbreviate
suffixes and omit sibling lines.

**Review-filed chores (added 2026-09-23):** an issue filed from a review
nit often carries fewer shapes than the review line it cites (e.g. the
issue names one spelling, the review names two). Open the cited
`docs/reviews/…` line and plan against it, not the issue body; the reviewer
will check the review line.

**Follow-up boxes are pre-added (added 2026-09-24, #95):** when a plan's
amendment drafts a follow-up issue, it also tells the predecessor's
implementer to add the follow-up's `docs/issues/m<n>/README.md` box in
that PR — so by the time the follow-up is planned, its box already exists
(grep the number). The plan says "tick line N", never "add a box", or the
checklist gets a duplicate.

**Branch drift (added 2026-09-25, #104):** the automation cuts
`automated/issue-N-*` branches from wherever master was at the time, and
a sibling issue can merge while the planner runs (#103 landed four
commits after #104's branch was cut, replacing the `Database` typealias
the branch still had). Always `git fetch origin` and `git rev-list
--left-right --count HEAD...origin/master` first; when behind, plan
against `origin/master` (`git show origin/master:path`), quote master's
ledger line numbers, and make "rebase onto origin/master" step 0.

**App-page criteria on framework issues (added 2026-09-28, #29):** a
`kind:gap` criterion phrased as "the N Prose pages render X" cannot be met
in this repo — there is no Prose port in-tree (prose-swift is #120; the
pages are #123–#125). Say so in Understanding, name the port issue that
owns it, and plan the golden + compiled-corpus render proof of the *shape*
instead; never grow `Sources/CumulusFixtures` with Prose-shaped content
(its README growth rule forbids it).

**Predecessor amendments pull later steps forward (added 2026-10-07,
#117):** a PR-review amendment on the predecessor can land a step the ADR
assigned to a *later* issue (#116's review put `RUN App assets build` into
the generated Dockerfile, which ADR 0011 had assigned to #119). The next
issue in the chain can then turn that step into a regression (#117 makes a
missing Tailwind binary fatal ⇒ the image stops building). Before planning,
read the predecessor plan's "Amendment" sections and `git diff` its PR
against the ADR's issue assignments; when a criterion of yours breaks a
pulled-forward step, the minimal fix belongs in your plan (follow the ADR's
*decision*, note the moved *assignment* in Understanding and the PR body)
rather than waiting for the issue the ADR named.

**An accepted ADR is not an implemented one (added 2026-11-06, #126):**
a `needs-adr` gap issue can be closed by the `/design-api` PR that
accepts its ADR with no implementation issue ever filed (#118 → ADR 0012:
accepted 2026-09-24, zero code on master six weeks later — no
`XMLTemplate`, plugin still `.html`-only). The ledger ticks it "via
`/design-api` → ADR 000N" and nothing follows, unlike #101/#111 which
spawned #102/#104/#106 and #112–#114. Before planning any issue whose
"Blocked By" names a design issue, `grep -rn` the ADR's named types in
`Sources`/`Plugins`; if absent, the plan's first step is "file the
implementation issue (scope = the ADR's Consequences, reconciled with
later ADRs — e.g. 0020's type-named outputs) and stop".

**Earlier plans can live in issue comments (2026-11-17, #186):** the
pipeline may have posted a full plan as an issue comment in a previous run
without committing `docs/plans/issue-<n>.md`. Run `gh issue view <n> --json
comments` before designing. Treat such a plan as claims to re-probe, not
as settled: re-running #186's probes confirmed its design and also turned
up a silent-wrong-value case and a nested-type gap it had not found.
