# Issue #35: Template diagnostics: name the real fault, not a missing brace

## Understanding

Five wording defects found by the review of #3 (`docs/reviews/issue-3-pr-34.md`,
non-blocking 1–5). Four are parser messages that describe a world the source
does not have ("expected '}'" when the `}` is on screen, "no matching '@if'"
when the `@if` is three lines up); one is a doc comment that enumerates its own
gaps and misses two. #8 has landed, so every one of these strings is now
printed with a caret under it (`Diagnostic.render`), which is why the wording is
worth a PR of its own.

Verified on `master` (scratch probe package against `CumulusTemplates`,
2026-09-22 — build + run, deleted after):

| Repro | Today | Verdict |
|---|---|---|
| `@if x {\n  <Card>\n}\n</Card>` | `1:1: Unclosed '@if' block — expected '}'` | wrong: the `}` is at 3:1; the fault is `<Card>` at 2:3 |
| `<Card>@if a {</Card>}` | `1:1: Unclosed <Card> — expected '</Card>'` | wrong: `</Card>` is at 1:14 |
| `<Card>\n  @if x {\n</Card>\n  }` | `1:1: Unclosed <Card> — expected '</Card>'` | same fault, multi-line spelling (pinned by an existing test the issue does **not** name — see Test Strategy) |
| `@if a { x }\n<!-- c -->\n@else { y }` | `3:1: '@else' has no matching '@if'` | wrong: the `@if` is at 1:1 |
| `@if a {x} <p>y</p> @else {z}` | `1:20: '@else' has no matching '@if'` | same |
| `@if a { x } @else foo { y }` | compiles, emits `} else if foo {` | silently invents an `if` |
| `@if a { x } @else ifx { y }` | compiles, emits `} else if ifx {` | same |
| `@if a { x } @else if { y }` | compiles, emits `} else if  {` | **left alone** — the clause *does* begin with `if`; the empty condition is a Swift error reported at the template line, which is ADR 0002's division of labour |

Two structural facts that shape the plan:

1. **The two crossing cases are one fault with two directions.** A component
   and a directive block interleave instead of nesting. Direction A: the
   component opens *inside* the block and is still open where the block's `}`
   is written (`Parser.swift:120-129`, the `.blockClose` arm of
   `.componentChildren`). Direction B: the closing tag sits *inside* the block
   while its opener is outside (`Parser.swift:140-147`, the `.componentClose`
   arm reached with `openComponents` non-empty). Each direction needs its own
   sentence, so each gets its own `ParseError` case and its own
   `diagnostic-*` fixture (the Goldens README requires one per reachable case).

2. **`ParseError.unclosedDirectiveBlock` becomes unreachable from real source.**
   Direction A is its only source-reachable throw site today: a block left open
   at EOF is `LexError.unclosedBlock` (that is what `diagnostic-unclosed-block`
   pins — same sentence, different enum), and a directive with no `{` is
   `LexError` too (`diagnostic-directive-missing-block`). Its remaining throw
   sites are the `blockBody` guards, which only a hand-built token stream can
   reach and which `ParserErrorTests.aHandBuiltStreamIsDiagnosedRatherThanCrashing`
   already pins. So the case stays, its doc comment changes, and it joins the
   README's "unit-tested only" list beside `unexpectedBlockOpen`.

Interpretation adopted for criterion 5 (flagged): the issue offers "enumerate
or extend", and its Out of scope section keeps `isOptional` a syntactic hint.
This plan **extends the doc, not the detection** — extending the match to
`Optional < User >` would start the parser down the road of whitespace-tolerant
type parsing for a flag nothing depends on for correctness.

Every input that compiles today still compiles, except `@else <clause>` where
the clause is neither empty nor an `if` — the one acceptance-criterion
exception. No syntax changes.

## Milestone

