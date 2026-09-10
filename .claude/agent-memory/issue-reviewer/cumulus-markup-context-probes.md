---
name: cumulus-markup-context-probes
description: What to probe on CumulusTemplates changes that classify markup position (MarkupContext / attribute auto-quoting) — arm-join drift, loop fixpoint, the `<{ x }` mapping, CRLF; plus the differential-fuzz technique that finds join holes
metadata:
  type: project
---

Any codegen feature that decides output from "where in the HTML am I"
(`MarkupContext`, attribute auto-quoting, future component/slot emission)
must be probed *across directive arms and loop iterations*, not just along a
flat sibling list.

Confirmed instances (PR #40, issue #5, two review passes):

- **Linear context across arms (pass 1).** One `inout MarkupContext` fed
  through `@if`/`@else`/`@for` bodies made the post-directive state "what the
  last arm left". Fixed in `3ba9120` by a deduped set of scanner paths joined
  at arms; `state` reports `.ambiguous` when paths disagree. The path set is
  sound for `@if`/`@switch` (arms are finitely enumerated). Keeping paths
  separate by full scanner state (tagName, quote, closer progress) rather
  than collapsing to `State` is what makes `<script` vs `<div` correct.
- **Loop join is one iteration, not a fixpoint (pass 2).** `entry ∪ body(entry)`
  misses `body(body(entry))`. The `!body.isSubset(of: entry)` rule guards
  interpolations *inside* the body only. Reproduction:
  `@for i in xs { <!--><p x= }<!--{ y }-->` — 0/1 iterations comment, 2
  iterations `unquotedValue`. Any loop-join change: check the post-loop
  context is a fixpoint or poisoned when the body is not state-neutral.
  Beware `tagName` growth (`<x@for … { a }>`) — a naive fixpoint never
  converges; needs a cap.
- **`.tagOpen`/`.closingTagOpen` map to `.text`.** `<{ tag }>` emits `<` +
  escaped text = tag injection from an escaped `String`. Present since
  `aae62c1`; missed in pass 1. Check every partial-prefix scan state's
  `State` mapping, not only the arms.
- **`Character` vs `\r\n`.** Fixed in `3ba9120` (scalars). Still grep new
  scanners for `Character` comparisons against `"\n"`/`"\r"`.
- Capitalised tags (`<SCRIPT>`) never reach the scanner — lexed as
  components — so a unit row for them tests nothing reachable.

**Why:** the scanner only classifies *template* text, so every hole is an
author-mistake hole; the maintainer treats "silent rewrite" holes as
Blocking even for absurd templates because the `TemplateCodegen` header
promises "every runtime path".

**How to apply:** scratch-test the full pipeline
(`Parser(tokens: Lexer(source:).tokenize()).parse()` → `TemplateCodegen.emit()`)
with a list of adversarial sources. For join changes, run the differential
fuzz that found the loop hole: generate random templates from fragments
(`<a href=`, `"`, `'`, `>`, `<!--`, `-->`, `<script>`, `</script>`, `{ y }`,
`@if c { … } @else { … }`, `@for i in xs { … }`), parse the emitted
`buffer.raw`/`buffer.text`/`if`/`} else`/`for` lines into a tree, execute it
on random arm choices and 0–3 loop iterations, and check each `buffer.text`
with a fresh single-path `MarkupContext` on the concrete output — a hit is
`.tag`/`.attributeValueStart`/`.unquotedValue`. 40k templates run in well
under a minute; bias loops up (they are where the holes are). Filter with
`--filter <TypeName>`. Related: [[cumulus-codegen-probes]],
[[cumulus-lexer-fragile-areas]], [[cumulus-review-workflow]].
