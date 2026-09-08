---
title: "CI: workflow triggers on `main` but the repository's default branch is `master`"
labels: [complexity:low, area:ci, kind:chore]
depends_on: []
---
## Milestone & why now
M0. The epic's acceptance line ends with "CI green on lint, macOS, and
Linux+Mongo", and CLAUDE.md, PLAN.md, PRD §7 and WORKFLOW.md all assume CI
gates every merge. It does not: `.github/workflows/ci.yml` triggers on
`push`/`pull_request` to `main`, the repository's default branch is
`master` (`gh repo view`), and `gh run list` shows **zero** workflow runs
in the repo's history. Every M0 PR would merge ungated. This is the
cheapest issue in the milestone and it should land before any other one
opens a PR.

## App-developer API
None — repository tooling. The only "API" is the branch name every
document and the generated app's CI workflow (#12) refer to.

## Rails analogue / deliberate divergence
None.

## Acceptance Criteria
- [ ] One canonical default-branch name is chosen and recorded in the
      issue. Recommended: rename `master` → `main` (`git branch -m`,
      `gh repo edit --default-branch main`, update worktrees) because
      `main` is what PRD §7, CLAUDE.md, PLAN.md, WORKFLOW.md and `ci.yml`
      already say — one rename beats four doc edits. If `master` is kept
      instead, all five of those files are updated in the same PR.
- [ ] After the change, opening a PR against the default branch starts all
      three jobs (`lint`, `test-linux`, `test-macos`), and
      `gh run list --limit 1` shows a completed run on the default branch.
- [ ] Branch protection on the default branch requires those three checks
      (PRD §7: "protected even solo").
- [ ] The `test-macos` Xcode-selection step and the `swift:6.2-noble`
      container both actually build the current package — this is the
      first time the pipeline runs, so the first green run is itself a
      criterion, not an assumption.
- [ ] `docs/WORKFLOW.md`'s pipeline diagram and PLAN.md mention which
      branch PRs target, matching reality.

## Tests
CI itself: the first green run on the default branch closes this.

## Out of scope
New jobs, the golden-drift step (#15), tools-version alignment (#15),
caching improvements. No SwiftLint (PRD §7).
