# Review — issue #3 (parser and AST), PR #34

Branch `issue-3-parser-and-ast` @ 115acb9, base `origin/master`.
Verified empirically: `swift build`, `swift test` (86 tests, 13 suites, all
pass), `swift format lint -r` (clean), plus a scratch probe suite added to
`Tests/CumulusTemplatesTests/`, run, and deleted (`git status` clean).

## Blocking

### 1. A multi-line `@template(…)` header reports every prop on the wrong line

`Sources/CumulusTemplates/Parser.swift:349-357` composes the prop-list start as
the header token's position plus `"@template(".count`. But
`Sources/CumulusTemplates/Lexer.swift:165` captures the argument list through
`Self.trim(arguments)`, which strips leading whitespace *including newlines*.
`TemplateProp.absolute` (`TemplateProp.swift:206-222`) then treats source line 1
as template line `start.line`. For any header whose props do not begin on the
same line as `@template(`, every prop is reported one line early.

Measured (scratch probe, source with two filler lines then a 4-line header):

```
PROP post         reported 3:11 offset=38   ACTUAL 4:5  offset=43
PROP currentUser  reported 4:5  offset=54   ACTUAL 5:5  offset=59
PROP tags         reported 5:5  offset=78   ACTUAL 6:5  offset=83
```

This is user-visible today, not only via #8:

```
@template(
    post: Post,
    oops
)
->  error: 3:5: Malformed '@template' prop 'oops' — write 'label: Type'
```

`oops` is on line 4 col 5. Line 3 col 5 is inside the `post: Post` entry — the
caret lands on a *different, valid* prop.

Two reasons I am calling this blocking rather than a nit:

- `TemplateProp.parseList`'s own doc comment
  (`Sources/CumulusTemplates/TemplateProp.swift:64-68`) states the drift is "a
  caret off by the width of that gap, **never a wrong line**". That is false as
  written, and #4/#7/#8 are all documented as trusting these numbers. CLAUDE.md
  prime directive 3 ("honest about gaps") makes an overclaiming `///` a defect
  in its own right.
- Multi-line headers are the normal shape for a template with more than two
  props; this is not an exotic input.

Acceptance criterion 2 ("a malformed header is a diagnostic, not a crash") is
technically met, so if the maintainer prefers to defer, the minimum honest
action is to correct the doc comment and file the position fix against #8.

Fix direction (not applied): have the lexer emit the true start position of the
prop list alongside the trimmed source, instead of the parser reconstructing it
by character arithmetic — the parser's own comment already flags this as "the
only arithmetic in the parser".

Coverage gap that let it through: `TemplatePropTests.aPropOnALaterLineKeepsThat
LinesOwnColumn` passes a list that *starts* on line 1, which is exactly the case
the arithmetic gets right.

## Non-blocking

1. **`@else` after an HTML comment is a hard error.**
   `@if a { x }\n<!-- c -->\n@else { y }` -> `error: 5:1: '@else' has no matching
   '@if'`. The behaviour is deliberate and documented
   (`Parser.swift:elseChain`, `ParseError.danglingElse`), and the whitespace-only
   skip is the right minimum. But the *message* is wrong about the world: there
   is a matching `@if`, three lines up. Suggest a distinct wording or case, e.g.
   "'@else' is separated from its '@if' by content" naming the `@if`'s line.
   Same for `@if a {x} <p>y</p> @else {z}`.

2. **A component crossing a block boundary blames the block, and says "expected
   '}'" when the `}` is present.** `@if x {\n  <Card>\n}\n</Card>` ->
   `error: 1:1: Unclosed '@if' block — expected '}'`. This is intentional and
   pinned by `ParserErrorTests.aComponentCrossingOutOfABlockBlamesTheBlock`, and
   the choice of construct is defensible, but the sentence tells the developer to
   add a brace that is already there. The innermost unclosed construct is
   `<Card>` at 2:3, which is what they must actually fix. Consider a message that
   names the crossing rather than a missing brace.

3. **The mirror case reports similarly.** `<Card>@if a {</Card>}` ->
   `Unclosed <Card> — expected '</Card>'` at 1:1, with `</Card>` visible on the
   same line. Same class of wording issue as 2.

4. **`@else foo { … }` silently becomes `.elseIf(condition: "foo")`.**
   `elseIfCondition` returns the clause verbatim when it does not start with
   `if`, so `@else foo` and `@else ifx` both produce an `elseIf` arm
   indistinguishable in the AST from a real `@else if`. Documented on
   `ElseBranch`, and pushing the error to the Swift compiler is consistent with
   ADR 0002, but the resulting Swift will read `else if foo {` for source that
   never contained an `if`. Cheap alternative: reject a non-empty `@else` clause
   that does not begin with `if`.

5. **`Optional < User >` and `Swift.Optional<User>.Type` read as non-optional.**
   Consistent with the documented "textual hint" contract; noting only because
   `isOptional`'s doc enumerates its misses and these two are not in the list.

6. **`component-children` and `layout-basic` stay PENDING.** Both inputs parse
   cleanly today (proved by `ParserFullSyntaxTests`, which asserts their trees by
   hand). That is a sound workaround for `checkPending` failing a PENDING fixture
   that pins anything, but it means the two richest inputs in the corpus have
   their AST pinned in Swift rather than in a golden, so #7/#6 will have to move
   those assertions. Worth a note in `Goldens/README.md`.

## Acceptance criteria

