---
name: spec-anchored-grammar
description: When a plan specifies a scanner/parser that approximates an external grammar (HTML tokenizer, URL, CSS…), anchor every state to the spec's named state in a table and set an independent oracle as the acceptance bar — intuition-based grammars needed three review rounds on #5
metadata:
  type: feedback
---

A plan that specifies a hand-written recogniser for an externally specified
language must (1) name, per state, the spec state(s) it models and the
transition out on every character class, (2) justify every collapse of
several spec states into one, (3) split a case wherever a collapse is where
a hole comes from, (4) say explicitly, per divergence, whether the plan
*refuses* (safe, costs false refusals) or *models* (exact, costs grammar),
and (5) make an independent spec-compliant implementation the acceptance
bar — with exact commands and a "before" count — not the recogniser's own
unit tests.

**Why:** Issue #5 (PR #40): `MarkupContext` was written as "enough HTML to
tell an attribute value from text". Reviews 1–3 each found holes at the
edge of the previous fix (arm join, loop fixpoint, `<{ tag }>`, then four
tokenizer-grammar classes), and anchoring to WHATWG §13.2.5 in Amendment 3
surfaced five *more* of the same class the reviewer's fuzz could not reach
(foreign-content `<svg><script>`, RCDATA `<textarea>`/`<title>`,
script-data double escaping, CDATA, non-appropriate end tags). The
maintainer's verdict was that per-case patching is the root failure, not
any single hole. html5lib as oracle found everything the scanner's own
tests missed.

**How to apply:** For any `area:templates` plan that classifies markup
position (#6 `@children` entry state, #7 component bodies, future
attribute/URL helpers): write the correspondence table into the plan *and*
require it in the type's doc comment; where the spec's next state depends
on state the recogniser cannot have (HTML tree builder → foreign content,
scripting flag), plan a **fork into both futures** over the existing
path-set/join machinery rather than tracking the missing state; decide
ambiguity on the *emission* every path wants, not on state names, or
legitimate `<title>{ x }</title>` shapes get refused. Point the acceptance
step at `tools/review/html5-oracle/` (see [[cumulus-codegen-contract]]).
Check the reviewer's suggested transitions against the spec too — pass 3's
`</` + `<` suggestion contradicted the spec and its own reproduction.
Related: [[path-sensitive-analysis-in-plans]].
