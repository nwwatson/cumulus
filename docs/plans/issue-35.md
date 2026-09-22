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

> **Superseded in part by "Amendment: review round 1" below.** The sentence
> above is false for an `@else` that follows a chain which already ends in a
> bare `@else`, and its `— the '@if' … is closed; only whitespace may sit
> between its '}' and '@else'` clause points one arm too early when the chain
> ends in `@else if`. The amendment splits the first input out into a new case
> and pins a narrowed string for this one. Read the amendment for both.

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


## Amendment: review round 1 (PR #63)

Filed against `issue-35-diagnostics-name-the-real-fault` @ `e6d3314`; the
review is `docs/reviews/issue-35-pr-63.md`. This amendment covers **only** the
blocking finding — the review's two Should-Fix items and its nits are out of
scope here. The seven sections above stand as written except where this
amendment says otherwise.

### The finding

`strayElseError` (`Parser.swift:251-266`) walks back past content nodes, stops
at the first `.directive(.if, …)`, and returns `elseSeparatedFromIf` without
asking whether that `@if`'s chain already ends in a bare `@else`. Four shapes
therefore get a sentence that is false about the source (reviewer's probe at
`e6d3314`, reproduced here as the acceptance table for the fix):

| Input | `e6d3314` says | Why it is false |
|---|---|---|
| `@if a {x} @else {y} @else {z}` | `1:21 … separated … by content …` | only whitespace is between them |
| `@if a {x}@else {y}@else {z}` | same, `1:19` | *nothing* is between them |
| `@if a {x} @else if b {y} @else {z} @else {w}` | same, `1:36` | same |
| `@if a {x} @else {y} <p>q</p> @else {z}` | same, `1:30` | content is there, but the prescribed remedy (remove it) lands on row 1 — it cannot fix the template |

This is the defect class the issue exists to remove, so the plan, not just the
code, was wrong: §1 above never considered a chain that is already terminal.

### 1. New case, not `danglingElse` — and why

Reuse of `danglingElse` is rejected. Its text is
`'@else' has no matching '@if'`, and for `@if a {x} @else {y} @else {z}` there
**is** a matching `@if` at 1:1 — it is matched, closed, and out of arms.
Falling back to it would trade a specific falsehood for a vague one, which is
the same trade `master` made and the same one this issue was opened to undo.
The parser already holds everything an honest sentence needs — the `@if` node's
position and, through `ElseBranch.position`, the terminal arm's — so the honest
case costs one enum case and one message, no new plumbing.

```swift
/// A second terminal `@else` on a chain that already ends in one (or an
/// `@else if` after that terminal arm). Position: the offending `@else`;
/// `ifPosition`: the `@if` that owns the chain; `terminalElsePosition`: the
/// `@else` already holding the slot.
case elseAfterTerminalElse(
    ifPosition: SourcePosition,
    terminalElsePosition: SourcePosition,
    position: SourcePosition
)
```

Message, pinned:

```
'@else' has nothing to attach to — the '@if' at 1:1 already ends with the '@else' at 1:11
```

i.e. `"'@else' has nothing to attach to — the '@if' at \(ifPosition) already ends with the '@else' at \(terminalElsePosition)"`.

Rendered, for `@if a {x} @else {y} @else {z}`:

```
posts/show.html:1:21: error: '@else' has nothing to attach to — the '@if' at 1:1 already ends with the '@else' at 1:11
    1 | @if a {x} @else {y} @else {z}
      |                     ^
```

Every clause is checkable against the source: the `@if` exists (named), it ends
with an `@else` (named, with its line), and this one therefore has no arm. It
prescribes no remedy, because there are two (delete this arm, or merge it into
the existing one) and the parser cannot know which was meant.

