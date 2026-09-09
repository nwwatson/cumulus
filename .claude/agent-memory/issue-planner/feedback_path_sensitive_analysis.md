---
name: path-sensitive-analysis-in-plans
description: When a plan specifies any state carried through template control flow (scanner, context, counters), it must define the rule per runtime path across @if/@else/@for/@switch arms, not "in source order"
metadata:
  type: feedback
---

A plan that threads state through the template AST must state what happens
at a directive: what is snapshotted, how each arm runs, how exits join, and
what an implicit "arm did not run" means for `@if`-without-`@else` and for
loops (including iteration two entering in iteration one's exit state).

**Why:** The issue #5 plan said `MarkupContext` is "fed every text run in
source order through directive bodies and `@else` arms alike". That was
built faithfully and produced a Blocking review finding (an unquoted
attribute value on the arm the scanner did not "see"). The review was
explicit that the plan, not the implementer, was at fault.

**How to apply:** Any plan for #6 (`@layout`/`@children`), #7 (components),
or later template-compiler work that carries per-position state must
include a "control flow" paragraph with the fork/join rule and pin at least
one mismatched-arm test. Also: set the acceptance bar as "no existing golden
moves" and give the implementer a mechanical `git status` check at the step
most likely to move one.