**1. `TemplateAST` node types — MET.**
`Sources/CumulusTemplates/TemplateNode.swift` defines `NodeKind` with exactly
`.text`, `.interpolation(swift:)`,
`.directive(keyword:condition:children:elseBranch:)`,
`.component(name:attributes:children:)`, `.header(props:)`, `.layout(swift:)`,
label-for-label as specified, plus `.children` (`@children`, required by
ADR 0004 — an addition, not a substitution). `ElseBranch` makes an `@else` with
a following arm unrepresentable.

**2. Props parse into `(label, type-as-source, isOptional)`; malformed header is
a diagnostic — MET, with the position caveat above.**
`TemplateProp` carries `label`/`type`/`isOptional` (+`position`). Type source is
verbatim: `Dictionary<String, [Int]>` and `(Int, String) -> Bool` each stay one
prop (commas hidden by generics, tuples, arrows, string literals and comments
all verified). Malformed inputs all produce `ParseError`, never a trap:
`@template(post)`, `@template(x:)`, `@template(: Int)`, `@template(x: Int = 3)`,
`@template(children: String)`, `@template(post: Post,, user: User)` — probed,
all diagnostics. `isOptional`'s doc is honest: `[User]?` true, `[User?]` false,
`User!` false, `Optional<User>`/`Swift.Optional<User>` true, `(User)?` true,
`User?.Type` false, `[Optional<User>]` false, `Dictionary<String, User?>` false
— all confirmed by probe, all matching the doc.

**3. Blocks nest arbitrarily; `@if`/`@else if`/`@else` folds into one node —
MET.** Three-deep block nesting and a four-arm chain both parse into one node
(probed). Else-binding is correct in the case that matters:
`@if a { @if b { x } } @else { y }` binds the `@else` to the **outer** `@if`
(the inner `elseChain` probe sees `blockClose` and returns nil), and
`@if a { @if b { x } @else { y } } @else { z }` gives each `@if` its own arm.
`@else` inside a component's children chains correctly; `@else` with no `@if`
and `@else` after a `@for` are `danglingElse` at the `@else`. Whitespace-only
text between `}` and `@else` is dropped, across blank lines; anything else
breaks the chain (see non-blocking 1).

**4. Components nest, self-close, and mismatched closers name both tags and
their lines — MET.** `<Card><Row></Card></Row>` ->
`error: 1:12: Mismatched closing tag '</Card>' — expected '</Row>' to close the
<Row> opened at 1:7`. Both tags named; the opener's line:col is in the message,
the closer's is the diagnostic's own `position` and is printed by the formatter.
Self-closing yields the same node with empty children. `</Card>` with no opener
-> `unexpectedComponentClose`; `<Card>` unclosed at EOF -> `unclosedComponent` at
the `<`; nested same-name tags balance correctly.

**5. Unterminated blocks report where the block opened — MET.**
`unclosedDirectiveBlock` carries the `@`'s position and `unclosedComponent` the
`<`'s; the golden `diagnostic-unclosed-block` pins 3:3 (the `@for`) and
`diagnostic-unclosed-component` pins 3:3 (the `<Card>`), with EOF on lines 5 and
4 respectively. No path returns an EOF position.

**6. Struct, no global state, no dependencies — MET.**
`Parser` is a `public struct: Sendable` holding an immutable `[Token]`; the walk
lives in a `private struct TokenReader`. No `import` in any file under
`Sources/CumulusTemplates/`, no `@unchecked Sendable`, no static mutable state
(the one `static let templatePrefix` is a constant). `Package.swift:40` still has
`.target(name: "CumulusTemplates")` with no dependencies.

## Other checks

- **Goldens are honest.** No `expected.tokens` file was modified — the ten
  `expected.ast` files and three new diagnostic fixtures are pure additions. I
  cross-checked every `expected.ast` line against the already-blessed
  `expected.tokens` in the same fixture (strip prefix + indent, diff). Every
  difference is exactly a token the parser is supposed to consume —
  `blockOpen`/`blockClose`/`tagEnd`/`componentClose`, and the two whitespace
  text tokens between `@if` arms in `directive-if-else` — plus the expected
  `componentOpen`->`component` and `template "…"`->`template` + `prop` lines.
  No text payload dropped, reordered, or re-positioned; no invented position.
- **Defensive `ParseError` cases are genuinely unreachable from `Lexer`.**
  Probed: bare `}` and `@if a { x } }` -> `LexError.unmatchedClosingBrace`; bare
  `{` and `text { more` -> `LexError.unterminatedInterpolation`; stray `/>` and
  a trailing `title="z"` outside a tag lex as plain text; `@if a` with no block
  -> `LexError`. Hand-built streams do reach `unexpectedBlockOpen`,
  `unexpectedBlockClose` and `componentTagTokenOutsideTag` as diagnostics rather
  than index crashes, exactly as claimed.
- **`GoldenHarnessTests.updateModeBlessesOutput` change is the honest minimal
  consequence.** The assertion moved from `== ["expected.tokens"]` to
  `== ["expected.tokens", "expected.ast"]`: still an exact-equality check on the
  full list in pipeline order, so it still fails if a stage stops blessing or
  blesses out of order. It does not weaken the test, and no `GoldenRunner`
  update-mode behaviour changed.
- **Tests are real, not mocks.** Every parser test drives the real `Lexer` then
  the real `Parser` over real source; `ParserErrorTests` asserts whole `ParseError`
  values including `SourcePosition` line/column/offset, so a shifted position
  fails. The `structure` helper flattens positions only in the *structural*
  table, and positions are pinned separately in `Parser positions`. I confirmed
  the error suite fails for the right reasons by constructing each input by hand
  and observing the thrown case.
