---
name: cumulus-line-trimmer-probes
description: What was verified on PR #175 (#173 PR B, TemplateFormat + LineTrimmer + non-HTML codegen) and the scratch probes that proved the trimmer's position arithmetic and the .txt no-markup path — reuse on any PR touching LineTrimmer, TemplateFormat or the golden harness's primary discovery
metadata:
  type: project
---

PR #175 (issue #173, PR B of A→B→C, reviewed 2026-11-06) was clean: no
Blocking findings. 421/34/8 tests in the three bundles, zero HTML golden
churn (only `diagnostic-interpolation-in-comment` wording + READMEs), the
three `CompiledGoldens/*.swift` copies `cmp`-identical, swift-format lint
clean on every changed Swift file, no new `import` in CumulusTemplates.

**Why these probes matter (the trimmer is position arithmetic, the
recurring defect class — see [[cumulus-position-arithmetic]]):**

- `LineTrimmer` recomputes only *text* token positions (`line+1`, col 1,
  `offset + leading`); directive/interpolation/`@children` tokens keep the
  Cursor's positions, so every diagnostic after a trimmed region is
  unaffected by construction. Proved with a scratch `ZZScratchProbe`:
  parser error (`@else` separated by content) at 5:5 and codegen
  `htmlOnlyConstruct` at 5:3 after two trimmed lines, both with correct
  carets through `Diagnostic.render`.
- `offset` is a `Character` count (SourcePosition.swift L19), so `\r\n`
  advances it by one — PR body "deviation 2" is correct, not a bug. A lone
  `\r` is not a line break for `Cursor` either, so the trimmer treating it
  as content is consistent.
- Cuts are decided against the *untrimmed* stream, so a `"\n"` shared by
  two consecutive directive lines gets `leading` from the first group and
  `trailing` from the second and empties cleanly; `cutBefore`/`cutAfter`
  cannot overlap (one consumes spaces after the last LB, the other spaces
  + the first LB). Tabs, `@switch/@case/@default`, `}\t@else {`, a
  header with trailing spaces at EOF, and `   @if` at file start all
  verified.
- A spaces-only line inside a block (`@if x {\n  \n}`) survives as
  `"  \n"` — that is the author's blank line, per ADR 0012 rule 2.
- `.txt` never scans `MarkupContext`: `<script>{ x }</script> <!-- { y }
  -->` in a `.txt` compiles with zero errors (probe 10).
- The `.rss` prolog interpolation gives the same `interpolationInComment`
  2:31 as the `.xml` golden — the scanner is format-blind for XML.
- A refused `<Card>` body is not walked (a `@fill` inside it yields one
  error, not two); `warnings()` is empty for every non-HTML case.

**Traps:** the scratch probe's own `"}\t@else {"` input is an
`unmatchedClosingBrace` — give the probe a real `@if` first. `swift test`
runs must be sequential (`.build/.lock`). PR C still owes: plugin
stem-collision diagnostic, fixtures, SKILL.md, the m1 ledger tick, and
the Linux re-check of PR A's compile-fail wording.

Related: [[cumulus-nonhtml-buffer-probes]], [[golden-review-verification]],
[[cumulus-lexer-fragile-areas]].
