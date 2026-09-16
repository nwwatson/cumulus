---
name: spec-anchored-grammar
description: When a plan specifies a scanner/parser that approximates an external grammar (HTML tokenizer, URL, CSS…), anchor every state to the spec, set an independent oracle as the bar, and prove each permitted emission with the "escaped output plus surrounding literal" closure test — intuition-based soundness arguments cost #5 four review rounds
metadata:
  type: feedback
---

A plan that specifies a hand-written recogniser for an externally specified
language must (1) name, per state, the spec state(s) it models and the
transition out on every character class, (2) justify every collapse of
several spec states into one, (3) split a case wherever a collapse is where
a hole comes from, (4) say explicitly, per divergence, whether the plan
*refuses* (safe, costs false refusals) or *models* (exact, costs grammar),
(5) make an independent spec-compliant implementation the acceptance
bar — with exact commands and a "before" count the planner has actually
measured — not the recogniser's own unit tests, and (6) **for every state
in which a runtime value is emitted, write out the closure test: can the
escaped output *plus the literal text before and after it* complete a
closer or opener the scanner (which reads the interpolation as empty) does
not see?** "The escaper removes `>`" only proves the value cannot close a
comment *alone*; `-` + literal `>` does. If the answer depends on the
payload, refuse the state; do not model recovery against a payload.

**Why:** Issue #5 (PR #40): reviews 1–3 each found holes at the edge of
the previous fix, and Amendment 3 (spec-anchored, forked, oracle-gated)
was still wrong in its soundness argument — the implementer caught it at
the "pin the baseline" step, and the maintainer's verdict was to refuse
interpolation inside comments, `<script>` and CDATA outright ("more magic
than it's worth") rather than model sub-states. The oracle's *payload
alphabet* was also the reason the previous round could not have caught it
(one payload with no `-`/`!`/`]`); extending the alphabet found three more
classes (mid-closer `</tit{ x }`, exact-exit lures) in an hour.

**How to apply:** For any `area:templates` plan that classifies markup
position (#6 `@children` entry state, #7 component bodies, future
attribute/URL helpers): write the correspondence table into the plan *and*
require it in the type's doc comment; where the spec's next state depends
on state the recogniser cannot have (tree builder → foreign content,
scripting flag), **fork into both futures** over the path-set/join
machinery; decide ambiguity on the *emission* every path wants, not on
state names; write the per-state closure ledger; and when a region's inside
is refused, still model its *exit* exactly on literal text (an inexact exit
is a lure even with nothing interpolated inside). Run the oracle in
`tools/review/html5-oracle/` yourself while planning — a filtered
`swift test` plus html5lib takes under a minute — and commit the baseline
so the implementer reproduces numbers, not prose. Add payload characters
whenever a state is added. Related: [[path-sensitive-analysis-in-plans]],
[[cumulus-codegen-contract]].
