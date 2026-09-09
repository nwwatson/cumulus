# Issue #2: Lexer: complete the token set for the locked template syntax

## Understanding

`Sources/CumulusTemplates/Lexer.swift` today recognises exactly three things:
HTML text, `{ expr }` interpolation, and the `\{` / `\}` escapes. Everything
else in the locked syntax (ADR 0002, ADR 0004) is lexed as text. This issue
completes the token stream so that #3 (parser/AST), #4 (codegen) and #8
(diagnostics) have something real to consume.

The job is **delimiting, never interpreting**. Every byte after `@if`,
inside `{ … }`, inside `@template( … )`, and inside a component attribute
`={ … }` is Swift source captured verbatim. "A syntactically nonsense Swift
expression must still lex cleanly" is the acceptance bar; the Swift compiler
type-checks it later through `#sourceLocation`. The only reason the lexer
knows anything about Swift at all is that it must find the *end* of an
expression, which means tracking nesting through Swift string literals
(including raw, multiline, and `\( … )` interpolation), comments (including
nested `/* */`), and closures — the cases the issue calls out as "the ones
that will bite".

Two consequences the implementer must accept up front, because they change
files this issue does not name:

1. **`Token` becomes a struct.** "Every token carries a source position (line
   + column, not just an offset)" cannot be satisfied by the current flat
   enum without smearing a position onto every payload. The shape planned
   here is `struct Token { let kind: TokenKind; let position: SourcePosition }`.
   That breaks the five existing `LexerTests` assertions and the golden token
   format — both are rewritten as part of this issue (see Test Strategy).
2. **`LexError` becomes a typed enum carrying a `SourcePosition`.** "Messages
   name the construct and point at the offending line/column" is not
   expressible with today's `message: String, offset: Int` struct without
   staying stringly-typed, which CLAUDE.md forbids.

### Interpretations flagged

- **`@switch` / `@case` block form.** Neither ADR 0002 nor ADR 0004 writes
  down how a switch looks in a template; the issue only lists the keywords.
  This plan lexes *every* directive uniformly as `@<keyword> <raw Swift>` `{`
  … `}` — so `@switch value {`, `@case .draft {`, `@default {`. The lexer
  invents no per-keyword rule, so if #3 decides on a different `@case` shape,
  the lexer needs no change. Flagged, not blocking.
- **`@children` is included** even though the issue predates ADR 0004. ADR
  0004 §Consequences assigns "one token (`@children`)" to CumulusTemplates,
  #6/#7 are blocked behind it, and the pinned PENDING goldens already contain
  it. It is one keyword with no expression and no block; leaving it out would
  guarantee a second pass over the same file.
- **"Ordinary HTML … passes through untouched"** means the lexer does no
  tag/attribute/comment/doctype scanning in text mode — not that `<style>`
  and `<script>` become brace-safe regions. Bare `{` inside a `<style>` body
  still needs `\{`; that is ADR 0002's explicitly accepted cost and it is
  already pinned by the `escaped-braces` golden. This plan does **not**
  introduce raw-text element modes.

## Milestone

