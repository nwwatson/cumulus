# Issue #3: Parser and AST for the template language

## Understanding

`Sources/CumulusTemplates/Lexer.swift` (issue #2, merged) produces a flat,
position-carrying `[Token]` stream. Nothing consumes it yet. This issue adds
the second compiler stage: a `Parser` that turns that flat stream into a typed
tree — `TemplateAST` — that #4 (codegen) walks, and that #8 (diagnostics)
reads positions out of.

The parser is pure structure. It never looks inside a captured Swift payload
(the lexer already delimited those verbatim), it resolves no component names,
it checks no types. Its whole job is: pair `blockOpen`/`blockClose` into
nested `.directive` nodes, pair `componentOpen`/`componentClose` into nested
`.component` nodes, chain `@if` / `@else if` / `@else` into one node, split the
`@template(…)` header string into typed prop triples, and report a typed,
positioned diagnostic — never a crash, never a `fatalError`, never an
out-of-bounds index — for every malformed shape.

### Seven decisions this plan makes, because they are where it goes wrong

**1. "TypeSyntax-as-source" is raw text, not SwiftSyntax.** The acceptance
criterion's phrase names the *shape of the payload*, not a library.
CumulusTemplates has no dependencies, has zero `import` statements today, and
runs inside the build plugin; adding `swift-syntax` requires an ADR (CLAUDE.md)
and is not in scope. A prop's type is captured as the raw substring the
developer wrote, exactly as the lexer captures every other Swift payload:
`TemplateProp.type == "User?"`, `"[Post]"`, `"Dictionary<String, [Int]>"`. The
Swift compiler type-checks it downstream through `#sourceLocation`. **Do not
add a dependency to satisfy this criterion.**

**2. `isOptional` is decided textually, and the plan is honest about the
limit.** After trimming, a prop type is optional iff the type source ends in a
`?` at nesting depth zero, or matches the textual form `Optional<…>` /
`Swift.Optional<…>`. That gets `User?` (yes), `[User]?` (yes — the trailing `?`
is outside the brackets), `[User?]` (no — the `?` is inside), `Optional<User>`
(yes), `(Int, String)?` (yes), `T?` (yes), `User!` (**no** — an
implicitly-unwrapped optional is treated as non-optional; it is a `let`
property in the generated struct where IUO buys nothing, and Swift itself is
deprecating the form). What textual detection *cannot* see, and the doc comment
must say so: a `typealias MaybeUser = User?`, a generic parameter constrained
to an optional, or any optionality that only exists after type resolution. That
is acceptable because `isOptional` is not load-bearing for correctness — codegen
emits the type source verbatim into the generated struct either way. It exists
so a later stage (#7 component-call checking, `cumulus new` scaffolding) can ask
"may this prop be omitted?" without re-parsing. Document `isOptional` as *a
syntactic hint, not a semantic guarantee*.

Related: **default prop values are not part of the header syntax.** ADR 0002
and ADR 0004 write only `label: Type`; ADR 0004's `children: Slot = .empty`
default is *synthesized by codegen*, not written by the developer. So a `=` at
depth zero inside a prop is `ParseError.propDefaultValueUnsupported`, naming the
prop and its position. Rejecting a syntax no ADR granted is not new API surface;
granting it would be.

**3. The `@else` chain is built by the parser, one node deep in the tree.** The
lexer emits `@else if isPreview` as `.directive(keyword: .else, control: "if
isPreview")` and `@else` as `.directive(keyword: .else, control: "")` — it
invented no per-keyword rule, by design (`docs/plans/issue-2.md`). The parser
gives it structure:

- After parsing an `@if` (or an `@else if`) block's closing `}`, the parser
  looks ahead past *whitespace-only* `.text` tokens for a `.directive(.else, …)`.
  If it finds one, it consumes the whitespace and the directive, and attaches
  the arm as the `elseBranch` of the node it just finished. Only `@if` and
  `@else if` accept an `elseBranch`.
- The whitespace between `}` and `@else` is **dropped**, not emitted as a text
  node — it lies between arms of one construct, and emitting it would make
  codegen write `buffer.raw("\n")` between `}` and `else` in generated Swift,
  which is a Swift syntax error. Non-whitespace content between `}` and
  `@else` (e.g. `} <p>x</p> @else {`) means the `@else` is *not* part of the
  chain, so it is `ParseError.danglingElse` at the `@else`'s position.
- An `@else` at the start of a body, or after any non-if node, is
  `ParseError.danglingElse` — message: `'@else' has no matching '@if'`.
- The arm type is modelled so illegal states are unrepresentable rather than
  documented:

```
indirect enum ElseBranch: Equatable, Sendable {
    case elseIf(condition: String, children: [TemplateNode],
                next: ElseBranch?, position: SourcePosition)
    case elseBlock(children: [TemplateNode], position: SourcePosition)
}
```

  `.elseBlock` carries no `next`, so "`@else` followed by another arm" cannot be
  built. The alternative — `elseBranch: TemplateNode?` holding a `.directive`
  with keyword `.else` — matches the acceptance criterion's spelling more
  literally but permits `@else` → `@else` → `@else`, and requires codegen to
  re-derive which arm is terminal. The criterion names the *field*
  (`elseBranch:`), which this satisfies; take the typed enum.

**4. Error-position provenance: the lexer already owns most of it.** Check the
existing code before writing a duplicate mechanism. `TemplateScanner.scan()`
(`Sources/CumulusTemplates/Lexer.swift`) keeps a stack of open blocks and, at
EOF, throws `LexError.unclosedBlock(keyword:position:)` positioned at the `@`
of the directive that opened the block; a `}` with no open block is
`LexError.unmatchedClosingBrace`. **So the parser never sees an unbalanced
`blockOpen`/`blockClose` pair from `Lexer`, and must not re-implement that
check.** What is genuinely left to the parser, and what criterion 5 therefore
means here:

- **Unclosed component tags.** The lexer tracks no component nesting at all.
  `<Card>` with no `</Card>` reaches EOF as a balanced token stream. The parser
  reports `ParseError.unclosedComponent(name:position:)` at the `<` of the
  opening tag — the line the developer must edit.
- **Crossed nesting between a block and a component**, which is balanced at the
  token level and only visible in a tree: `<Card> @if x { </Card> }` and
  `@if x { <Card> } </Card>`. Reported at the *opening* construct that is
  violated: `unclosedComponent` at the `<Card>` in the first case,
  `ParseError.unclosedDirectiveBlock(keyword:position:)` at the `@if` in the
  second.
- **A defensive, unreachable-via-`Lexer` `unexpectedBlockClose`.** `Parser` is
  `init(tokens:)` and tests construct token arrays by hand, so an unexpected
  `blockClose` must produce a diagnostic, not an index crash. Document it as a
  defence against hand-built streams, not a duplicate of the lexer's check.

Every parser error carries the position of the construct that *opened*, never
EOF, which is what the criterion is asking for.

**5. Diagnostics: a sibling `ParseError` plus a shared protocol.** Do not extend
`LexError` — its cases are lexical constructs and its doc comment says so. Add
`ParseError: Error, Equatable, Sendable` shaped exactly like `LexError` (one
case per malformed construct, each carrying a `SourcePosition`, plus `position`
and `message` computed properties). Then add an internal-facing protocol so the
golden harness's single diagnostics channel keeps one code path:

```
public protocol TemplateDiagnostic: Error {
    var position: SourcePosition { get }
    var message: String { get }
}
```

`LexError` and `ParseError` both already have both members, so conformance is a
declaration with no body. `GoldenCompiler.describe(_ error:)` changes its
downcast from `as? LexError` to `as? TemplateDiagnostic` — **the rendered
string format is byte-identical**, so no existing `expected.diagnostics` file
changes. That is the check that this step landed cleanly.

**6. Golden harness: one new `GoldenStage` case, and the two PENDING fixtures
stay PENDING.** Add `case ast` to `GoldenStage` (filename `expected.ast`),
ordered immediately after `.tokens` in the enum so `GoldenRunner.compile`'s
"first stage to throw ends the run" semantics stay in pipeline order, plus a
`GoldenCompiler.produce` branch that lexes then parses. Consequences, exactly:

- The 10 fixtures that currently pin `expected.tokens` gain an `expected.ast`
  when update mode runs (`GoldenRunner.update` writes every producible stage).
  That is the point — the AST becomes pinned everywhere the tokens are.
- The 3 `diagnostic-*` fixtures throw in the lexer, so no stage produces
  output; they gain nothing and their `expected.diagnostics` must not change.
- **`layout-basic` and `component-children` stay PENDING and pin nothing.**
  Their `PENDING` files name #6 and #7 (layout and component *codegen*), not
  the parser; `GoldenRunner.update` skips pending fixtures entirely and
  `GoldenRunner.checkPending` fails any pending fixture that pins anything. Do
  not delete their `PENDING` files and do not add `expected.ast` to them. Their
  inputs get parser coverage from a unit test instead (see Test Strategy),
  exactly as issue #2 covered them with `LexerFullSyntaxTests`.
- `GoldenHarnessFixtures/` needs no change: check mode only compares
  expectation files that exist, `unavailable-stage` still pins `expected.swift`
  which is still `nil`, and `GoldenTests` runs update only over `Goldens/`.
- No `expected.tokens` file may change. If one does, lexer behaviour leaked
  into this issue and the change is wrong.

**7. Positions survive the parse boundary.** `TemplateNode` mirrors `Token`'s
shape — `struct TemplateNode { let kind: NodeKind; let position: SourcePosition }`
— so a node's position is non-optional and comes from the token that opened it
(the `<` for a component, the `@` for a directive, the `{` for an
interpolation, the first character of a text run). `ComponentAttribute` and
`TemplateProp` carry positions too, because #8 must point a caret at a bad
attribute, and #7 at a bad prop. Nothing in the parser constructs a
`SourcePosition` by arithmetic; it only copies one off a token.

### Interpretations flagged (not blocking)

- **A missing `@template` header is legal.** Most checked-in goldens
  (`plain-html`, `directive-if-else`, `component-call`, …) have no header;
  making one mandatory would turn the existing corpus red. `TemplateAST` holds
  `header: TemplateHeader?`. Whether a header is *required to compile* is #4's
  call, at the point it must emit a struct's stored properties.
- **`@template` / `@layout` placement.** No ADR states an ordering rule, so
  this plan enforces only what it can defend: at most one of each, and each
  must be at the top level of the file (not inside a directive block or a
  component's children) — `ParseError.duplicateHeader` /
  `.duplicateLayout` / `.headerNotAtTopLevel` / `.layoutNotAtTopLevel`.
  Header-must-come-first is *not* enforced, because the corpus has fixtures
  with a leading HTML comment and no ADR grants the stricter rule.
- **`@switch` body.** ADR 0002 and 0004 are silent, and issue #2's plan flagged
  the same gap. This plan enforces the one rule Swift forces: directly inside a
  `@switch` block, only `@case` / `@default` nodes and whitespace-only text may
  appear, and that whitespace is dropped (a `buffer.raw("\n  ")` between
  `switch x {` and `case …` is a Swift syntax error). Anything else is
  `ParseError.contentOutsideSwitchCase`. A `@case` or `@default` that is not
  directly inside a `@switch` is `ParseError.caseOutsideSwitch`. This is a
  restriction, not new syntax; it is a one-line addition to the conventions
  skill, not a `/design-api` run.
- **`children` is a reserved prop name (ADR 0004, "Decided edges").**
  `@template(children: String)` must be "a template-compiler error with a clear
  message, not a confusing Swift one", and prop parsing is the only place that
  can see it. Included: `ParseError.reservedPropName` when a prop named
  `children` is typed anything but `Slot`. The companion ADR-0004 rule —
  "`@children` zero times in a template that declares it is a *warning*" — is
  **not** included: warnings need a multi-diagnostic collection channel that
  does not exist until #8, and `parse()` throws on the first error.

## Milestone

**M0 — Compiler + skeleton** (PRD §5 line 183, §6 risk "template compiler is
the critical path", epic #17). `docs/issues/m0/README.md` orders the work
#9 → #2 → **#3** → #14 → #4 → …; #4, #6, #7 and #8 all list #3 as a
dependency.

**The Prose need that pulls it.** M0's acceptance is "clone → `bin/setup` →
`cumulus dev` → edited template rebuilds and renders", and the page it renders
is the ADR 0004 pair pinned as `Goldens/layout-basic/` — the direct descendant
of `prose-rails/app/views/layouts/application.html.erb`'s bare `yield` (ADR
0004 cites line 87) and `app/views/posts/show.html.erb`'s `if
@post.subtitle.present?` body. That page cannot be generated from a flat token
list: `@layout` must wrap the body as a `Slot` closure, and the `@if` body must
be *inside* that closure. The nesting is the tree, and the tree is this issue.

## ADR Coverage

**No new app-developer-facing API surface.** The syntax this parser structures
is already accepted: ADR 0002 (`@template` header, `{ expr }`, literal-Swift
`@` control flow, capitalized component tags with typed attributes, `@layout`)
and ADR 0004 (`children: Slot` declared, `@children` rendered, `children` a
reserved name). `TemplateAST`, `TemplateNode`, `TemplateProp`, `ParseError` and
`Parser` are compiler internals in a target no app developer imports; they are
`public` only so the compiler executable target (#10) can link them, exactly as
`Token` and `LexError` are.

Two decisions restrict, rather than extend, the surface, and both are recorded
here rather than in a new ADR: rejecting default values in a `@template`
header, and requiring `@case`/`@default` to sit directly inside a `@switch`.
Neither grants syntax an ADR does not already grant; if a Prose template later
needs either, that is a `kind:gap` issue. **No `/design-api` run is required
for this issue.**

## Files to Touch

### Sources

- `Sources/CumulusTemplates/TemplateNode.swift` — **new.** `struct
  TemplateNode { kind: NodeKind; position: SourcePosition }` and `indirect enum
  NodeKind` with `.text(String)`, `.interpolation(swift: String)`,
  `.directive(keyword: DirectiveKeyword, condition: String, children:
  [TemplateNode], elseBranch: ElseBranch?)`, `.component(name: String,
  attributes: [ComponentAttribute], children: [TemplateNode])`,
  `.header(props: [TemplateProp])`, `.layout(swift: String)`, `.children`
  (ADR 0004: "CumulusTemplates gains … one AST node"). Plus `enum ElseBranch`
  (shape in Understanding §3) and `struct ComponentAttribute { name: String;
  value: ComponentAttributeValue; position: SourcePosition }` reusing the
  lexer's existing `ComponentAttributeValue`. All `Equatable`, `Sendable`,
  documented with the ERB analogue and the "ERB has no tree" divergence the
  issue names.
- `Sources/CumulusTemplates/TemplateAST.swift` — **new.** The root:
  `struct TemplateAST { nodes: [TemplateNode] }` with computed `header:
  [TemplateProp]?` and `layout: String?` conveniences that find the hoisted
  nodes, so codegen does not scan the array by hand.
- `Sources/CumulusTemplates/TemplateProp.swift` — **new.** `struct TemplateProp
  { label: String; type: String; isOptional: Bool; position: SourcePosition }`
  — the criterion's triple, plus the position #7 needs — and the prop-list
  splitter that produces `[TemplateProp]` from the header's raw source: split
  on depth-0 commas tracking `()`/`[]`/`{}` *and* `<>` (with `->` consumed as a
  unit so a function type's `>` never decrements angle depth), reusing
  `SwiftSourceScanner`'s literal/comment awareness where a string or comment
  could hide a comma. Doc-comment the `isOptional` limits from Understanding §2.
- `Sources/CumulusTemplates/ParseError.swift` — **new.** The typed enum: one
  case per malformed construct (`danglingElse`, `mismatchedComponentClose`,
  `unclosedComponent`, `unexpectedComponentClose`, `unclosedDirectiveBlock`,
  `unexpectedBlockClose`, `malformedProp`, `propMissingType`,
  `propDefaultValueUnsupported`, `reservedPropName`, `duplicateHeader`,
  `duplicateLayout`, `headerNotAtTopLevel`, `layoutNotAtTopLevel`,
  `caseOutsideSwitch`, `contentOutsideSwitchCase`), each carrying a
  `SourcePosition`, with `position` and `message`.
  `mismatchedComponentClose` carries `expected: String`, `expectedPosition:
  SourcePosition`, `found: String`, `position: SourcePosition` so its message
  can name both tags *and both lines*, per the acceptance criterion.
- `Sources/CumulusTemplates/TemplateDiagnostic.swift` — **new.** The
  `position`/`message` protocol both error enums conform to, so #8 and the
  golden harness have one type to talk to.
- `Sources/CumulusTemplates/LexError.swift` — one line: add
  `TemplateDiagnostic` conformance. No case, message or position changes.
- `Sources/CumulusTemplates/Parser.swift` — **new.** `public struct Parser:
  Sendable { let tokens: [Token]; init(tokens: [Token]); func parse() throws ->
  TemplateAST }`, with the mutable walk in a `private struct TokenReader`,
  mirroring how `Lexer` hides `TemplateScanner`. No global state, no
  dependencies.

### Tests

- `Tests/CumulusTemplatesTests/ParserTests.swift` — **new.** Suites
  `@Suite("Parser")` (table-driven source → AST), `@Suite("Parser positions")`,
  `@Suite("Parser errors")`, `@Suite("Parser full syntax")`, following
  `LexerTests.swift`'s existing four-suite layout.
- `Tests/CumulusTemplatesTests/TemplatePropTests.swift` — **new.** The
  prop-list splitter in isolation, the way `SwiftSourceScannerTests` isolates
  the risky lexer unit.
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenStage.swift` — add `case
  ast` (after `.tokens`), the `produce` branch, `describe(_ ast: TemplateAST)`,
  and switch `describe(_ error:)` to `as? TemplateDiagnostic`.
- `Tests/CumulusTemplatesTests/Goldens/<10 token fixtures>/expected.ast` —
  **new files**, generated by update mode and read hunk by hunk before commit:
  `component-call`, `directive-for`, `directive-if-else`, `escaped-braces`,
  `html-passthrough`, `interpolation`, `nested-braces-in-expression`,
  `plain-html`, `swift-string-literal-braces`, `template-header`.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-mismatched-component/`,
  `.../diagnostic-unclosed-component/`,
  `.../diagnostic-malformed-header/` — **new fixtures**, `input.html` +
  `expected.diagnostics`, one parser error each, single-purpose per
  `.claude/commands/golden.md`.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — add the `expected.ast` /
  parser / #3 row to the stage table.
- `.claude/skills/cumulus-conventions/SKILL.md` — one line under the template
  rules: `@case`/`@default` live directly inside `@switch`, and `@template`
  props take no default values.

**Not touched:** `Package.swift` (no target, no dependency), `Lexer.swift`,
`Token.swift`, `SwiftSourceScanner.swift`, `Cursor.swift`,
`SourcePosition.swift`, `DirectiveKeyword.swift`, every `expected.tokens` file,
every existing `expected.diagnostics` file, `GoldenHarnessFixtures/`,
`GoldenRunner.swift`, `GoldenFixture.swift`, `GoldenDiff.swift`,
`Sources/CumulusView`, and the two `PENDING` markers.

## Order of Operations

Each step ends with `swift build && swift test` green.

1. **Node types, no parser.** Land `TemplateNode`, `NodeKind`, `ElseBranch`,
   `ComponentAttribute`, `TemplateAST`. Types only; verifiable by compiling and
   by a test that hand-builds the `layout-basic` tree and asserts `Equatable`
   and position access work.
2. **Diagnostics plumbing.** Land `TemplateDiagnostic` and `ParseError`, add
   the conformance to `LexError`, and switch `GoldenCompiler.describe(_
   error:)` to the protocol. Verifiable and *isolating*: no golden file may
   change in this step: the diagnostics format is byte-identical. If
   `git diff --stat Tests/.../Goldens` is non-empty, stop.
3. **Prop list parsing.** Land `TemplateProp` and its splitter with
   `TemplatePropTests`. Verifiable standalone, before any tree walking:
   `post: Post, currentUser: User?, tags: [String], index:
   Dictionary<String, [Int]>, render: (Int) -> String` splits into five props
   with the right optionality; `post` (no colon), `post:` (no type),
   `post: Post = x`, and `children: String` each raise the named diagnostic at
   the right position.
4. **Flat parse.** `Parser` handling `.text`, `.interpolation`, `.children`,
   `.templateHeader` (through step 3), `.layout` — no nesting yet, plus the
   at-most-one/top-level rules. Verifiable: `plain-html`, `interpolation`,
   `escaped-braces`, `template-header` parse to the expected flat trees.
5. **Directive blocks and the else chain.** `blockOpen`/`blockClose` recursion,
   `elseBranch` attachment with whitespace-only lookahead, `danglingElse`,
   `unexpectedBlockClose`, and the `@switch` body rule. Verifiable:
   `directive-if-else` yields exactly **one** top-level `.directive(.if, …)`
   node with a two-arm `ElseBranch` chain — this is the acceptance criterion
   made a single assertion — and `directive-for` yields the nested case.
6. **Components.** Nesting, self-closing, attributes, and the three component
   diagnostics including the crossed-nesting cases from Understanding §4.
   Verifiable: `component-call` parses; `<Card><Row></Card>` names both tags
   and both lines.
7. **Golden stage.** Add `GoldenStage.ast` + `produce` + `describe(_ ast:)`,
   run `CUMULUS_UPDATE_GOLDENS=1 swift test`, read every new `expected.ast`
   by hand, add the three new diagnostics fixtures, update
   `Goldens/README.md`. Confirm `git status` shows **no** modified
   `expected.tokens` and **no** modified pre-existing `expected.diagnostics`,
   and that `layout-basic` / `component-children` are untouched.
8. **Full-syntax sweep.** A unit test parses `Goldens/layout-basic/{input,
   layout}.html` and `Goldens/component-children/{input,card}.html` and asserts
   the whole tree — the coverage those PENDING fixtures cannot pin. This is the
   acceptance check for the ADR 0004 shapes.
9. **`/preflight`**: `swift format lint` → build → test, then the conventions
   skill line.

## Test Strategy

Swift Testing only (`@Test`, `#expect`, `@Suite`); no XCTest; no new dependency;
the real `Lexer` feeds the real `Parser` in every case — there is no seam to
mock and none should be introduced.

- **`@Suite("Parser")`** — table-driven `ParseCase { name, source, expected:
  [TemplateNode] }` via `@Test(arguments:)`, asserting the whole tree with
  `#expect`. Rows: plain text; text with escaped braces; interpolation; header
  with several props; header + layout + `@children`; `@if` alone; `@if/@else`;
  `@if/@else if/@else` (asserting **one** node with a two-arm chain);
  `@for` containing an `@if`; blocks nested three deep; `@switch` with two
  `@case`s and a `@default`; self-closing component; component with children;
  component containing a directive block; directive block containing a
  component; a component nested inside a component; attributes of both
  `ComponentAttributeValue` kinds.
- **`@Suite("Parser positions")`** — every node kind's `position` equals the
  position of the token that opened it, on a multi-line template; specifically
  that a directive's `elseBranch` arms carry the `@else`'s own position and not
  the `@if`'s, and that attributes carry their own. #8 inherits these numbers,
  so they are the contract (point 7).
- **`@Suite("Parser errors")`** — one `@Test` per `ParseError` case, asserting
  the *full error value* including its `SourcePosition` (the `LexerErrorTests`
  idiom): a `</Card>` closing an open `<Row>` (both names, both lines); an
  unclosed `<Card>` (position = the `<`, not EOF); a stray `</Card>`; crossed
  nesting in both directions; a dangling `@else`; `@case` outside `@switch`;
  markup directly inside `@switch`; two `@template` headers; a `@layout` inside
  an `@if`; and each malformed-prop case. Plus a hand-built token array with an
  orphan `blockClose`, proving `Parser` diagnoses rather than crashes on input
  `Lexer` would never emit.
- **`@Suite("Parser full syntax")`** — parses the four ADR-0004 files under the
  two PENDING golden directories and asserts the full trees (step 8).
- **`@Suite("Template props")`** in `TemplatePropTests.swift` — the splitter's
  bite cases: nested generics with commas, array and dictionary types, tuple
  types, function types (`(Int, String) -> Bool` is *one* prop), a comma inside
  a string literal in a type position, trailing commas, whitespace variations,
  and every `isOptional` row from Understanding §2 including the negative ones
  (`[User?]`, `User!`).
- **Goldens** — the authoring loop is `/golden` with
  `CUMULUS_UPDATE_GOLDENS=1`, output read by hand. Ten new `expected.ast`
  files, three new single-purpose parser-diagnostics fixtures.

### What changes in existing tests and goldens, and why it is not a regression

- **No existing test file changes.** `LexerTests`, `SwiftSourceScannerTests`
  and `GoldenHarnessTests` are untouched: no lexer type changes shape, and the
  harness's failure semantics are unchanged.
- **No existing golden expectation changes.** `expected.tokens` cannot change
  (the lexer is untouched) and `expected.diagnostics` cannot change (the
  protocol refactor renders the identical string). The only golden churn is
  *added* files. Treat any modification to an existing expectation as a defect
  in the change, not a refresh, and explain it hunk by hunk in the PR or revert
  it.
- **`layout-basic` and `component-children` do not change status.** They wait
  on #6/#7 codegen, not on the parser; un-PENDing them would pin a stage that
  does not exist, and `GoldenRunner.checkPending` fails a PENDING fixture that
  pins anything. Their coverage arrives as unit tests instead.

## Non-Goals

- **No codegen, no `#sourceLocation`, no generated Swift.** #4. Do not add
  `expected.swift` to any fixture and do not extend `GoldenCompiler.produce`'s
  `.swift` branch.
- **No semantic checks that need type information.** Unknown component names,
  wrong prop types, missing required attributes, whether `Layouts.Public`
  exists — all the Swift compiler's job downstream, per ADR 0002 and the
  issue's own out-of-scope note. In particular: do **not** cross-reference a
  `<Card>` call site against `card.html`'s header. That is #7.
- **No `swift-syntax`, no new dependency, no `Package.swift` change.** See
  Understanding §1. This is the single most likely way to get this issue wrong.
- **No changes to the lexer, the token set, or the token golden format.** If
  the parser wants a token the lexer does not emit, stop and say so rather than
  editing `Lexer.swift` — that is a scope change, not a detail.
- **No multi-diagnostic collection, no warnings, no caret snippets, no
  `file:line:col:` prefix.** `parse()` throws on the first error, exactly as
  `tokenize()` does. All of that is #8, which is blocked behind this.
  Consequently ADR 0004's "`@children` declared but never rendered" *warning*
  is out of scope; its reserved-name *error* is in.
- **No AST-level whitespace trimming or HTML normalization.** Text is preserved
  verbatim. The one exception is the whitespace dropped between `}` and
  `@else`, and directly inside a `@switch` body — both are required for
  generated Swift to compile, not aesthetic choices.
- **No un-PENDing of `layout-basic` or `component-children`, and no
  golden-harness refactor** beyond the one `GoldenStage` case, its `produce`
  branch, and the two `describe` functions.
- **No visitor protocol, no AST transformation pass, no source-reprinting.**
  Codegen walks the enum directly; a visitor is a speculative abstraction until
  a second consumer exists (CLAUDE.md prime directive 2). If #4 or #8 turns out
  to want one, file it then.
- **No regex-literal support** in captured Swift (documented gap, Amendment 1
  of `docs/plans/issue-2.md`), and **no `@template` default values** — file
  either as a gap if a real Prose template needs it.

## Risks

- **Header prop splitting is the sharpest edge.** Generic `<>` nesting versus
  `->` in a function type, commas inside a string literal in a default-ish
  position, and tuple types all live in one small function that has no Swift
  parser behind it. Mitigation: it is its own file with its own suite, landed
  in step 3 before any tree walking, and default values are rejected outright,
  which removes the hardest class of input.
- **The whitespace-drop rules are invisible until #4.** Dropping text between
  `}` and `@else`, and inside a `@switch` body, is correct for generated Swift
  but cannot be *proved* correct until codegen exists. If #4 finds the rule
  wrong, the fix is in the parser and the ten `expected.ast` goldens move with
  it. Mitigation: the dropped whitespace is asserted explicitly in
  `@Suite("Parser")` rows, so the behaviour is pinned and visible rather than
  incidental.
- **Ten new golden files land at once.** Each must be read, not skimmed —
  blessing a wrong tree pins it for #4, #6, #7 and #8 to be measured against.
  Mitigation: step 7 is a separate, reviewable step, and every fixture already
  has a hand-asserted unit-test counterpart.
- **`indirect enum` recursion depth.** A pathological template could recurse
  the parser deeply; M0-scale templates cannot. Do not add a depth limit
  speculatively; note it if a real template ever gets near it.
- **`ElseBranch` diverges from the criterion's literal spelling.** The criterion
  reads `.directive(keyword:condition:children:elseBranch:)`; a reviewer may
  read the typed `ElseBranch` enum as a deviation. The field name and node case
  are preserved exactly; only the *type of the field* is stronger. Justified in
  Understanding §3 — quote it in the PR description.
- **Concurrent work on #14.** #14 (CumulusView render runtime) is next in the
  order of work and touches no file here, but #4 depends on both. Land this
  before #4 starts.

## Complexity Assessment

**high** — the tree-building itself is ordinary recursive descent over an
already-balanced token stream, but this issue simultaneously invents the AST
that four downstream issues are written against, adds a second error taxonomy
plus the protocol that unifies it, splits Swift type syntax with no Swift
parser available, and adds a golden stage whose ten blessed files become the
contract for codegen.

---

## Amendment 2 — fix prop position provenance (PR #34 review)

Added after the review of PR #34
(`docs/reviews/issue-3-pr-34.md`), which found one blocking defect. The
six non-blocking diagnostic-wording items in that review are
**deliberately out of scope here** — they are wording, this is
correctness, and mixing them would blur the diff.

### The defect

Every prop in a multi-line `@template(…)` header reports the wrong line.
A header opening on line 3 with `post` on line 4 reports `3:11`;
`currentUser`, actually on line 5, reports `4:3`.

Two pieces disagree about where the payload starts. `Lexer.trim`
(Lexer.swift:311) drops leading whitespace and newlines from the captured
argument list, while `Parser` (Parser.swift:349) recomposes the prop-list
start as the header token's position plus `"@template(".count`. That
arithmetic is correct only when the payload begins immediately after the
paren — that is, only for single-line headers, which is exactly the shape
every existing test uses (`aPropOnALaterLineKeepsThatLinesOwnColumn`
starts its list on line 1).

It is user-visible today, not merely latent for #8: a malformed prop on
line 4 emits `error: 3:5: …`, a caret pointing at a different, *valid*
prop. And `TemplateProp.parseList`'s doc asserts the drift is "never a
wrong line", which is false — a wrong doc on position data that #4, #7
and #8 are documented as trusting is worse than the bug.

### The fix: carry the position, do not recompute it

Do **not** patch the arithmetic to account for trimming. Remove the
arithmetic. The lexer holds a `Cursor` that already tracks line and column
correctly through newlines, tabs and grapheme clusters; it is the only
component entitled to say where a byte is, and the parser should never do
character math on a `SourcePosition` again.

**Change:** `Lexer` captures the `SourcePosition` of the first
non-whitespace character of the argument list — the position `trim`
skipped to — and the token carries it alongside the trimmed source, so
`.templateHeader` and `.layout` each carry `(source, payloadPosition)`.
Shape that however reads best (an associated value, or a small
`RawSwift { source, position }` struct used by both cases); the
requirement is that the parser reads a position rather than deriving one.
`Parser.templatePrefix` and the `+ "@template(".count` arithmetic are
deleted, and `TemplateProp.parseList` takes the payload position as its
origin.

Note that prop positions *within* the payload are still derived by walking
the payload string, which is correct — that walk starts from a true
position instead of a guessed one. Whether that walk itself handles
newlines inside the prop list is part of this fix: the multi-line header
is the whole point.

**Fallout:** `.templateHeader` / `.layout` change shape, so
`GoldenCompiler.describe(_ tokens:)` may render them differently. If the
token line format moves, `template-header/expected.tokens` and any other
fixture with a header moves with it — regenerate and read every hunk. No
`expected.ast` may change except where a position was genuinely wrong.

### Tests

- A multi-line `@template(` header — the opening paren on its own line,
  props on subsequent lines, the closing paren on its own — asserting each
  prop's line and column against the source, in the parser positions
  suite. This is the case the existing suite structurally could not catch.
- The same header preceded by filler lines, so a wrong *base* line is
  caught as well as a wrong offset.
- A multi-line header with a malformed prop, asserting the diagnostic's
  reported position is the offending prop's own line.
- Tabs and a non-ASCII prop label or type in a multi-line header.
- A multi-line `@layout(…)` too, since it shares the mechanism.

### Doc correction

`TemplateProp.parseList`'s "never a wrong line" claim is deleted. Whatever
the fixed behaviour actually guarantees is what the doc states — verified,
not asserted.

### Verification

`bin/check` green. No `expected.ast` moves except a genuinely corrected
position; every `expected.tokens` hunk read if the token format changes.