**M0 — Compiler + skeleton** (PRD §5; epic #17). `docs/issues/m0/README.md:119`
carries the unticked box `#35 — Template diagnostics: name the real fault, not
a missing brace (from #3 review; pairs with #8)`.

The Prose need: M0's accept ritual is "clone → bin/setup → cumulus dev → edited
template rebuilds and renders", and M1 is the Prose port, where every page is a
hand-written `.html` template that will be mis-typed dozens of times. PRD §4.2
lists "diagnostics quality is our responsibility" as an accepted cost of
HTML-first templates; a message that names a construct the developer cannot see
is the failure mode that cost buys. These five strings are the ones the port
will hit first: a `<Card>` that straddles an `@if` is the normal shape of a
mistake when converting an ERB partial with conditionals around markup.

## ADR Coverage

**No new API surface.** No new construct, no new syntax, no new type an app
developer writes or calls. ADR 0002 remains the governing decision and is
untouched: it locks the template language (unchanged here) and assigns
expression-level faults to the Swift compiler through `#sourceLocation` — which
is why the empty `@else if` clause stays a Swift error rather than becoming a
parser refusal.

The public surface that *does* change is `ParseError`'s case list, which is
consumed by the plugin executable and the golden harness, never written by an
app developer. Per the diagnostic-layering rule this is the "compiler-refusal
class, no ADR" — and criterion 4's refusal (`@else foo`) is refusing something
already expressible with no new syntax, type or signature. `/design-api` is not
required; the exact message strings are pinned below precisely so the wording,
not an API, is what gets reviewed.

## Files to Touch

- `Sources/CumulusTemplates/ParseError.swift` — add four cases
  (`elseSeparatedFromIf`, `componentCrossesBlockClose`,
  `componentCloseCrossesBlockOpen`, `malformedElseClause`), their `position`
  and `message` arms; narrow the doc comments on `danglingElse` (no longer
  covers the separated case) and `unclosedDirectiveBlock` (no longer the
  crossing case; now hand-built-stream defence only).
- `Sources/CumulusTemplates/Parser.swift` — classify a stray `@else` against the
  preceding siblings; throw the two crossing cases at the two crossing sites;
  validate an `@else` clause before its block is consumed.
- `Sources/CumulusTemplates/TemplateNode.swift` — `ElseBranch`'s doc currently
  documents the `@else foo` behaviour being removed; replace that paragraph.
- `Sources/CumulusTemplates/TemplateProp.swift` — `isOptional`'s doc: complete
  the enumeration of misses (criterion 5).
- `Sources/CumulusTemplates/TemplateCodegen.swift` (~line 650) — one comment
  names `ParseError.danglingElse` as *the* rejection for a stray `@else`;
  it is now one of two. Adjacency fix only, no code.
- `Tests/CumulusTemplatesTests/ParserTests.swift` — `Parser errors` suite:
  rewrite two tests that pin the old wording, add four.
- `Tests/CumulusTemplatesTests/TemplatePropTests.swift` — add the newly
  documented spellings to `optionalityIsDecidedTextually`'s argument table.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-unclosed-directive-block/` →
  **renamed** to `diagnostic-component-crosses-block/`; `input.html` unchanged,
  `expected.diagnostics` rewritten (the fixture name is inside the file).
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-closer-crosses-block/` — new
  fixture (direction B, which has no golden today).
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-else-separated/` — new fixture.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-malformed-else-clause/` — new
  fixture.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — the "every error case a
  template can reach has a `diagnostic-*` fixture" paragraph: add
  `unclosedDirectiveBlock` to the unreachable/unit-tested-only list.
- `docs/issues/m0/README.md` — tick the `#35` box in the same PR (CLAUDE.md).

Deliberately **not** touched: `Lexer.swift`, `LexError.swift` (its
`unclosedBlock` sentence is correct — at EOF there really is no `}`),
`Diagnostic.swift`, `TemplateCompiler.swift`, any `codegen-*` or `component-*`
golden.

## The exact strings (the deliverable)

Rendered through `Diagnostic.render`, positions printed by
`SourcePosition.description` (`line:column`). House style: one sentence, no
trailing period, em dash before the clause, constructs in `'…'` except
component tags, which are written `<Card>` / `'</Card>'` as the existing
`mismatchedComponentClose` does.

### 1. `@else` separated from its `@if`

New case:

```swift
case elseSeparatedFromIf(ifPosition: SourcePosition, position: SourcePosition)
```

`position` = the `@else`. Message:

```
'@else' is separated from its '@if' by content — the '@if' at <ifPosition> is
closed; only whitespace may sit between its '}' and '@else'
```

(one line in the source; wrapped here only for this document). For
`@if a { x }\n<!-- c -->\n@else { y }`:

```
posts/show.html:3:1: error: '@else' is separated from its '@if' by content — the '@if' at 1:1 is closed; only whitespace may sit between its '}' and '@else'
    3 | @else { y }
      | ^
```

`danglingElse` keeps its current text, `'@else' has no matching '@if'`, for the
cases where that is true (`@else {y}` alone, `@for a in b {x}\n@else {y}`).

### 2. Component crossing out of a block (direction A)

```swift
case componentCrossesBlockClose(
    name: String,
    keyword: DirectiveKeyword,
    blockPosition: SourcePosition,
    position: SourcePosition
)
```

`position` = the component's `<` — the innermost unclosed construct, the line
the developer edits, and consistent with `ParseError`'s "position of the
construct that opened" rule. Message:

```
<Card> is still open where the '@if' block opened at 1:1 closes — a component
must open and close inside one block
```

i.e. `"<\(name)> is still open where the '@\(keyword.rawValue)' block opened at \(blockPosition) closes — a component must open and close inside one block"`.

For `@if x {\n  <Card>\n}\n</Card>` the caret lands at 2:3, on `<Card>`.

### 3. Closing tag crossing into a block (direction B, the mirror)

```swift
case componentCloseCrossesBlockOpen(
    name: String,
    openPosition: SourcePosition,
    keyword: DirectiveKeyword,
    blockPosition: SourcePosition,
    position: SourcePosition
)
```

`position` = the closing tag (precedent: `mismatchedComponentClose` also points
at a closer). Message:

```
'</Card>' is inside the '@if' block opened at 1:7, but its <Card> opened at
1:1, outside it — a component must open and close inside one block
```

i.e. `"'</\(name)>' is inside the '@\(keyword.rawValue)' block opened at \(blockPosition), but its <\(name)> opened at \(openPosition), outside it — a component must open and close inside one block"`.

For `<Card>@if a {</Card>}` the caret lands at 1:14, on `</Card>`.

### 4. Malformed `@else` clause

```swift
case malformedElseClause(clause: String, position: SourcePosition)
```

`position` = the `@else`. Message (mirrors `malformedProp`'s
"Malformed X 'src' — write 'shape'" shape):

```
Malformed '@else' clause 'foo' — write '@else' or '@else if …'
```

i.e. `"Malformed '@else' clause '\(clause)' — write '@else' or '@else if …'"`.
`clause` is the lexer's trimmed control string, so `@else foo` reports `'foo'`
and `@else ifx` reports `'ifx'`.

### 5. `TemplateProp.isOptional` doc

Replace the second paragraph's miss list so it is complete. The detection is
`hasSuffix("?")`, else `hasSuffix(">")` and `hasPrefix("Optional<")`/
`hasPrefix("Swift.Optional<")`. The doc must name, as **read as
non-optional**: `[User?]`, `User!`, `User?.Type` and
`Swift.Optional<User>.Type` (the text ends in `Type`, not `?` or `>`),
`Optional < User >` (the prefix test requires `Optional<` with no space),
`[Optional<User>]` and `Dictionary<String, User?>` (the `?`/`>` test is on the
whole string, so a nested optional is invisible), plus the existing
post-resolution cases (a `typealias MaybeUser = User?`, a generic parameter
constrained to an optional). Keep the closing sentence that nothing about
correctness rests on the flag.

## Order of Operations

Each step compiles and tests green on its own.

1. **`ParseError`: add the four cases, messages and `position` arms.** Nothing
   throws them yet, so `swift build` + `swift test` stay green; the diff is a
   pure addition reviewers can read as a wording diff. Narrow
   `danglingElse`'s and `unclosedDirectiveBlock`'s doc comments in the same
   step.
2. **`@else` separation (criterion 1).** In `TokenReader.parseNodes`, the
   `.directive` arm passes the nodes accumulated so far to `directiveNode`
   (or, equivalently, a new private `strayElseError(at:after:)` helper is
   called from the `.else` arm of `directiveNode`, with `nodes` threaded in).
   The classification: walk `nodes` backwards skipping *content* nodes
   (`.text`, `.interpolation`, `.component`, `.children`); if the first node
   that is not content is `.directive(keyword: .if, …)`, throw
   `.elseSeparatedFromIf(ifPosition: thatNode.position, position:)`;
   otherwise (no such node, or a `@for`/`@switch`/header/layout first) throw
   `.danglingElse` as today. Skipping content nodes is what makes
   `@if a {x} <p>y</p> @else {z}` report the separation; stopping at a
   non-`@if` directive is what keeps `@for a in b {x}\n@else {y}` a dangling
   `@else`, which is correct — an `@else` cannot attach to a `@for` whatever
   sits between. Document the rule in a `///` on the helper. Tests: rewrite
   `contentBetweenAnIfAndItsElseBreaksTheChain`, extend `anElseWithNoIf`.
3. **Direction A (criterion 2).** In the `.blockClose` / `.componentChildren`
   arm, replace the `unclosedDirectiveBlock` throw with
   `.componentCrossesBlockClose(name:keyword:blockPosition:position:)` — the
   component's name and position come from the enclosing `Context`, the
   keyword and block position from `openBlocks.last`. Leave the
   `openBlocks.isEmpty` fall-through (`unclosedComponent`) alone: it is
   unreachable from `Lexer`, which rejects a stray `}` itself.
4. **Direction B (criterion 3).** In the `.componentClose` arm, replace the
   `openComponents.last` throw with
   `.componentCloseCrossesBlockOpen(...)`. The block whose boundary is crossed
   is `openBlocks.last`; if it is somehow empty (not reachable — the component
   is open, so reaching its closer inside no block means the closer belongs to
   it) keep `unclosedComponent` as the fall-through so no path loses a
   diagnostic. Rewrite `aComponentCrossingOutOfABlockBlamesTheBlock` and
   `aBlockCrossingOutOfAComponentBlamesTheComponent` here.
5. **`@else <clause>` (criterion 4).** Change
   `TokenReader.elseIfCondition(_:)` to
   `throws(ParseError) -> String?`, taking the `@else`'s position, and throw
   `.malformedElseClause` at the two sites that today `return control`
   verbatim (the `!hasPrefix("if")` guard and the identifier-continuation
   guard). Call it in `elseChain()` **before** `blockBody` is consumed, so a
   `@else foo { <Card> }` reports the clause at the `@else` rather than a
   downstream fault inside its block — earliest-position-wins, and the clause
   is the actual fault. `control == "if"` keeps returning `""` (unchanged:
   ADR 0002 hands the empty condition to swiftc). A top-level `@else foo`
   with no `@if` at all still reports `danglingElse`, because
   `directiveNode` rejects it before any chain exists — assert that.
6. **Doc fixes.** `ElseBranch`'s `@else foo` paragraph (now false),
   `TemplateCodegen`'s comment naming `danglingElse` as the only rejection,
   and `TemplateProp.isOptional`'s miss list (criterion 5) + its
   `TemplatePropTests` rows.
7. **Goldens.** `git mv diagnostic-unclosed-directive-block
   diagnostic-component-crosses-block`; add the three new fixtures; bless with
   `CUMULUS_UPDATE_GOLDENS=1 swift test --filter "Golden files"`, then **delete
   any `expected.tokens` / `expected.ast` update mode writes into the new
   diagnostic fixtures by hand** (the #36 trap, Goldens README). Update
   `Goldens/README.md`'s unreachable-case list.
8. **Gate.** `swift format lint -r .`, `bin/check`, tick the `#35` box in
   `docs/issues/m0/README.md`, state the gate result in the PR body.

## Test Strategy

Swift Testing throughout; no test asserts a substring of a message where the
message is the point — `ParseError` is `Equatable`, so the tests compare whole
error values (payload + `SourcePosition` line/column/offset) and additionally
assert `thrown.message == "…"` verbatim, as the issue demands.

**`@Suite("Parser errors")` in `Tests/CumulusTemplatesTests/ParserTests.swift`**

Changed (both currently pin wording this issue removes — the issue names only
the first; the second is the same defect spelled across lines and must move
with it, which is not a regression because the input's *verdict* is unchanged,
only which construct the sentence blames):

- `aComponentCrossingOutOfABlockBlamesTheBlock` → rename to
  `aComponentCrossingOutOfABlockNamesTheComponentAndTheBlock`. Input
  `"@if x {\n  <Card>\n}\n</Card>"` ⇒
  `.componentCrossesBlockClose(name: "Card", keyword: .if,
  blockPosition: 1:1 offset 0, position: 2:3 offset 10)`, and the message
  string from §2 above.
- `aBlockCrossingOutOfAComponentBlamesTheComponent` → rename to
  `aClosingTagCrossingIntoABlockNamesBothEnds`. Input
  `"<Card>\n  @if x {\n</Card>\n  }"` ⇒
  `.componentCloseCrossesBlockOpen(name: "Card", openPosition: 1:1 offset 0,
  keyword: .if, blockPosition: 2:3 offset 9, position: 3:1 offset 17)`.
- `contentBetweenAnIfAndItsElseBreaksTheChain` → keeps its input
  `"@if a {x} <p>y</p> @else {z}"` but now expects
  `.elseSeparatedFromIf(ifPosition: 1:1 offset 0, position: 1:20 offset 19)`.

Added:

- `theMirrorCrossingOnOneLine` — `"<Card>@if a {</Card>}"` ⇒
  `.componentCloseCrossesBlockOpen(name: "Card", openPosition: 1:1 offset 0,
  keyword: .if, blockPosition: 1:7 offset 6, position: 1:14 offset 13)`, plus
  `#expect(!thrown.message.contains("expected"))` — the literal defect the
  criterion names.
- `anElseAfterACommentNamesTheIfItIsSeparatedFrom` —
  `"@if a { x }\n<!-- c -->\n@else { y }"` ⇒
  `.elseSeparatedFromIf(ifPosition: 1:1 offset 0, position: 3:1 offset 23)`.
- `anElseSeparatedByAnotherDirectiveIsStillDangling` —
  `"@if a {x}\n@for b in c {d}\n@else {e}"` ⇒ `.danglingElse` (the boundary of
  step 2's walk-back rule, and the reason `anElseWithNoIf`'s `@for` case keeps
  passing).
- `anElseClauseThatIsNotAnIf` — `"@if a { x } @else foo { y }"` ⇒
  `.malformedElseClause(clause: "foo", position: 1:13 offset 12)` with the
  message from §4; `"@if a { x } @else ifx { y }"` ⇒ `clause: "ifx"`;
  and two negatives in the same test: `"@if a { x } @else if b { y }"` and
  `"@if a { x } @else if { y }"` both still parse (the second is the
  deliberately-unchanged empty condition — assert it yields
  `.elseIf(condition: "")`).
- `aDanglingElseWithAClauseIsStillDangling` — `"@else foo { y }"` ⇒
  `.danglingElse(position: 1:1)`, pinning step 5's ordering.

**`Tests/CumulusTemplatesTests/TemplatePropTests.swift`** — add to
`optionalityIsDecidedTextually`'s arguments: `("Optional < User >", false)`,
`("Swift.Optional<User>.Type", false)`, `("User?.Type", false)`,
`("[Optional<User>]", false)`, `("Dictionary<String, User?>", false)`. The
table is the doc's proof, so a doc that claims a miss and a detection that
silently stops missing it both fail.

**Golden fixtures** (`expected.diagnostics` only — these are rejected inputs;
the fixture name appears in the first line of each file, so a rename is a
content change too). Keep fixture comments free of braces and `@`-keywords
except where they are the subject (Goldens README trap):

- `diagnostic-component-crosses-block/` (renamed from
  `diagnostic-unclosed-directive-block/`, `input.html` byte-identical):
  ```
  diagnostic-component-crosses-block.html:3:1: error: <Card> is still open where the '@if' block opened at 2:1 closes — a component must open and close inside one block
      3 | <Card>
        | ^
  ```
- `diagnostic-closer-crosses-block/` (new) — `input.html`:
  ```
  <!-- props: x: Bool — deliberately broken: the closing tag sits inside a block its opening tag opened outside -->
  <Card>
  @if x {
  </Card>
  }
  ```
  ⇒ `4:1: error: '</Card>' is inside the '@if' block opened at 3:1, but its <Card> opened at 2:1, outside it — a component must open and close inside one block`.
- `diagnostic-else-separated/` (new) — `input.html`:
  ```
  <!-- props: a: Bool — deliberately broken: content separates the else arm from its if -->
  @if a {
    <p>yes</p>
  }
  <p>between</p>
  @else {
    <p>no</p>
  }
  ```
  ⇒ `6:1: error: '@else' is separated from its '@if' by content — the '@if' at 2:1 is closed; only whitespace may sit between its '}' and '@else'`.
- `diagnostic-malformed-else-clause/` (new) — `input.html`:
  ```
  <!-- props: a: Bool — deliberately broken: an else clause that is not an if -->
  @if a {
    <p>yes</p>
  } @else maybe {
    <p>no</p>
  }
  ```
  ⇒ `4:3: error: Malformed '@else' clause 'maybe' — write '@else' or '@else if …'`.

`diagnostic-dangling-else` and `diagnostic-unclosed-component` are untouched:
their inputs really are a dangling `@else` and a component with no closer
anywhere, so their sentences are still true. `diagnostic-unclosed-block` is
untouched and is a `LexError`, not the parser case being reworded.

No `codegen-*` golden, no `CompiledGoldens` copy and no `expected.tokens` /
`expected.ast` file changes: nothing in the lexer, the AST shape or the
emitter moves. `SourceLocationTests` (swiftc over generated code) is unaffected
— no generated Swift changes. There is no MongoDB or generator surface here.

## Non-Goals

- **Do not touch `TemplateProp.isOptional`'s detection.** Criterion 5 is
  satisfied by the doc; making `Optional < User >` parse means whitespace-
  tolerant Swift type parsing in a dependency-free target for a flag nothing
  reads for correctness.
- **Do not reject `@else if` with an empty condition.** It begins with `if`;
  ADR 0002 hands the missing condition to swiftc at the template line. The
  issue's Out of scope forbids any acceptance change beyond `@else <clause>`.
- **Do not make the parser collect diagnostics.** Lexer and parser are
  single-shot by design (the layering: lexer = spelling, parser = nesting,
  codegen = placement, collected). Reporting both the crossing *and* the
  unclosed tag is a different issue.
- **Do not add error recovery** — no "assume the `</Card>` was meant here and
  keep parsing".
- **Do not delete `ParseError.unclosedDirectiveBlock`.** It is the hand-built-
  stream defence and is pinned by an existing test; it only loses its
  source-reachable throw site.
- **Do not rename or restructure `ParseError` beyond the new cases**, and do
  not unify the two crossing cases into one case with a direction flag — two
  sentences is the whole point.
- **Do not reword `LexError.unclosedBlock`** or any diagnostic outside the five
  named here, however tempting the adjacency.
- **Do not refactor `TokenReader`'s `openBlocks`/`openComponents` into one
  stack.** It would make the two crossing cases fall out of one rule, and it is
  the right eventual shape — file it as a follow-up if it still looks worth it
  after this lands, not in this PR.

## Risks

- **The walk-back rule in step 2 is the only judgement call.** Skipping content
  nodes to find the `@if` can name an `@if` that is far above the `@else`
  (`@if a {x} <p>…20 lines…</p> @else {z}`). That is still the `@if` the
  developer meant, and the message names its line, so the caret and the text
  disagree by design — the caret is on the `@else`, which is where the edit
  goes. Reviewers should check that trade-off explicitly.
- **Nodes are not threaded into `directiveNode` today.** Passing them (or
  extracting the helper) touches the hot path of the parser; keep the signature
  change private and the walk `O(preceding nodes)` only on the throw path.
- **Update mode writes `expected.tokens`/`expected.ast` into rejected
  fixtures** (#36). Three new diagnostic fixtures means three chances to commit
  files the corpus convention forbids. Delete by hand and check `git status`
  before committing.
- **The fixture rename shows up as delete+add in some diff views.** Use
  `git mv` and keep the `input.html` byte-identical so the rename is
  detectable; a reviewer must be able to see that the *input* did not change,
  only the sentence.
- **The em dash, the `…` and the `'` quoting are load-bearing.** These strings
  are compared byte-for-byte in both unit tests and goldens; a stray ASCII
  hyphen or "..." will fail in two places at once, which is the intent.
- Low external risk otherwise: no dependency, no migration, no data, no
  cross-target change (`CumulusTemplates` stays dependency-free).

## Complexity Assessment

**medium** — the code is small and local to one file, but five wordings must be
right at once, two of them require new payload the parser has but never passed
along, one changes what the compiler accepts, and the change ripples into a
renamed fixture, three new fixtures, two rewritten tests and the Goldens README.
