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

**Same-sentence-different-enum trap (found planning #35):** `LexError` and
`ParseError` both spell "Unclosed '@x' block — expected '}'". A block left
open at EOF and a directive with no `{` are *lexer* errors; the parser's
`unclosedDirectiveBlock` is reachable from real source only via a component
crossing a block boundary (and otherwise only from a hand-built stream). Before
planning a reword, probe which enum a repro actually produces — the golden's
text does not tell you.

**Probing diagnostics is cheap:** a scratch SwiftPM package with
`.package(name: "cumulus", path: "<worktree>")` depending on `CumulusTemplates`,
driving `TemplateCompiler(source:path:).compile()` over a list of repro strings,
builds and runs in seconds and never touches the repo. Use it to pin exact
messages, positions and generated Swift in a plan instead of predicting them.

**Fixture renames:** golden fixtures are discovered by directory scan (no name
list in Swift), so `git mv` is safe — but the fixture name is embedded in the
first line of every `expected.diagnostics`, so a rename is also a content edit.

**Probe the issue's verbatim repro, then the review's (found planning #64):**
an issue filed from a review can misquote the review's input — #64 dropped
the block's `}` and the "same" string became `LexError.unclosedBlock` (true,
out of scope) instead of the parser message it quoted. Run both spellings,
plan against the one that reaches the branch the issue cites by line number,
pin the other as unchanged, and flag the substitution in Understanding.

**Pinning post-change strings without editing the repo:** `CumulusTemplates`
has no dependencies, so `cp -R Sources/CumulusTemplates` into a scratch
package as a local `.target` beside a probe executable, apply the candidate
patch there (python string-splice on the exact lines), and rerun the probe;
the plan then quotes compiler output for the *proposed* code, not a
prediction — which caught an off-by-one column on #64. Probe facts: the
path-dependency probe needs `platforms: [.macOS(.v15)]`, and
`Diagnostic.render()` takes no arguments.

**Wording-only rewords (added 2026-09-24, planning #95):** when an issue
changes only a `CodegenError.message` literal, the scratch-copy probe above
should (1) read the moved goldens' real `input.html` files with
`path: "<fixture>.html"` so the plan quotes each post-change
`expected.diagnostics` first line verbatim, and (2) run
`swift format lint --configuration <repo>/.swift-format <scratch file>` on
the patched copy so the `\`-continuation breaks are known to fit 110 cols
before the implementer types them. Placement messages that name a
construct ("every @if or @switch arm and loop body") get their truth table
from the `DirectiveKeyword` enum (if/else/for/while/switch/case/default —
"arm" and "loop" partition it). `GoldenHarnessFixtures/` quotes only
`interpolationInsideTag`, a `LexError` and a `ParseError` — a codegen
placement reword never moves a harness fixture; verify with a grep that
includes backticked spellings (ADR 0008 writes "every `@if` arm").
