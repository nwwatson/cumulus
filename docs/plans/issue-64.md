# Issue #64: Template diagnostics: a closing tag that matches nothing blames the open component

## Understanding

One parser branch is wrong about the world. In `TokenReader.parseNodes`, the
`.componentClose(name)` arm reached from *inside a directive block* (context is
`.block`/`.switchBody`, not `.componentChildren`) does this today
(`Sources/CumulusTemplates/Parser.swift:154-176`):

- if the closer names the innermost open component → `componentCloseCrossesBlockOpen` (#35, correct);
- otherwise → `unclosedComponent(name: <innermost open component>)`, i.e.
  `Unclosed <Card> — expected '</Card>'` pointed at `<Card>`.

That fall-through blames a construct that is not the fault and, when `</Card>`
follows, says `expected '</Card>'` with `</Card>` on screen — the exact shape
#35's criterion 3 was opened to remove. The fault is the closer itself:
`</Row>` names a component that is not open.

**Flag — the issue's verbatim repro is not the input it describes.** The body
writes `<Card>@if a {</Row></Card>` (no `}`) and quotes
`1:1 Unclosed <Card> — expected '</Card>'`. Probed on `master` (scratch
package against this worktree's `CumulusTemplates`, 2026-09-23), that exact
string produces the *lexer* error `1:7 Unclosed '@if' block — expected '}'`,
which is true of it (there is no `}`) and is out of this issue's scope. The
message the body quotes is what the review's input
`<Card>@if a {</Row>}</Card>` (`docs/reviews/issue-35-pr-63.md`, Should Fix 1)
produces, and the body's "`</Card>` present at 1:20" is that same input
mis-counted (it is at 1:21). This plan is written against the review's input —
the one that actually reaches the branch the issue names — and pins the
no-brace spelling as **unchanged** so the substitution is explicit and tested.
No other reading of the issue is possible: the branch it cites by line number
is the one that produces the quoted string.

Shape chosen (the issue's "suggested shape", confirmed by the probe): the
branch looks the closer's name up in the *whole* `openComponents` stack.

- A match anywhere in the stack → `componentCloseCrossesBlockOpen` naming that
  component. Matching the innermost entry is #35's case and is unchanged;
  matching an *outer* entry (`<Outer><Card>@if a {</Outer>}…`) is new and is
  true of the source: the closer sits inside `openBlocks.last`, and every open
  component is an ancestor of that block, so it opened outside it.
- No match → `unexpectedComponentClose(name:)`: `'</Row>' closes nothing — no
  <Row> is open`. `openComponents` is pushed by every non-self-closing
  `componentNode` before its children are parsed and popped after, so "no
  `<Row>` is open" is a checkable fact about the source, not a guess.
- `unclosedComponent` in this arm survives only as the unreachable defence for
  "a component is open but no block is" (a `.block` context is created only by
  `blockBody`, which pushes `openBlocks` first), in the same spirit as
  `unclosedDirectiveBlock`.

For the no-closer variant `<Card>@if a {</Row>}` (criterion 2) the choice is
`unexpectedComponentClose` too, deliberately: it is true of the input, it is
the first fault in stream order, and the parser is single-shot — the still-open
`<Card>` is reported on the next compile, at EOF, exactly as it is for every
other first-fault-wins parser error. The comment in `Parser.swift` says so.

**Truth table** — derived, not sampled, from the three contexts that can hold a
`.componentClose` token outside its own component's children and the three
ways the name can relate to the stack. Every row was run on the patched
scratch copy; the "after" column is the compiler's output, not a prediction.

| Context | `name` vs `openComponents` | Before (`master`) | After | Every clause true? |
|---|---|---|---|---|
| `.topLevel` | stack is empty | `unexpectedComponentClose` | unchanged | yes — nothing is open |
| `.block` / `.switchBody`, no component open (`@if a {</Card>}`) | stack is empty | `unexpectedComponentClose` | unchanged | yes |
| `.block` / `.switchBody` | matches innermost | `componentCloseCrossesBlockOpen` (#35) | unchanged | yes |
| `.block` / `.switchBody` | matches an outer entry | `unclosedComponent(innermost)` — false when the inner closer follows | `componentCloseCrossesBlockOpen(outer)` | yes: the block is innermost, so the outer component opened before, i.e. outside, it. The skipped inner component is not mentioned and nothing false is said about it; once the crossing is fixed the skip surfaces as `mismatchedComponentClose` |
| `.block` / `.switchBody` | matches nothing | `unclosedComponent(innermost)` — false when its closer follows | `unexpectedComponentClose(name)` | yes: the stack is complete, so "no `<Row>` is open" holds whether `<Row>` was never written, was already closed (`<Card><Row></Row>@if a {</Row>}</Card>`), or was closed inside the same block (`<Card>@if a {<Row></Row></Row>}</Card>`) |
| `.block` with `openBlocks` empty | any | `unclosedComponent` | unchanged, commented unreachable | n/a — cannot be built by `parseNodes` |
| `.componentChildren` (`<Card></Row></Card>`) | — | `mismatchedComponentClose` | unchanged (never enters this branch) | yes, already |

Acceptance criteria against this: (1) `<Card>@if a {</Row>}</Card>` names
`</Row>`, does not say `expected` — met by row 5; (2) `<Card>@if a {</Row>}`
gets the same true message, choice commented — row 5; (3) the comment is
rewritten to state each branch's truth — Files to Touch; (4)
`<Card></Row></Card>` unchanged — row 7, pinned by a test. Out-of-scope rule
holds: no input changes verdict, only message.

## Milestone

**M0 — Compiler + skeleton** (PRD §5; epic #17). `docs/issues/m0/README.md:133`
carries the unticked box `#64 — Template diagnostics: a closing tag that
matches nothing blames the open component (from #35 review; AC3 shape on a
neighbouring input)`.

Prose need: the same one #35 named — M1 ports every Prose page as a
hand-written `.html` template, and PRD §4.2 accepts "diagnostics quality is
our responsibility" as the cost of HTML-first templates. A stray closing tag
inside an `@if` is the ordinary shape of a mistake when an ERB partial's
conditional wraps half a component; #8's caret makes a message that blames the
wrong construct actively misleading rather than merely vague.

## ADR Coverage

**No new API surface.** No new syntax, construct, type, or `ParseError` case;
the two cases used already exist and their `message` text is unchanged. ADR
0002 governs (template language locked; expression faults belong to swiftc via
`#sourceLocation`) and is untouched. Per the diagnostic-layering rule this is
the compiler-refusal class with no acceptance change at all — narrower even
than #35. `/design-api` is not required; the strings pinned below are what gets
reviewed.

## Files to Touch

- `Sources/CumulusTemplates/Parser.swift` — `.componentClose` arm (lines
  154-176): look the name up across `openComponents`, throw
  `componentCloseCrossesBlockOpen` on any match, `unexpectedComponentClose` on
  none, keep `unclosedComponent` only as the commented unreachable defence;
  rewrite the comment so each branch's claim is true (criterion 3).
- `Sources/CumulusTemplates/ParseError.swift` — doc comments only:
  `unexpectedComponentClose` ("no open component" → "no open component of that
  name — at the top level, or inside a block whose open components are all
  named otherwise"); `unclosedComponent` drops "or the end of an enclosing
  block", which has been `componentCrossesBlockClose` since #35 (adjacency
  fix, same file, same defect class — stale claim of truth).
- `Tests/CumulusTemplatesTests/ParserTests.swift` — `Parser errors` suite:
  four new tests (below). No existing test changes.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-unexpected-close-in-block/`
  — new fixture: `input.html` + `expected.diagnostics`.
- `docs/issues/m0/README.md` — tick the `#64` box in the same PR (CLAUDE.md).

Deliberately **not** touched: `Lexer.swift`, `LexError.swift`,
`Diagnostic.swift`, `TemplateCompiler.swift`, `Goldens/README.md` (its
reachability paragraph is still accurate: both cases already have fixtures and
neither joins the unit-tested-only list), every existing golden
(`diagnostic-unclosed-component` is the EOF path at `Parser.swift:194`,
`diagnostic-unexpected-component-close` is the top-level row,
`diagnostic-closer-crosses-block` is the innermost-match row — none enters the
changed branch), and `GoldenHarnessFixtures/` (none pins either message —
checked by grep).

## The exact strings (the deliverable)

No `message` arm changes. What changes is *which* existing string an input
receives. Rendered by `Diagnostic.render`; positions are token positions
(`token.position` of the closer, `component.position`, `block.position`) — no
arithmetic on a `SourcePosition`, per `ParseError`'s doc.

### Criterion 1 — `<Card>@if a {</Row>}</Card>` (the review's input)

Was: `1:1: error: Unclosed <Card> — expected '</Card>'`.

Now: `.unexpectedComponentClose(name: "Row", position: SourcePosition(line: 1, column: 14, offset: 13))`

```
t.html:1:14: error: '</Row>' closes nothing — no <Row> is open
    1 | <Card>@if a {</Row>}</Card>
      |              ^
```

### Criterion 2 — `<Card>@if a {</Row>}` (no closer)

Was: `1:1: error: Unclosed <Card> — expected '</Card>'`.

Now: identical to criterion 1 — same case, same payload, same `1:14`, same
text. The `<Card>` left open is the *next* compile's error.

### The issue's literal spelling — `<Card>@if a {</Row></Card>` (unchanged)

```
t.html:1:7: error: Unclosed '@if' block — expected '}'
    1 | <Card>@if a {</Row></Card>
      |       ^
```

`LexError.unclosedBlock`, before and after; true of the input. Pinned only so
the substitution in Understanding is on record.

### Criterion 4 — `<Card></Row></Card>` (unchanged)

`.mismatchedComponentClose(expected: "Card", expectedPosition: 1:1 offset 0, found: "Row", position: 1:7 offset 6)`

```
t.html:1:7: error: Mismatched closing tag '</Row>' — expected '</Card>' to close the <Card> opened at 1:1
    1 | <Card></Row></Card>
      |       ^
```

### Outer-match row — `<Outer><Card>@if a {</Outer>}</Card></Outer>` (changed)

Was: `1:8: error: Unclosed <Card> — expected '</Card>'` (with `</Card>` at 1:30).

Now: `.componentCloseCrossesBlockOpen(name: "Outer", openPosition: 1:1 offset 0, keyword: .if, blockPosition: 1:14 offset 13, position: 1:21 offset 20)`

```
t.html:1:21: error: '</Outer>' is inside the '@if' block opened at 1:14, but its <Outer> opened at 1:1, outside it — a component must open and close inside one block
    1 | <Outer><Card>@if a {</Outer>}</Card></Outer>
      |                     ^
```

Same case through two blocks —
`<Outer>@if a {<Card>@for x in y {</Outer>}}</Card></Outer>` → `1:34: '</Outer>'
is inside the '@for' block opened at 1:21, but its <Outer> opened at 1:1, …` —
names the innermost block, which is the true one.

### Unchanged neighbours (verified, not pinned by new tests)

- `@if a {</Card>}` → `1:8: '</Card>' closes nothing — no <Card> is open`
- `<Card>@if a {</Card>}` → `1:14: '</Card>' is inside the '@if' block opened at 1:7, but its <Card> opened at 1:1, outside it — …` (#35's `theMirrorCrossingOnOneLine`)
- `<Card><Card>@if a {</Card>}</Card></Card>` → `1:20 … opened at 1:13, but its <Card> opened at 1:7 …` — `last(where:)` picks the innermost `Card`, as `.last` did.

### Golden — `diagnostic-unexpected-close-in-block`

`input.html` (comment is brace- and `@`-keyword-free; name mirrors
`diagnostic-unexpected-component-close` + the block that distinguishes it):

```
<!-- props: a: Bool — deliberately broken: the closing tag inside the block names a component that is not open -->
<Card>
@if a {
</Row>
}
</Card>
```

`expected.diagnostics` (exactly; the fixture name is inside the file):

```
diagnostic-unexpected-close-in-block.html:4:1: error: '</Row>' closes nothing — no <Row> is open
    4 | </Row>
      | ^
```

## Order of Operations

Each step leaves `swift build` and `swift test` green.

1. **Pin the four inputs on `master` behaviour first?** No — three of the
   four new tests would fail before the fix and there is no format change to
   separate out. Start with the code.
2. **`Parser.swift` — the branch.** Replace lines 154-176 with:
   ```swift
   if let component = openComponents.last(where: { $0.name == name }) {
       if let block = openBlocks.last {
           throw ParseError.componentCloseCrossesBlockOpen(
               name: component.name,
               openPosition: component.position,
               keyword: block.keyword,
               blockPosition: block.position,
               position: token.position
           )
       }
       throw ParseError.unclosedComponent(name: component.name, position: component.position)
   }
   throw ParseError.unexpectedComponentClose(name: name, position: token.position)
   ```
   (this is the exact patch the strings above were produced from). Rewrite the
   comment to say, per branch: a closer naming *any* open component crosses
   the innermost block, which every open component is an ancestor of, so
   "opened outside it" holds for an outer match as much as the innermost one;
   a closer naming *no* open component closes nothing, whatever follows —
   `<Card>@if a {</Row>}` included, whose still-open `<Card>` is the next
   compile's fault, first-error-wins; the `unclosedComponent` fall-through is
   unreachable (a `.block` context exists only under `blockBody`, which pushes
   `openBlocks` first) and is kept as the hand-built-stream defence. Do not
   claim "either way".
3. **`ParseError.swift` — two doc comments** (Files to Touch). No case, no
   `position`/`message` arm changes; `swift build` proves it.
4. **`ParserTests.swift` — `Parser errors` suite**, four tests (Test Strategy).
   Run `swift test --filter ParserErrorTests`.
5. **Golden.** Create the fixture directory with `input.html` only; bless with
   `CUMULUS_UPDATE_GOLDENS=1 swift test --filter CumulusTemplatesTests.GoldenTests`
   (the `--filter` must be the type name; the suite display name matches
   nothing). Update mode is diagnostic-only for a rejected fixture, so only
   `expected.diagnostics` appears; confirm with `git status --porcelain` that
   nothing else under `Goldens/` changed — every existing `diagnostic-*` must
   be byte-identical. Diff the blessed file against the text pinned above.
6. **Gate.** `swift format lint -r .`, `bin/check`, tick `#64` in
   `docs/issues/m0/README.md`, state the gate result in the PR body. The CLI
   generator is untouched, so `CUMULUS_GENERATOR_BUILD=1` is not owed.

## Test Strategy

Swift Testing, `@Suite("Parser errors")` in
`Tests/CumulusTemplatesTests/ParserTests.swift`, using its existing
`error(_:)` helper. `ParseError` is `Equatable`: each test compares the whole
value (payload + `SourcePosition` line/column/offset) **and** asserts
`thrown.message == "…"` verbatim and `thrown.position.description` — no
substring where the message is the point, per the issue.

Added:

- `aClosingTagInsideABlockThatMatchesNothingNamesItself` —
  `"<Card>@if a {</Row>}</Card>"` ⇒ `.unexpectedComponentClose(name: "Row",
  position: SourcePosition(line: 1, column: 14, offset: 13))`; message
  `"'</Row>' closes nothing — no <Row> is open"`; `position.description ==
  "1:14"`; plus `#expect(!thrown.message.contains("expected"))` — the literal
  defect criterion 1 names, mirroring `theMirrorCrossingOnOneLine`.
- `theSameClosingTagWithNothingAfterItIsStillTheFault` —
  `"<Card>@if a {</Row>}"` ⇒ the identical error value and message. Doc
  comment on the test states the deliberate choice (criterion 2): the closer
  is the first fault; the open `<Card>` is reported once it is gone.
- `aClosingTagCrossingIntoABlockMayNameAnOuterComponent` —
  `"<Outer><Card>@if a {</Outer>}</Card></Outer>"` ⇒
  `.componentCloseCrossesBlockOpen(name: "Outer", openPosition:
  SourcePosition(line: 1, column: 1, offset: 0), keyword: .if, blockPosition:
  SourcePosition(line: 1, column: 14, offset: 13), position:
  SourcePosition(line: 1, column: 21, offset: 20))`; full message from the
  outer-match section; `"1:21"`.
- `aMismatchedClosingTagOutsideABlockIsUnchanged` — `"<Card></Row></Card>"` ⇒
  `.mismatchedComponentClose(expected: "Card", expectedPosition:
  SourcePosition(line: 1, column: 1, offset: 0), found: "Row", position:
  SourcePosition(line: 1, column: 7, offset: 6))` and the full message
  `"Mismatched closing tag '</Row>' — expected '</Card>' to close the <Card>
  opened at 1:1"` (criterion 4; the existing
  `aMismatchedClosingTagNamesBothTagsAndBothLines` is multi-line and
  substring-only, so this is the one-line, full-text pin).

Existing tests: none change. `anUnclosedComponentPointsAtWhereItOpened` (EOF
path), `aClosingTagThatClosesNothing` (top level), `theMirrorCrossingOnOneLine`
and `aClosingTagCrossingIntoABlockNamesBothEnds` (innermost match) all sit on
rows the table marks unchanged. If any of them moves, the implementation has
gone past the branch.

Golden: `Goldens/diagnostic-unexpected-close-in-block/` as pinned above, run
by `GoldenTests` on discovery. No existing golden changes and none may — a
diff under any other `diagnostic-*` directory is a regression, not a refresh.
No `expected.tokens`/`.ast` may appear beside the new fixture (update mode
will not write them for a rejected input; if they appear, something else is
wrong).

## Non-Goals

- **No new `ParseError` case.** A "closer inside a block that also skips an
  inner component" case, or a "closer matches nothing *and* the component is
  never closed" case, would be two-fault messages; the existing single-fault
  strings are true, and first-error-wins is the parser's contract.
- **No lookahead** to decide between `unexpectedComponentClose` and
  `unclosedComponent` by "whether `</Card>` follows" (the issue's wording
  "only when nothing follows" read literally). The closer is the fault
  whether or not `</Card>` follows; the no-closer input gets a true message
  without scanning ahead.
- **No change to the no-brace input** `<Card>@if a {</Row></Card>` — it is a
  lexer error and true.
- **No change to `mismatchedComponentClose`** or to what
  `.componentChildren` context does with a wrong closer; criterion 4 says
  leave it.
- **No wording edits** to `unclosedComponent`, `unexpectedComponentClose` or
  `componentCloseCrossesBlockOpen` messages; the existing goldens that pin
  them stay byte-identical.
- **No collected/multi-error parser.** Reporting both `</Row>` and the open
  `<Card>` at once is the lexer/parser single-shot rule from
  `TemplateCompiler`; changing it is a separate issue.
- **No edit to `Goldens/README.md`'s reachability list** — nothing joins or
  leaves it.
- **No edits to `docs/reviews/issue-35-pr-63.md` or `docs/plans/issue-35.md`**;
  they record what was true at review time.

## Risks

- **Column miscounts.** Hand-counting gave `</Row>` at 1:13; the probe says
  1:14 (offset 13). Every position above is probe output — copy them, do not
  re-derive.
- **Golden self-test coupling.** None: `GoldenHarnessFixtures/` pins neither
  message (grepped). If `bin/check` reports a `GoldenHarnessTests` failure,
  it is unrelated to this change.
- **`last(where:)` vs `.last`.** For the innermost-match rows the two agree by
  construction (the innermost entry *is* the last), so #35's tests and golden
  are unaffected; the only behavioural widening is the outer-match row, which
  the truth table justifies.
- **swift-format.** `lineLength` is 110; the `throw ParseError.unclosedComponent(name:position:)`
  line in the patch fits on one line at that width, but run the formatter
  rather than eyeballing it.

## Complexity Assessment

**low** — one `if let` rewritten in one arm of one switch, two doc comments,
four tests and one two-file fixture; no new case, no acceptance change, no
golden refresh, and every string was produced by running the patched compiler
rather than predicted. Agrees with `complexity:low`.
