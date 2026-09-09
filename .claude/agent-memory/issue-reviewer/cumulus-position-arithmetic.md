---
name: cumulus-position-arithmetic
description: Position provenance is the recurring defect class in the CumulusTemplates pipeline — check any position composed by arithmetic rather than carried on a token
metadata:
  type: project
---

Every stage of the template compiler promises that a `SourcePosition` comes
from the token that opened a construct, never from character-count
arithmetic. The one place a PR breaks that promise is where a *payload* was
whitespace-trimmed by an earlier stage and a later stage reconstructs where
the payload started.

Confirmed instance (PR #34, `@template(…)` prop positions): `Lexer` trims the
captured argument list — including leading newlines — and `Parser` recomposes
the start as header position + `"@template(".count`, so every prop in a
multi-line header is reported one line early and a malformed-prop diagnostic
points at a different, valid prop.

**Why:** #8 formats carets from these numbers and codegen emits them into
`#sourceLocation`, so a position defect surfaces as a caret on unrelated
source rather than as a test failure. Unit tests tend to miss it because the
natural test input starts on line 1, which is the case the arithmetic gets
right.

**How to apply:** on any CumulusTemplates PR, grep the diff for `.count`,
`+ width`, or a `SourcePosition(` constructed from another position, and
probe with the construct pushed onto a later line and split across lines.
Also check whether the `///` doc bounds the error honestly — an overclaim
like "never a wrong line" is itself a finding under CLAUDE.md's "honest about
gaps". See [[cumulus-review-workflow]] for the scratch-test loop.
