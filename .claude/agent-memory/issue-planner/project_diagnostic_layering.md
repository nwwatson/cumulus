---
name: cumulus-diagnostic-layering
description: Which template-compiler stage owns which kind of refusal (lexer = token spelling, parser = header payload/nesting, codegen = placement, collected), the single-shot vs collected split, and how review-follow-up amendments are appended to plans
metadata:
  type: project
---

Settled by reading the code while planning #7 Amendment 1 (2026-09-16);
future plans that add a diagnostic should place it by this rule rather
than re-deriving it:

- **Lexer (`LexError`, thrown, first error only)** owns faults in the
  *spelling* of a construct it tokenizes itself: component tag/attribute
  shape (`componentAttributeMissingValue`, `unterminatedAttributeExpression`,
  `unterminatedComponentTag`) and unterminated braces/strings/comments.
  Attribute names are lexed into named tokens, so an attribute-name rule
  belongs in `scanComponentAttribute`, at the attribute's own position.
- **Parser (`ParseError`, thrown, first only)** owns the `@template`/
  `@layout` payload (captured raw by the lexer; `TemplateProp.parseList`
  validates labels with `first.isLetter || first == "_"`) and block
  nesting/placement of directives.
- **Codegen (`CodegenError`, collected since #8)** owns *placement* of
  well-formed nodes — markup-context refusals, loop hazards. Putting a
  spelling check here would let update mode bless `expected.tokens`/`.ast`
  for an ill-formed input (the #36 stray-file trap); a lexer refusal pins
  only `expected.diagnostics`.
- Goldens README asserts "every error case a template can reach has a
  `diagnostic-*` fixture" — adding an enum case means adding a fixture.
- Refusing already-expressible markup with no new syntax/type/signature
  is the "compiler-refusal class, no ADR" (see [[cumulus-project-shape]]).

**Amendment convention:** review follow-ups the maintainer folds into an
open PR are appended to the existing `docs/plans/issue-<n>.md` as
`## Amendment N — <title> (PR #x)` with their own Files/Order/Tests/
Non-Goals/Complexity; the original plan text is never rewritten. Items the
orchestrator files as separate issues are named as excluded, not planned.

**How to apply:** when an issue or review asks for a new diagnostic, name
the stage by the table above and justify in one paragraph; check whether
adjacent stale comments/docs in the same file share the defect and fold
them in by adjacency.
