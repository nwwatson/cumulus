---
name: cumulus-named-slot-probes
description: How PR #140 (#29 named slots, ADR 0009/0014) was verified — scratch-test input list, the real-module swiftc typecheck of generated shapes, ADR-claim mutants, and the two findings (fillOutOfPlace "move it up" misfire, unfiled fill-in-@if follow-up)
metadata:
  type: project
---

PR #140 (2026-09-28) for #29 was clean of Blocking findings; ADR 0009 was
already on master and the PR added ADR 0014 (`(name as Slot?)?.render`).

**Recipe that settled it in one pass.** A scratch `ZZScratchProbe` test in
`Tests/CumulusTemplatesTests` looping `TemplateCompiler(source:path:).compile()`
over neighbour inputs and writing each `r.swift` to `$SP/gen/` (pass the
scratchpad via an env var; `swift test` inherits it), then build the real
runtime module once (`swiftc -swift-version 6 -package-name cumulus
-emit-module -module-name CumulusView -parse-as-library … Sources/CumulusView/*.swift`)
and `swiftc -typecheck -warnings-as-errors -I out gen/X.swift models.swift`
with `models.swift` declaring `Layouts.Page: Layout { title; var head: Slot? =
nil; var sidebar: Slot? = nil; var children: Slot = .empty }` and `Card`.
ADR-claim mutants are two `sed`s on the generated file (`(head as
Slot?)?.render` → `self.head?.render` / `head?.render`); both must fail.

**Inputs worth keeping for the next slot/fill PR:** fill above `@layout`
(remedy wording), `@if a { @fill(h) { <Card> } }` (parser names the `@if`,
not the fill — filed as #141 after round 1), fill
inside fill, `@fill(head)\n{`, empty `@fill(head) {}`, nested forwarding
`@fill(head) { @slot(head) … }`, `@slot` in a component body and a `@switch`
arm, `@for head in heads { @slot(head) }`, `@fill (head) {` (space → prose +
text-brace interpolation, pre-existing), a slot name mentioned only inside a
string literal (`unusedSlot` errs to silence by design).

**Why:** the goldens covered the shapes the ADR names; every finding sat in
a neighbour (message remedy for one of three enumerated cases; a parse
error whose sentence names the wrong closer). `fillDiagnostics` runs after
the whole walk and the parser's `.fill` context pushes no `openBlocks`
entry, so parser messages near fills are the fragile area.

**Round 2 (9e50a83) was clean.** The fix was a direction-neutral remedy
("move it to just below '@layout(…)'") rather than a `belowLayout` split —
the right call when one enum case folds several placements, since a split
costs a new fixture by the Goldens README rule. Verifying a reword round
takes three things: grep the old phrase outside `docs/plans`, run the
golden suite with `CUMULUS_UPDATE_GOLDENS` unset (byte-for-byte proves the
regenerated file), and `ls` the fixture dir for stray stage files.

**How to apply:** on any PR touching `@slot`/`@fill`, `fillDiagnostics`,
`emitFills`, or `Parser.blockBody(opening:unclosed:)`. Receiving issues
(#124/#125) still spelled `@head { … }` at review time — check issue bodies
against the ADR's "replaces the sketch" sentence. Related:
[[cumulus-parser-diagnostic-wording]], [[cumulus-codegen-probes]],
[[cumulus-doc-contract-review]].
