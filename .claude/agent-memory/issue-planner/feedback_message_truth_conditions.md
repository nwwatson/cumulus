---
name: message-truth-conditions
description: A diagnostic that names another construct or a direction ("move it up") must have its truth conditions enumerated per shape — a specific-but-false sentence or remedy is a review finding; prefer a destination-neutral remedy over a case split
metadata:
  type: feedback
---

When a plan pins a diagnostic string that *names a second construct* ("the
'@if' at 1:1 is closed", "opened at 2:3"), it must enumerate the inputs that
reach that message and state, per input, whether every clause is true and
whether the remedy it prescribes would actually fix the template. Where a
clause is false for some shape, fork into a case that says what is true rather
than falling back to the vague wording.

**Why:** Issue #35 / PR #63 round 1. The plan's `elseSeparatedFromIf` sentence
was false for `@if a {x} @else {y} @else {z}` (nothing is between them; the
chain is simply full), so the PR replaced a vague-but-true message with a
specific-and-false one — "the exact defect class this issue exists to remove",
and blocking. Neither falling back to the old vague case nor the new specific
case is automatically right: the old text ("no matching '@if'") was *also*
false there.

**How to apply:** For any `area:templates` (or any diagnostics) plan, add a
truth table — shape → verdict → "true?" — derived case-by-case from the enum
of things that can precede/enclose the construct and from every node-list
context, and say in the plan that it was derived, not sampled. Ask of each
message: is every clause checkable against the source, and does the remedy it
names work? Prefer a message that names no remedy over one that names a wrong
one. Related: [[cumulus-diagnostic-layering]], [[probe-language-claims]].

**Same rule for cross-doc citations (PR #79 review, finding 2):** a plan
step that says "link § X and § Y" is itself a truth claim — the implementer
copies it, and if only one section holds what the sentence attributes to
both, the doc over-cites. Before naming a section as the source of a fact,
open it and confirm the fact is there; also say *who produced* a number
(a PR's manual run vs an issue body's quoted range) rather than "N's runs".

**Direction words are remedies too (PR #140 review, Should-Fix 1):** a
message ending "move it up" / "add one above it" is a remedy claim per
shape. When one enum case folds several placements (above / after / nested)
into one message, run the doc comment's own list of shapes against the
direction word; if any shape needs the opposite direction, prefer a
destination-neutral remedy ("move it to just below '@layout(…)'") over
splitting the case — a split adds an associated value or a new case, and a
new case costs a new `diagnostic-*` fixture by the Goldens README rule.
Also: verify a reviewer's "nothing pins the sentence" against the test
file before planning a new pin — the pin may exist and simply hold the
wrong string, which changes the step from "add" to "update".
