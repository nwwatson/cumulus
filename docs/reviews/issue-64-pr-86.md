# Review: PR #86 — issue #64

Branch `issue-64-closing-tag-matches-nothing`, one commit `d3eb02d` on `a7cd316`.

**Verdict: approve.** No Blocking findings. Every message below was produced by running `TemplateCompiler` from a scratch package against this branch (17 inputs, including the four AC strings and their neighbours), not read off the diff. `swift test --filter CumulusTemplatesTests` passes (325 tests); the new golden is discovered and run; `swift format lint --strict` is clean on the three touched Swift files.

## Acceptance Criteria

- [x] **`<Card>@if a {</Row></Card>` names `</Row>`, not `<Card>`, no `expected '</Card>'`** — met on the substituted input, and the substitution is right. The literal AC string (no `}`) produces `1:7 Unclosed '@if' block — expected '}'` from the *lexer*, before and after this PR; that is true of the input, never reaches `Parser.swift`, and cannot have produced the `1:1 Unclosed <Card>` the issue quotes. The input that does — `<Card>@if a {</Row>}</Card>`, the #35 review's — now gives `1:14 '</Row>' closes nothing — no <Row> is open` (`Parser.swift:166-178`; `ParserTests.aClosingTagInsideABlockThatMatchesNothingNamesItself`; golden `diagnostic-unexpected-close-in-block`). Names `</Row>`, does not mention `<Card>` or `expected`. The closing comment on #64 should flag the substitution, since the box as written names a lexer input.
- [x] **`<Card>@if a {</Row>}` keeps a true message; choice commented** — met. Same `unexpectedComponentClose` at 1:14, which is true and is the first fault in stream order. The choice *not* to stay `unclosedComponent` is deliberate and stated in the `Parser.swift:154-165` comment ("the next compile's fault under first-error-wins") and in the doc for `theSameClosingTagWithNothingAfterItIsStillTheFault`.
- [x] **The `component.name == name` comment states what is true of each branch** — met. "Every open component is an ancestor of `openBlocks.last`" holds (a component's children parse under `.componentChildren`); "`.block`/`.switchBody` is only ever created by `blockBody`, which pushes `openBlocks` first" verified at `Parser.swift:308-312`. The `unclosedComponent` fall-through at line 176 is unreachable from `Lexer` output and kept as the hand-built-stream defence, consistent with `componentTagTokenOutsideTag`/`unclosedDirectiveBlock`.
- [x] **`<Card></Row></Card>` unchanged** — met. Still `.mismatchedComponentClose` at 1:7 with the full sentence; that path (`.componentChildren`, `Parser.swift:144-152`) is untouched. Newly pinned in full by `aMismatchedClosingTagOutsideABlockIsUnchanged`.

Out-of-scope rule holds: no input changed verdict, only which existing string it receives. No `ParseError` case added, no message text changed, no existing test or golden touched.

Neighbours probed and true at HEAD: outer match `<Outer><Card>@if a {</Outer>}</Card></Outer>` → crossing message naming `<Outer>` at 1:1 (was a false `Unclosed <Card>`); two-block nesting names the innermost block; already-closed `<Row>` before or inside the block → "closes nothing"; `@switch`/`@case`/`@for` bodies → "closes nothing"; `@if a {</Card>}` and top-level `</Card>` unchanged.

Tests as code: all four assert the full enum payload with offsets *and* the rendered message *and* the position string. The golden `expected.diagnostics` matches the compiler's output byte for byte.

## Blocking

None.

## Should Fix

None.

## Nits

- `ParseError.swift:54` now says `unclosedComponent` is "a component tag that reaches the end of the file". True for every `Lexer`-reachable throw; the two hand-built-stream defences (`Parser.swift:176`, `:421`) also use it. A "(or a malformed token stream)" would make it exact.
- Nothing pins the issue's literal no-brace spelling as a `LexError`; the plan says "pinned" but means "recorded in the plan". A one-line `LexerTests` case would make the substitution the tests' record. Optional.
- `Parser.swift:154-165` is a twelve-line comment on a three-branch `if`; it is accurate, which is what AC3 asks — at the upper end of what this file does elsewhere.