**M0 — Compiler + skeleton** (PRD §5, epic #17). M0's acceptance is "clone →
`bin/setup` → `cumulus dev` → edited template rebuilds and renders", and
docs/issues/m0/README.md's order of work puts #2 immediately after #9: the
parser (#3), codegen (#4), layouts (#6), components (#7), and diagnostics (#8)
are all downstream of this token stream.

**The Prose need that pulls it.** `prose-rails/app/views/posts/show.html.erb`
— the first page the M1 port renders — is nothing but the constructs missing
from the lexer: `<% if @post.subtitle.present? %>` blocks (→ `@if`), iteration
over related posts and TOC entries (→ `@for`), partial renders (→ component
tags), and a layout wrapper whose `yield` ADR 0004 turned into `@layout` +
`@children`. Lexing only text and interpolation cannot render one line of it.

## ADR Coverage

**No new app-developer-facing API surface.** The template syntax this issue
scans is already locked: ADR 0002 (`@template` header, `{ expr }`, `@`-prefixed
literal-Swift control flow, capitalized component tags with typed attributes,
`@layout(…)`, `\{`/`\}` escapes) and ADR 0004 (`children: Slot` declared,
`@children` rendered). `Token`, `TokenKind`, `SourcePosition` and `LexError`
are compiler internals in a target no app developer imports; they are public
only because the build plugin's compiler executable (#10) will link them.

One gap in the record, flagged above and **not** blocking: the `@switch`/
`@case` block form is written down nowhere. The uniform lexing rule chosen
here invents no syntax beyond ADR 0002's "control flow is literal Swift after
`@`". If #3 needs it settled, that is a one-line amendment to the conventions
skill, not a `/design-api` run.

## Files to Touch

- `Sources/CumulusTemplates/SourcePosition.swift` — **new.** `SourcePosition`
  (1-based `line`, 1-based `column`, 0-based `offset`), `Sendable`,
  `Equatable`, `CustomStringConvertible` rendering `line:column`. The unit
  #8 formats into `file:line:col: error:`.
- `Sources/CumulusTemplates/Cursor.swift` — **new.** A `struct Cursor` over
  `[Character]` that advances offset/line/column together (`\r\n` counts as
  one line break) and offers `peek(_:)`, `advance()`, `match(_:)`,
  `isAtEnd`, `position`. Every position in the token stream comes from here,
  so line/column can never drift from offset.
- `Sources/CumulusTemplates/SwiftSourceScanner.swift` — **new.** The risky
  part in isolation: given a cursor positioned after an opening delimiter,
  consume balanced Swift source up to the matching closer, stepping over
  string literals (`"…"`, `"""…"""`, `#"…"#` with any `#` count and their
  `\(`/`\#(` interpolations), line comments, nested block comments, and
  nested `{}`/`()`/`[]`. Returns the raw substring plus the end position.
  Separately testable, because this is where the bugs live.
- `Sources/CumulusTemplates/Token.swift` — `enum TokenKind` gains the full
  case set; `struct Token { kind; position }`; `enum ComponentAttributeValue
  { case expression(String); case literal(String) }`. Doc comments name the
  ERB analogue per CLAUDE.md.
- `Sources/CumulusTemplates/LexError.swift` — **new** (moved out of
  Token.swift). `enum LexError: Error, Equatable, Sendable` with one case per
  failure construct, each carrying a `SourcePosition`, plus a computed
  `message`. `LexError` stops being a struct; nothing outside the compiler
  and its tests constructs one.
- `Sources/CumulusTemplates/Lexer.swift` — rewritten as a two-mode scanner
  (text mode / component-tag mode) driving `Cursor` and
  `SwiftSourceScanner`, carrying a stack of open directive blocks so a `}`
  is a `blockClose` when a block is open and a diagnosed error when it is
  not. Keeps `public struct Lexer: Sendable` and `tokenize() throws -> [Token]`.
- `Tests/CumulusTemplatesTests/LexerTests.swift` — rewritten table-driven
  (source in, expected token array out) covering every new kind, positions,
  and each error case.
- `Tests/CumulusTemplatesTests/SwiftSourceScannerTests.swift` — **new.** The
  brace-in-string-literal, brace-in-comment, raw-string, multiline-string,
  string-interpolation and unterminated-literal cases, asserted directly on
  the scanner.
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenStage.swift` —
  `GoldenCompiler.describe(_ tokens:)` gains every new kind and a
  `line:col` prefix; `describe(_ error:)` prints `error: line:col: message`
  instead of `error: offset N: …`.
- `Tests/CumulusTemplatesTests/Goldens/*/expected.tokens` (4 files:
  `plain-html`, `interpolation`, `escaped-braces`,
  `nested-braces-in-expression`) — regenerated for the new format.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-unterminated-interpolation/expected.diagnostics`
  — regenerated for the line:column error format.
- `Tests/CumulusTemplatesTests/Goldens/` — **new fixtures**:
  `template-header`, `directive-if-else`, `directive-for`,
  `component-call` (attribute expression + string literal +
  self-closing + explicit close), `swift-string-literal-braces`,
  `html-passthrough` (doctype, comment, `<script>`/`<style>`,
  quoted attributes with `<` and `>` inside), plus a diagnostics fixture
  for an unclosed `@if` block. Each is `input.html` + `expected.tokens`
  (or `expected.diagnostics`), single-purpose per `.claude/commands/golden.md`.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — one line noting the
  token-line format now leads with `line:col`.
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/{passing,mismatched-tokens}/expected.tokens`
  — regenerated for the same format change (they pin token text to test the
  harness itself; `mismatched-tokens` must stay deliberately wrong).

Not touched: `Package.swift` (no new target, no new dependency), the golden
runner/diff/fixture files, `Sources/CumulusView`, the PENDING goldens.

## Order of Operations

Each step ends green (`swift build && swift test`) except where noted.

1. **Positions first.** Add `SourcePosition` and `Cursor`. Re-express the
   *existing* lexer on top of `Cursor` and give `Token` its `kind` +
   `position` shape, with `LexError` still a struct. Update `LexerTests` and
   `GoldenCompiler.describe` to the new token format; regenerate the four
   `expected.tokens` files and the two harness fixtures with
   `CUMULUS_UPDATE_GOLDENS=1 swift test` and read every hunk. Verifiable:
   behaviour identical, format changed, positions asserted in tests.
2. **Typed errors.** Replace the `LexError` struct with the enum carrying a
   `SourcePosition`; update `describe(_ error:)`; regenerate
   `diagnostic-unterminated-interpolation/expected.diagnostics`. Verifiable:
   the diagnostics golden now reads `error: 2:5: …`.
3. **Swift source scanner.** Land `SwiftSourceScanner` with its own test file,
   and rewire `{ … }` interpolation to use it. Verifiable in isolation:
   `{ "}" }`, `{ /* } */ x }`, `{ #"}"# }`, `{ "\(a { $0 })" }`,
   `{ items.map { $0.name } }` all lex to a single interpolation.
4. **`@` dispatch and the keyword table.** Introduce directive recognition:
   `@` starts a construct only when followed by a known keyword that is not
   itself followed by an identifier character; otherwise it is text (so
   `nick@example.com`, `@media`, `@apply` stay text). Emit `.templateHeader`
   and `.layout` (paren-delimited raw Swift via the scanner) and `.children`.
   Verifiable: `template-header` golden.
5. **Directive blocks.** `.directive(keyword:control:)` + `.blockOpen`, the
   open-block stack, `.blockClose` on `}`, and the two errors: `}` with no
   open block, and EOF with a block still open (reporting the position where
   the block *opened*, which is what #8's message design needs). Verifiable:
   `directive-if-else`, `directive-for`, unclosed-block diagnostics fixture.
6. **Component tags.** `<` + uppercase ASCII → `.componentOpen(name:)`, then
   attribute tokens, then `.componentTagEnd(selfClosing:)`; `</` + uppercase
   → `.componentClose(name:)`. Attribute values are `={ swift }` (scanner) or
   `="literal"` / `='literal'`; a valueless attribute is a `LexError` naming
   the attribute, since props are typed. Everything else after `<` stays
   text. Verifiable: `component-call` and `html-passthrough` goldens.
7. **Full-syntax sweep.** Lex the exact template from the issue body and from
   `Goldens/layout-basic/input.html` and `Goldens/component-children/input.html`
   in a unit test (not as goldens — those stay PENDING, see Test Strategy)
   and assert the whole stream. This is the acceptance check.
8. **`/preflight`**: `swift format lint` → build → test. Confirm the PENDING
   goldens are still pending and still pin nothing.

## Test Strategy

Swift Testing throughout; no XCTest, no new dependency.

- **`@Suite("Lexer")` in `Tests/CumulusTemplatesTests/LexerTests.swift`**,
  rewritten table-driven around a `LexCase { name, source, expected: [Token] }`
  fed to `@Test(arguments:)`. Cases, at minimum: `text and escaped braces`,
  `interpolation`, `template header`, `layout declaration`, `children
  directive`, `if / else if / else chain`, `for block`, `while block`,
  `switch and case blocks`, `nested blocks`, `component self-closing`,
  `component with children`, `component attributes (expression and string
  literal)`, `at-sign that is not a directive`, `doctype, comment, script and
  style pass through`, and `the issue's full example template`.
- **`@Suite("Lexer positions")`** — asserts `line`/`column` on the first token
  of each line for a multi-line template, including a template using `\r\n`
  and one where a multi-line Swift expression pushes the following token onto
  a later line. #8 inherits these numbers, so they are the contract.
- **`@Suite("Lexer errors")`** — one `@test` per `LexError` case, asserting
  the case *and* its `SourcePosition` via `#expect(throws:)` plus a caught-error
  check: unterminated interpolation, unterminated `@template(`/`@layout(`,
  unterminated Swift string literal inside an expression, stray `}` in text,
  unclosed directive block at EOF, component attribute without a value,
  unterminated component tag.
- **`@Suite("Swift source scanner")` in the new
  `SwiftSourceScannerTests.swift`** — the explicitly-named bite cases:
  `}` inside `"…"`, inside `"""…"""`, inside `#"…"#` and `##"…"##`,
  inside `//` and nested `/* /* */ */`, inside `\( … )` interpolation that
  itself contains a closure, and `"` inside a comment (which must *not* open
  a string). Also: a nonsense-but-balanced expression lexes cleanly, proving
  the "no Swift validation" rule.
- **Goldens** (`/golden` loop, `CUMULUS_UPDATE_GOLDENS=1`, output read by hand
  before commit): new fixtures listed in Files to Touch, each single-purpose.

### Existing tests and goldens that change, and why it is not a regression

- All five current `LexerTests` cases are rewritten: `Token` gains a position,
  so `tokens == [.text("<h1>")]` no longer type-checks. The same assertions
  survive as table rows against `TokenKind`; behaviour is unchanged.
- All four `expected.tokens` files and the two harness fixtures
  (`passing`, `mismatched-tokens`) are regenerated because
  `GoldenCompiler.describe` now prints `line:col` before the kind. The token
  *streams* for those inputs must be byte-identical apart from that prefix —
  if any fixture's token sequence changes, that is a bug in this issue, not a
  refresh, and the PR must justify it hunk by hunk. `mismatched-tokens` must
  remain deliberately wrong so `GoldenHarnessTests` still fails it.
- `diagnostic-unterminated-interpolation/expected.diagnostics` changes from
  `error: offset 101: …` to the line:column form. That is the point of the
  acceptance criterion, and #8 will format it further.
- **`layout-basic` and `component-children` stay PENDING.** They wait on #6/#7
  codegen, and the harness fails any PENDING fixture that pins an
  expectation — so do not add `expected.tokens` to them and do not delete
  their `PENDING` files. Their inputs are instead lexed by a unit test in
  step 7, which gets the same coverage without breaking the harness contract.

## Non-Goals

- **No parsing, no AST, no directive semantics.** `@else` is not attached to
  its `@if`; `<Card>` is not matched to its `</Card>`; component names are not
  resolved; props are not parsed into `(label, type, isOptional)` triples.
  All of that is #3's acceptance criteria, verbatim. The lexer's block stack
  exists only to tell `blockClose` from a stray `}`.
- **No validation of Swift.** Do not balance parens *within* a captured
  expression beyond what is needed to find its end, do not check identifiers,
  do not reject `@if let user = = currentUser {`.
- **No multi-diagnostic collection or caret snippets.** `tokenize()` still
  throws on the first error. Collecting `Diagnostic`s, snippets and the
  `file:line:col:` rendering are #8, which is blocked behind this.
- **No whitespace control.** Text around directives is captured verbatim; no
  HEEx/Slim-style trimming. If the rendered HTML is later judged too whitespacey,
  that is a codegen-era follow-up issue, not a lexer knob.
- **No raw-text element modes for `<script>`/`<style>`.** ADR 0002's `\{`
  escape covers it; changing that reopens an accepted decision.
- **No `\@` escape** and no user-extensible directive keyword table. If Prose
  turns out to need a literal `@if` in prose text, file it as a gap.
- **No golden-harness refactor** beyond the two `describe` functions, and no
  new `GoldenStage`.
- **No `Package.swift` change.** The compiler executable target (`#10`) and
  any new dependency stay out.

## Risks

- **Swift literal scanning is the whole risk.** Raw strings with arbitrary
  `#` counts, `\#(` interpolation inside them, multiline `"""` (where a lone
  `"` is ordinary text), and nested block comments each have their own rule.
  Getting one wrong silently truncates an expression, and the failure surfaces
  much later as an unreadable Swift compile error in generated code.
  Mitigation: `SwiftSourceScanner` is a separate type with its own suite, and
  step 3 lands before any directive work.
- **`Token` is a source-compatible break** for `LexerTests` and the golden
  harness. Both live in this repo, both are updated here — but a stale branch
  for #3 or #9 will conflict. Land this before #3 starts.
- **Golden churn hides real changes.** Every `expected.tokens` file moves in
  the same commit that changes lexer behaviour. Mitigation: step 1 does the
  format change *before* any behaviour change, so the format diff and the
  behaviour diff are separable in review.
- **`@` false positives in real templates.** Tailwind (`@apply`, `@screen`),
  CSS at-rules, email addresses, and `@media` in a `<style>` block all appear
  in Prose views. The keyword-table rule handles the sigil, but `@media {`
  still hits the brace rule and needs `\{` — expected under ADR 0002, and
  worth a line in the conventions skill if the port trips over it repeatedly.
- **Column semantics.** Columns count `Character`s (grapheme clusters), which
  can disagree with an editor's byte or UTF-16 columns for emoji or combining
  marks in HTML text. Pick Characters, document it on `SourcePosition`, and
  let #8 revisit if a real diagnostic points at the wrong caret.
- **`[Character]` materialisation.** The current lexer copies the whole
  source into an array; keeping that is fine for M0 file sizes, but the
  build plugin (#10) will lex every template on every build, so avoid adding
  per-character `String` concatenation in hot loops (accumulate ranges,
  slice once).

## Complexity Assessment

**high** — the token set itself is mechanical, but correct brace-depth
tracking through Swift raw/multiline strings, nested comments and nested
interpolations is genuinely subtle, and this change simultaneously reshapes
`Token`, `LexError`, and every checked-in golden expectation that downstream
issues will be measured against.

---

## Amendment 1 — post-review follow-ups (PR #33)

Added after the review of PR #33
(`docs/reviews/issue-2-pr-33.md`, no blocking findings). These three
non-blocking findings are folded back into the plan so the fixes stay
traceable to a plan rather than arriving as unrecorded drive-by edits.
Scope is unchanged: no acceptance criterion is affected, and nothing here
touches parsing, the AST, or Swift validation.

### A1.1 — Name the regex-literal gap in `SwiftSourceScanner`'s doc comment

A bare Swift regex literal truncates the captured expression silently:
`{ a = /}/ }` captures `" a = /"`, because `/` is scanned as a division
operator and the `}` inside the literal closes the block.

This is **not** a defect against the acceptance criterion, which
enumerates string literals, comments and closures — all of which are
handled correctly — and disambiguating a bare regex literal from division
requires parser feedback that a delimiting lexer does not have. Swift's
own lexer has the same dependency.

It *is* a documentation defect. `SwiftSourceScanner`'s doc comment
enumerates precisely what the scanner understands, and a reader will
reasonably infer that anything not listed cannot bite them. Silent
truncation is the failure mode the Risks section calls the whole risk of
this unit, so the one construct that still causes it must be named.

**Change:** extend the `SwiftSourceScanner` doc comment with an explicit
"Not understood" paragraph naming bare regex literals, stating the
consequence (silent truncation at the first `}` inside the literal) and
the workaround (`Regex { … }` or a `let` outside the template). No
behaviour change. Extended delimiters (`#/…/#`) are *not* claimed as
handled unless a test proves it — verify, then document whichever way it
lands.

**Follow-up, not this PR:** file an issue for actual regex-literal
support, blocked on nothing but only worth doing if a real Prose template
needs it (CLAUDE.md: no speculative features).

### A1.2 — Attribute errors must blame the real fault

`<Card title={ x` reports `unterminatedComponentTag` ("expected '>' or
'/>'") with the caret on the `<`. The actual fault is an unterminated
attribute expression: the scanner consumed to EOF looking for the closing
`}`, and the tag loop then found no terminator. The reported construct
and position both point away from the bug, which violates the criterion's
intent that a `LexError` name the construct and point at the offending
line/column — met in the letter here, but not in spirit.

**Change:** when the attribute-value scanner reaches EOF without closing
its `{`, raise `unterminatedAttributeExpression(attribute:component:)` at
the position of the opening `{`, rather than falling through to the tag
loop's terminator check. Add a diagnostics golden.

### A1.3 — Allow HTML-legal whitespace around `=` in component attributes

`<Card title = "x">` is rejected. HTML permits whitespace on both sides of
the attribute `=`, editors and formatters produce it, and rejecting it
buys nothing: the token stream is identical either way. Components should
not be stricter than the HTML they are embedded in without a reason.

**Change:** skip whitespace before and after `=` in the component
attribute loop. Note that a newline is legal there too, so this must not
disturb line/column tracking — the existing `Cursor` handles that, but the
test must include a newline case to prove it. Add a row to the component
attribute table test and extend the `component-call` golden input.

### Verification for this amendment

`bin/check` green. The `component-call` golden is regenerated and every
hunk read; the six pre-existing `expected.tokens` files must not change at
all — if they do, something behavioural leaked in and the change is wrong.
