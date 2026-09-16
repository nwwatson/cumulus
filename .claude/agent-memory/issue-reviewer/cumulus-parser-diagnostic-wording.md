---
name: cumulus-parser-diagnostic-wording
description: In CumulusTemplates the diagnostic that fires for crossed nesting is deliberate but its wording names a construct the developer cannot act on
metadata:
  type: project
---

The parser resolves crossed nesting by blaming the *enclosing* construct:
`@if x { <Card> }` reports "Unclosed '@if' block — expected '}'" even though
the `}` is present and the fix is to close `<Card>`. The mirror case reports
"Unclosed <Card> — expected '</Card>'" with a `</Card>` on screen. Both are
pinned by tests, so they are choices, not bugs. Same shape: `@else`
separated from its `@if` by a comment reports "'@else' has no matching '@if'"
when a matching `@if` exists.

**Why:** the message text is the product here — CLAUDE.md's DX-first prime
directive means "which construct does the sentence tell the developer to
edit?" is a legitimate review question even when the error case and position
are correct.

Recurred in `CodegenError` (PR #40 pass 4): `interpolationInTextElement`'s
remedy ("move the value to an attribute") did not fit its own fixture, where
the value already was in an attribute and the fix was to quote it. Codegen
messages need the same check as parser ones.

**How to apply:** when reviewing template-compiler diagnostics, read each
message against an input that triggers it and ask whether the remedy it names
exists in the source. Report as non-blocking unless it violates a criterion.
Related: [[cumulus-position-arithmetic]].
