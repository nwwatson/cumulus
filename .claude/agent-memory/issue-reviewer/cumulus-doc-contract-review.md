---
name: cumulus-doc-contract-review
description: How to review "record the contract in a doc" chore PRs (PR #79 / #57 pattern) — byte-level literal diff recipe, the AC-on-another-open-issue problem, and the Closes-before-hand-off ordering trap
metadata:
  type: project
---

PR #79 (#57, `docs/cli/dev-output.md`) was clean; the pattern will recur
for every "hand X's strings/numbers to issue #N" chore.

**Verify literals mechanically, not by eye.** Python: extract every
backtick span from the doc, compare against the source string literals
with interpolations substituted (`\(elapsed)` → `<N.N>s`), and print the
non-ASCII code points on both sides (`unicodedata.name`). The repo's
printed strings carry U+2014 and U+2026, so "matches" must mean the same
code point, not a lookalike. Reassemble `+`-concatenated literals
(`DevRunner.startTailwind`) before comparing. Rounding claims about
`DevLoop.format`: compile the function standalone in the scratchpad and
feed boundary values (`.milliseconds(350)`, `1_050`, `1_999`).

**An AC that names another open issue's behaviour cannot be met in-repo.**
"#27 asserts against the documented lines" is a criterion on #27. Grade it
"not met, not meetable here", never Blocking, and ask for the binding to
be an *AC box added to the receiving issue's body*, not just a comment —
the receiving issue's reviewer grades boxes, and comments get skipped
when it is planned. Check `gh issue view <n> --json comments` first: the
implementer may already have posted.

**`Closes #N` + "comment after merge" is an ordering trap.** The PR body's
`Closes` auto-closes the chore on merge before the plan's post-merge
hand-off comment runs, so "close #N with a comment naming the hand-off"
lands on an already-closed issue. Flag it; suggest doing the hand-off
edit before merge.

Related: [[cumulus-review-workflow]], [[cumulus-dev-supervisor-probes]].
