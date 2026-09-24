---
name: path-sensitive-analysis-in-plans
description: When a plan specifies any state carried through template control flow (scanner, context, counters), it must define the rule per runtime path across @if/@else/@for/@switch arms, not "in source order" — and for loops as a closure over ALL iteration counts, not one pass
metadata:
  type: feedback
---

A plan that threads state through the template AST must state what happens
at a directive: what is snapshotted, how each arm runs, how exits join, and
what an implicit "arm did not run" means for `@if`-without-`@else` and for
loops. **For loops the rule must be stated as a fixpoint/closure over every
iteration count** — "entry ∪ body(entry)" is only two of them. Either prove
the body is state-neutral (`body(entry) ⊆ entry` ⇒ post-loop == entry
exactly) or say what the analysis does when it cannot (the accepted answer
in this repo: poison the context with a never-clearing "unknown" path;
computing a real fixpoint needs a second scan-only walker and a cap, and
was rejected).

**Why:** Two review rounds on the same issue (#5, PR #40). Round 1: the plan
said `MarkupContext` is "fed every text run in source order" — built
faithfully, Blocking finding. Round 2: the amendment's loop rule reasoned
about one pass through the body; the reviewer's fuzz found an interpolation
*after* a non-neutral loop landing unquoted on iteration two. Both times the
review was explicit that the plan, not the implementer, was at fault.

**How to apply:** Any plan for #6 (`@layout`/`@children`), #7 (components),
or later template-compiler work that carries per-position state must include
a "control flow" paragraph with the fork/join rule per arm AND a loop
paragraph that names the closure, and pin at least one mismatched-arm test
and one two-iteration loop test. Set the acceptance bar as "no existing
golden moves" and give the implementer a mechanical `git status --porcelain`
check at the step most likely to move one. When the reviewer offers a fix
shape, check its claimed condition is actually equivalent to what it says
(e.g. "`!body ⊆ entry` is exactly 'not a fixpoint'" was an overstatement —
it is sufficient, not necessary).

**Join pins must be arm-order-insensitive (from the #94 review, 2026-09-24):**
a "disagreeing arms are refused" test whose *first* arm is the one in the
bad state is passed by the mutant `join = join ?? arm` (first arm wins).
Whenever a plan specifies a refusal that depends on a union of arm exits,
give the same pair in both orders (two `#expect(throws:)` in one test, the
shape the reviewer asked for) and add a mutant-probe step filtered to that
suite alone — running the whole file can hide it, because a sibling pin
whose first arm is the *legal* state (e.g. `switchArmsAreJoined`) fails the
same mutant by accident of ordering. Check the sibling before claiming it
is weak.