**Where the check goes.** In `strayElseError`'s `.directive(.if, _, _, let
elseBranch)` arm: walk `elseBranch` to its tail; a tail of `.elseBlock(_, let
p)` yields `.elseAfterTerminalElse(ifPosition: node.position,
terminalElsePosition: p, position:)`; `nil` or a `.elseIf` tail keeps
`.elseSeparatedFromIf`. Mirror codegen's private `hasTerminalElse` shape or
walk the chain inline — do not make `hasTerminalElse` non-private or shared
across stages for this.

### 2. §1's string, narrowed

With the terminal-chain inputs split off, everything still reaching
`elseSeparatedFromIf` is an `@if` whose chain has a free slot, separated by
content. The remaining looseness is `its '}'`: when the chain ends in
`@else if`, the brace the developer must close up to belongs to that arm, not
to the `@if`. Revised string, replacing §1's:

```
'@else' is separated from its '@if' by content — the '@if' at 1:1 is closed; only whitespace may sit between the '}' that closes its last arm and '@else'
```

i.e. `"'@else' is separated from its '@if' by content — the '@if' at \(ifPosition) is closed; only whitespace may sit between the '}' that closes its last arm and '@else'"`.

(If a reviewer prefers the shorter original, the only input it is loose for is
an `@else if` tail — `@if a {x} @else if b {y} <p>q</p> @else {z}` — where
"its '}'" names a brace one arm too early. It is loose, not false; the longer
string is chosen because this issue is about exactness.)

Consequence: `Goldens/diagnostic-else-separated/expected.diagnostics` and the
two unit tests that pin this text
(`anElseAfterACommentNamesTheIfItIsSeparatedFrom`,
`contentBetweenAnIfAndItsElseBreaksTheChain`) are re-blessed in this
amendment's commit. That is not a regression: the verdict on both inputs is
unchanged, only the clause naming which brace.

### 3. The two doc comments that repeat the false claim

Both are prose, so pin the claims rather than the characters:

- **`ParseError.elseSeparatedFromIf`** (`ParseError.swift:18-23`) currently
  says "An `@else` whose `@if` is closed and separated from it by something
  other than whitespace." It must add the precondition it silently assumes:
  *the `@if`'s chain still has a free slot — a chain already ending in a bare
  `@else` is `elseAfterTerminalElse`, because there the content between is not
  the fault and removing it would not help.*
- **`ParseError.danglingElse`** must keep its current framing ("follows no
  `@if` at all") and gain the second sibling: *an `@else` whose `@if` is full
  is `elseAfterTerminalElse`; this case is only for an `@else` no `@if`
  precedes at all.*
- **`Parser.strayElseError`** (`Parser.swift:251-266`) says "An `@if` there
  means the arms were pulled apart", which is exactly the false claim. It must
  say: *an `@if` there forks on its chain — a chain with a free slot means the
  arms were pulled apart (`elseSeparatedFromIf`); a chain already ending in a
  bare `@else` means this `@else` has no slot whatever lies between, so the
  content, if any, is not the fault (`elseAfterTerminalElse`).*

### 4. Tests and fixture

`@Suite("Parser errors")`, full message text plus whole-value enum equality
(line, column and offset), per the issue's Tests section. Offsets given here
are hand-counted from the source strings; the implementer takes the authority
from the failing assertion.

Added:

- `anElseAfterATerminalElseSaysTheChainIsFull` — three spellings in one test:
  `"@if a {x} @else {y} @else {z}"` ⇒ `.elseAfterTerminalElse(ifPosition: 1:1
  offset 0, terminalElsePosition: 1:11 offset 10, position: 1:21 offset 20)`
  plus the full message; `"@if a {x}@else {y}@else {z}"` ⇒ terminal 1:10
  offset 9, position 1:19 offset 18 (the no-whitespace-at-all row, which is
  where "separated by content" was most obviously false);
  `"@if a {x} @else if b {y} @else {z} @else {w}"` ⇒ terminal 1:26 offset 25,
  position 1:36 offset 35.
- `contentAfterATerminalElseIsStillAFullChain` —
  `"@if a {x} @else {y} <p>q</p> @else {z}"` ⇒ `.elseAfterTerminalElse`
  (terminal 1:11, position 1:30). This is the row that proves the new case
  wins over `elseSeparatedFromIf` even when content *is* present, which is the
  reviewer's fourth row and the one a naive "only when nothing is between"
  guard would get wrong.
- `anElseIfAfterATerminalElseIsTheSameFault` —
  `"@if a {x} @else {y} @else if c {z}"` ⇒ `.elseAfterTerminalElse`, same
  message. See §5 for why the sentence still leads with `'@else'`.
- `aChainEndingInElseIfIsStillSeparation` (the negative that pins the fork) —
  `"@if a {x} @else if b {y} <p>q</p> @else {z}"` ⇒ `.elseSeparatedFromIf`
  with the narrowed string of §2.

Changed: `anElseAfterACommentNamesTheIfItIsSeparatedFrom` and
`contentBetweenAnIfAndItsElseBreaksTheChain` take §2's narrowed text; their
enum payloads and positions do not move.

**Golden fixture: yes, one.** The Goldens README's rule is one `diagnostic-*`
fixture per error case a template can reach, and `elseAfterTerminalElse` is
reachable from ordinary source. Add `diagnostic-else-after-else/` with
`input.html`:

```
<!-- props: a: Bool — deliberately broken: a second else on a chain that already ends in one -->
@if a {
  <p>yes</p>
} @else {
  <p>no</p>
} @else {
  <p>never</p>
}
```

⇒ `expected.diagnostics` only:

```
diagnostic-else-after-else.html:6:3: error: '@else' has nothing to attach to — the '@if' at 2:1 already ends with the '@else' at 4:3
    6 | } @else {
      |   ^
```

No second fixture for the `@else if`-after-terminal spelling: same case, same
sentence, and the corpus pins cases, not spellings — the unit test covers it.
Delete any `expected.tokens`/`expected.ast` update mode writes into the new
fixture (the #36 trap).

### 5. Every other shape reaching `strayElseError`

Enumerated, not assumed. An `@else` reaches `strayElseError` only when
`elseChain()` did not consume it, and the classification depends solely on the
preceding siblings *in the same node list*. The shapes:

| Shape | Verdict after the fix | True? |
|---|---|---|
| No preceding nodes, or only content nodes | `danglingElse` | yes — no `@if` precedes it at all |
| Nearest non-content node is `@for` / `@while` / `@switch` / `@case` / `@default` | `danglingElse` | yes for the input the issue probes (`@for a in b {x}\n@else {y}`). For `@if a {x} @for b in c {d} @else {e}` there *is* an `@if` in the file that no longer matches; the sentence "no matching `@if`" is still true of this `@else`, and this was `danglingElse` on `master` too — considered, left alone, not a regression of this PR |
| Nearest non-content node is `.header` / `.layout` | `danglingElse` | yes |
| `.directive(.if)` with `elseBranch == nil` | `elseSeparatedFromIf` | yes — `elseChain` skips whitespace only, so content is necessarily between |
| `.directive(.if)` whose chain tail is `.elseIf` | `elseSeparatedFromIf` | yes, and the remedy works (§2's narrowed clause names the right brace) |
| `.directive(.if)` whose chain tail is `.elseBlock` | `elseAfterTerminalElse` | yes — the new case |
| `@else if <cond>` after a terminal `@else` | `elseAfterTerminalElse` | yes. The sentence leads with `'@else'` while the source reads `@else if c`; accepted deliberately — the fault is identical (no slot), and branching the message on the clause buys a word and costs a case. Flagged here so a reviewer sees it was chosen, not missed |
| `@else foo` after a terminal `@else` | `elseAfterTerminalElse`, *not* `malformedElseClause` | yes — the clause is never inspected on the stray path, matching the already-pinned `aDanglingElseWithAClauseIsStillDangling`; there is no chain to attach the clause to, so the missing slot is the earlier fault |
| `@else` inside a component's children (`<Card>@if a {x} @else {y} @else {z}</Card>`) | same fork, against the children's own node list | yes |
| `@else` in a component's children whose `@if` is outside (`@if a {x}<Card>@else {y}</Card>`) | `danglingElse` — the outer `@if` is not in that list | yes; an `@else` cannot cross a component boundary, and the message claims nothing about the outer `@if` |
| `@else` inside a block, against that block's node list (`@if a { @if b {x} @else {y} @else {z} }`) | `elseAfterTerminalElse` naming the *inner* `@if` | yes |
| `@else` directly inside a `@switch` body (`@switch v { @else {x} }`) | `danglingElse`, because `directiveNode`'s `.else` arm throws before the switch-body check | yes of the `@else`; that it is not `caseOutsideSwitch` is pre-existing behaviour, unchanged here, and named only so it is on the record |

No shape in that list is mis-described after the fix. The list is the set of
`TemplateNode.NodeKind` cases that can precede an `@else` in a node list, taken
case by case from the enum, plus the three node-list contexts (`topLevel`,
`block`/`switchBody`, `componentChildren`) — not a sample.

### Amendment: files to touch

- `Sources/CumulusTemplates/ParseError.swift` — the new case, its `position`
  and `message` arms, §2's narrowed `elseSeparatedFromIf` string, and the two
  doc comments in §3.
- `Sources/CumulusTemplates/Parser.swift` — the chain-tail fork inside
  `strayElseError`, and its doc comment.
- `Tests/CumulusTemplatesTests/ParserTests.swift` — four tests added, two
  re-texted.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-else-after-else/` — new.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-else-separated/expected.diagnostics`
  — re-blessed for §2's string.

Nothing else moves: no lexer, codegen, AST-shape, `CompiledGoldens` or
`expected.tokens`/`expected.ast` change, and the Goldens README needs no edit
(its unreachable-case list is unaffected — the new case is reachable and has
its fixture).

### Amendment: complexity

**low** — one enum case, one chain walk in a function that already exists, one
narrowed string, three doc comments, four tests, one fixture, and one golden
re-blessed. The thinking was the expensive part and it is above.
