---
name: cumulus-deletion-chore-probes
description: Review of cumulus #476 (prose-swift#41 + cumulus#501, retire the Prose importer, no Blocking, 2026-12-16) — the checks that find what a deletion PR leaves behind and what a rebuilt fixture silently drops
metadata:
  type: project
---

#476 deleted prose-swift's importer, export script and their tests, moved the
test harness off importer helpers, and reworded PRD/PLAN in cumulus. No
Blocking; all findings were leftovers and one lost pin.

**Checks that found things:**
- The author's leftover search was symbol-shaped (`ProseImporter|…|#122`).
  Search the *concept* as well: `export`, `cutover`, `real content`, and
  `\bimport\b` with Swift `import X` lines filtered out. That found a doc
  comment citing "the M1 export" and three seed strings the symbol grep missed.
- When a test fixture is rebuilt by hand from a deleted data file, `git show
  origin/master:<fixture>` and diff the values field by field. The rebuilt
  feed/sitemap test turned `updated_at …26.999Z` into `.000Z`, dropping the
  only truncate-not-round pin for `<lastmod>`.
- For each "only the seeds write X today" comment, grep the field name in
  `app/` outside `app/views`; for "set by Y when A or B", grep Y's callers
  (the "or an admin creates a user" path did not exist).
- Replacement helpers: `git show origin/master:<old file>` beside the new
  helper settles "did any test change meaning" without a build.
- An "out of scope: changes beyond removing references to X" line puts
  removing those references *in* scope. A PR that cites it to defer them has
  read it backwards; also grep whether "tests may pin it" is true.

**Process traps seen:**
- Local worktree ahead of the pushed PR head after a master merge: GitHub
  says MERGEABLE (no textual conflict) while the pushed head would break
  master, because the newly merged PR used a deleted symbol. Compare `git
  rev-parse HEAD origin/<branch>` first and report it as a merge precondition.
- PR-body test counts go stale after such a merge.
- The requester may name a scratchpad path for the findings file; that
  overrides the "no report files" rule, as in [[cumulus-fresh-db-default-probes]].

**Why:** M5 port chores arrive as a prose-swift PR plus a cumulus docs PR,
on a shared machine where the reviewer should not rebuild.

**How to apply:** for any deletion or retirement PR, run the concept grep and
the old-fixture diff before reading comments one by one. Related:
[[cumulus-review-workflow]], [[cumulus-doc-contract-review]].

**Addendum (same review, after master's #39 was merged in mid-review):** a
comment of the form "only the seeds write X today" is true only until a
sibling port PR lands. The pages admin (#445) made `Page.swift`'s new comment
false between two reads of the same branch. After every master merge on a
port branch, re-run the writer grep for each "only … today" comment, and
re-check the pushed head (a second helper file needed the same symbol fix).
