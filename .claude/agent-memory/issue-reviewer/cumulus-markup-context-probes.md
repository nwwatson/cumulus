---
name: cumulus-markup-context-probes
description: What to probe on CumulusTemplates changes that classify markup position (MarkupContext / attribute auto-quoting) — directive-arm state drift and CRLF grapheme comparisons were the findings on PR #40
metadata:
  type: project
---

Any codegen feature that decides output from "where in the HTML am I"
(`MarkupContext`, attribute auto-quoting, future component/slot emission)
must be probed *across directive arms*, not just along a flat sibling list.

Confirmed instances (PR #40, issue #5):

- **Linear context across arms.** `TemplateCodegen` fed one `inout
  MarkupContext` through `@if`/`@else`/`@for` bodies in source order, so the
  post-directive state was "what the last arm left". `<a @if x { href="a/
  }@else{ href=/b/ }{ path }">` compiled silently and emitted `path` as an
  unquoted attribute value in the else arm. The plan explicitly chose the
  linear feed ("a tag can straddle an @if"), so following the plan produced
  the hole. Probe: arms that end in different states, an `@if` with no
  `@else` (implicit empty arm), and a `@for` body that is not state-neutral
  (run it twice in your head).
- **`Character` vs `\r\n`.** Whitespace/delimiter checks written as
  `first == "\n" || first == "\r"` fail on CRLF input because Swift folds
  `\r\n` into one grapheme. The lexer accepts CRLF, so this is reachable and
  gives false diagnostics on ordinary multi-line tags. Grep new scanners for
  `Character` comparisons against `"\n"`/`"\r"` and probe with `\r\n`.
- Capitalised tags (`<SCRIPT>`) never reach the scanner — the lexer lexes
  them as components — so a unit-test row for them tests nothing the
  pipeline can produce.

**Why:** the scanner only classifies *template* text, so every hole is an
author-mistake hole; the diagnostics exist precisely to catch author
mistakes, and "safe direction" false positives on CRLF are the kind of thing
that ships and annoys Windows users for a year.

**How to apply:** scratch-test the full pipeline
(`Parser(tokens: Lexer(source:).tokenize()).parse()` → `TemplateCodegen.emit()`)
with a parameterised list of adversarial sources and print the emitted
`buffer.*` lines; reading the state machine is not enough. Filter with
`--filter <TypeName>` (suite display names do not match). Related:
[[cumulus-codegen-probes]], [[cumulus-lexer-fragile-areas]],
[[cumulus-review-workflow]].
