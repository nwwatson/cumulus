---
name: cumulus-codegen-contract
description: Verified constraints on the template codegen stage — #sourceLocation semantics, generated-code lint/visibility decisions, the type-name seam #6/#7 must reconcile — for planning #5/#6/#7/#8/#10
metadata:
  type: project
---

Facts and decisions from planning the codegen stage (#4) that later
template-compiler plans must build on rather than re-derive:

- `#sourceLocation(file:line:)` is statement-level only. Verified with
  `swiftc -typecheck` (6.3): placing it inside a call's argument list is
  "expected expression". It remaps the *line*; the reported column is the
  generated statement's own column. Codegen plans must not promise
  column-exact diagnostics or pad statements to fake them.
- `.interpolation(swift:)` and directive clauses carry no payload position
  (only `templateHeader`/`layout` carry `RawSwift`), so a `{` on one line
  with its expression on the next maps one line short. Owned by #8
  (position accuracy), not by codegen.
- Generated files begin with `// swift-format-ignore-file` because CI runs
  `swift format lint --strict --recursive Sources Tests Plugins` — anything
  checked in under `Tests/` is linted, including copied generated code.
- The #4 plan chose `internal struct` + synthesized memberwise init (not
  ADR 0004's illustrative `public`), to avoid re-spelling prop types in an
  explicit init (double diagnostics). Changing visibility is a codegen-only
  change plus a golden refresh.
- Type names are derived flat from the view path in one seam
  (`TemplateTypeName.derive`): `layouts/public.html` → `LayoutsPublic`,
  `components/comment_row.html` → `ComponentsCommentRow`. **ADR 0004 spells
  `Layouts.Public` and issue #7 spells `CommentRow`** — an unresolved
  inconsistency #6 and #7 must settle (amend the ADR example, strip
  directory prefixes, or emit namespaces). Nothing is pinned for either.
- Harness convention for constructs a stage does not compile yet: codegen
  throws a typed `notYetSupported` diagnostic and `GoldenCompiler.produce`
  maps *only that error* to `nil` ("stage unavailable"), so fixtures keep
  earlier-stage pins without transitional `expected.diagnostics`. #6/#7
  delete the throw and the catch together.
- Compile proof for generated Swift before the plugin exists lives in
  `Tests/CumulusViewTests/CompiledGoldens/` (verbatim copies of
  `expected.swift` + stub models + a byte-parity test), because
  `CumulusTemplatesTests` must never link `CumulusView` (it would pull
  Vapor into the compiler's inner test loop).

**Why:** These were each a judgment call or a verified language fact;
re-deciding them per issue would fork the golden corpus.

- Codegen is the one stage that sees text and interpolations together
  with no golden-format fallout, so markup-context logic (attribute
  quoting, #5) lives there as text rewriting, never in the lexer/tokens.
  No existing fixture interpolates inside a plain HTML tag, so
  context-sensitive codegen changes must leave every existing
  `expected.swift` byte-identical — a moved golden means a false positive.

- `MarkupContext` (#5, amended after PR #40 review) is a *set of scanner
  paths*, not one linear feed: codegen snapshots it at every directive,
  runs each arm from the snapshot (implicit empty arm for `@if` without a
  terminal `@else` and for loops; none for `@switch`), and unions the
  exits. Disagreement is `State.ambiguous` and only an *interpolation*
  there is diagnosed (`interpolationInAmbiguousContext`); disagreement
  alone is never an error. A loop body whose exit is not a subset of its
  entry and that contains an interpolation is refused (second-iteration
  hazard). Any later stage that emits a body — `@children`, component
  bodies (#6/#7) — must say which entry state that body is scanned from
  and how its exit joins back; "just feed it linearly" is the bug #40
  had to fix.

- *(#5 Amendment 3, 2026-09-16)* `MarkupContext.Path.Scan` is a named
  subset of the WHATWG tokenizer (§13.2.5) with the correspondence table in
  its doc comment. Region-opening tags (`script`, `style`, `title`,
  `textarea`, `xmp`, `iframe`, `noembed`, `noframes`, `noscript`,
  `plaintext`) and `<![CDATA[` **fork** the path set because only the tree
  builder knows whether the tokenizer switches; codegen acts on
  `MarkupContext.verdict` (plain / quoted / refuse / ambiguous) — *not* on
  `state`, which reports `.ambiguous` inside any text element even when
  emission is fine. Six `CodegenError` cases; the two Amendment-3 ones are
  `interpolationInMarkupDeclaration` (`<!{ x }`) and
  `interpolationInTextElement` (fork disagreement). Acceptance for scanner
  changes is the html5lib harness in `tools/review/html5-oracle/`
  (review-time only; never CI or `Package.swift`). Verify all of this
  against the source before citing — the implementer may have amended it.

**How to apply:** Cite this when planning #5 (emits `buffer.text`, plus attribute quotes),
#6/#7 (naming + delete the `notYetSupported` paths), #8 (payload
positions, end-to-end `#sourceLocation` test), #10 (the plugin writes what
`TemplateCodegen.emit()` returns). Verify against `Sources/CumulusTemplates`
first — the implementer may have amended the plan. Related:
[[cumulus-view-runtime-contract]], [[cumulus-golden-harness-contract]].
