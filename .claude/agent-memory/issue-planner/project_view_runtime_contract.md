---
name: cumulus-view-runtime-contract
description: The HTMLBuffer/RenderContext shape codegen is written against (decided in the #14 plan) and the ownership split between #14, #5, #6 for view-runtime pieces
metadata:
  type: project
---

The #14 plan (docs/plans/issue-14.md) fixed the CumulusView runtime shape
that #4/#5/#6/#7 codegen and goldens are written against: `HTMLBuffer` is
`[UInt8]`-backed with computed `content`; static template chunks go through
`raw(_: StaticString)` (a runtime `String` cannot be appended raw — that is
the XSS fence, not `@_spi`); `text(_:)` is the single `{ expr }` entry point
and its overloads (String / SafeHTML / CustomStringConvertible / optionals)
decide escaping; `RenderContext` stays an empty struct whose doc comment is
the growth policy — any `{ context.x }` member is app-facing API needing an
ADR. `Slot`/`Layout` belong to #6, not #14. Unquoted-attribute interpolation
(`href={ x }`) is NOT made safe by the five-entity escaper and is #5's
codegen decision.

**Why:** Renaming a buffer method after the golden corpus exists rewrites
every `expected.swift`; the split was chosen so #5 never reopens the runtime
file.

**How to apply:** Plans for #4/#5/#6/#7 should emit against `buffer.raw("…")`
/ `buffer.text(expr)` and cite issue-14.md; verify the shape in
`Sources/CumulusView` first — this memory records the plan, and the
implementer may have amended it. Related: [[cumulus-project-shape]].
