# Review: PR #33 — Lexer: complete the token set for the locked template syntax (issue #2)

Base `origin/master` (94ea7da) … head `issue-2-lexer-token-set` (e4e67f2).
Reviewed against issue #2's acceptance criteria first, CLAUDE.md second,
`docs/plans/issue-2.md` as context only.

Verification performed in the worktree: `swift build`, `swift test`
(48 tests, 10 suites, all pass), `swift format lint -r -s` on
`Sources/CumulusTemplates` and `Tests/CumulusTemplatesTests` (clean), plus a
throwaway probe suite driving `SwiftSourceScanner` and `Lexer` over ~45
constructed counterexamples. The probe file was deleted; `git status` is clean
apart from this review and the untracked `.claude/agent-memory/`.

## Blocking

**None.** Every acceptance criterion is met. The findings below are real but
none of them breaks a criterion or a CLAUDE.md rule.

## Non-blocking

### 1. Bare Swift regex literals silently truncate a captured expression
`Sources/CumulusTemplates/SwiftSourceScanner.swift:40` — the `/` case only
distinguishes `//` and `/*`; anything else advances one character. So a Swift
5.7+ regex literal containing a brace ends the expression early:

```
input:  { a = /}/ }
capture: " a = /"      (the `}` inside the regex closed the interpolation)
```

This is the failure mode the plan itself names as the whole risk of this unit —
"getting one wrong silently truncates an expression, and the failure surfaces
much later as an unreadable Swift compile error in generated code." Regex
literals in a template expression are exotic, and Swift's own lexer needs
parser feedback to disambiguate `/`, so not handling them is defensible. What
is not defensible is that the type's doc comment enumerates exactly what it
understands ("string literals …, line and nested block comments, and nested
`()`, `[]`, `{}`") and does not say regex literals are outside that set. Add a
sentence naming the gap, or reject a `/…/` that swallows the closer.

Everything else I could construct scans correctly. Verified by running:
`f("", "}")`; `""==""`; `["": ""]`; `#"""\n} text\n"""#`; `#"\#(a["}"])"#`;
`"a\\"`; `#"a\##(b)"#`; `/*/ } */`; `"/* } "`; `a / *b`; `x // }\n y`;
`"""\na""b\n"""`; `\.name`; a stray `)` at depth 0; `x == ""` and
`["a": 1]` as directive control clauses. `hashesFollow` / `closingQuotes` get
`#"a"##` and `##"a"# }"##` right.

### 2. An unterminated attribute expression is reported as an unterminated tag
`Sources/CumulusTemplates/Lexer.swift:258-261` — `<Card title={ x` throws
`unterminatedComponentTag`, whose message is
`Unterminated <Card> tag — expected '>' or '/>'`. The developer's actual
mistake is an unclosed `{ … }`, and the caret points at the `<`, not the brace.
Criterion 5 ("messages name the construct") is satisfied in the aggregate —
every other error names the right thing — but this one names the wrong
construct. `LexError.unterminatedInterpolation` at the `{` would read better,
or a dedicated case. The quoted-literal path
(`Lexer.swift:277-279`) has the same shape.

### 3. `hashesFollow`'s doc comment contradicts its implementation
`Sources/CumulusTemplates/SwiftSourceScanner.swift:147-154` — the comment says
"True when **exactly** `count` `#` characters sit at `offset` … exactly,
because `#"a"##` closes at the first `#`." The loop checks *at least* `count`.
The behaviour is right (`#"a"##` does close at the first `#`, leaving a stray
`#`, which is what Swift does); the word "exactly" describes a check the code
does not perform, which will mislead the next person who edits this.

### 4. HTML-legal spacing around `=` is rejected on a component tag
`Sources/CumulusTemplates/Lexer.swift:255` — `cursor.match("=")` runs
immediately after the identifier, so `<Card title = "x" />` throws
`componentAttributeMissingValue`. Ordinary HTML permits whitespace around `=`.
Consistency with the surrounding markup argues for a `skipWhitespace()` on
either side; the current error message at least explains the two accepted
forms.

### 5. `<script>` / `<style>` bodies still need `\{` escapes
Criterion 6 lists `<script>`/`<style>` bodies under "passes through
untouched", while the issue's own out-of-scope note excludes raw-text lexer
modes — the two cannot both be honoured, and the PR resolves it in favour of
the exclusion (which matches ADR 0002 and the plan's non-goals). Confirmed
behaviour: `<style>.a { color: red; }</style>` lexes the CSS block as an
interpolation; `<script>function f() { return 1; }</script>` likewise.

Worth being explicit about, because the `html-passthrough` golden's `<style>`
and `<script>` lines are escaped (`\{ color: red; \}`) — so the fixture
demonstrates the escape rule, not brace-free passthrough of real CSS. The
fixture's own comment says as much ("only \{ \} need escaping") and the
Goldens README documents the trap. This is honest, not a hidden failure, but
the criterion is only met as scoped.

### 6. A literal backslash cannot immediately precede a literal brace
`Sources/CumulusTemplates/Lexer.swift:41-45` — `a \\{ b` produces the text
`a \{ b`: the first backslash falls through to text, the second consumes the
brace as an escape. There is no `\\` escape, so a backslash directly before a
brace is unwritable. Unlikely in HTML; worth a line in ADR 0002's escape rules
if it ever bites.

### 7. Nits
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenStage.swift:78` —
  `componentClose \(name)` is 14 characters + a space, so it lands one column
  right of every other padded label (`text`, `interpolation`, `componentOpen`,
  `attribute`, `tagEnd`, `template`, `layout`, `directive`). Cosmetic, but the
  whole point of the padding is diff legibility.
- Uppercase legacy HTML (`<H1>`, `<BR>`, `<TABLE>`) lexes as a component.
  That is ADR 0002's rule ("components are templates invoked as capitalized
  tags") applied literally, so it is settled, not a bug — but it will surprise
  someone porting an email template.
- Tab width: a tab counts as one column
  (`Sources/CumulusTemplates/Cursor.swift:44-53`). `SourcePosition` documents
  the grapheme-cluster decision but not the tab decision; one more sentence
  would close it.

## Acceptance criteria

- **`Token` gains cases for the `@template(...)` header, `@layout(...)`,
  `@`-directives (`@if`, `@else`, `@for`, `@while`, `@switch`/`@case`), block
  open/close braces, component open/close/self-closing tags, and component
  attributes (`name={ expr }` and `name="literal"`) — MET.**
  `Sources/CumulusTemplates/Token.swift:8-70` defines `.templateHeader`,
  `.layout`, `.children`, `.directive(keyword:control:)`, `.blockOpen`,
  `.blockClose`, `.componentOpen`, `.componentAttribute` with a
  `ComponentAttributeValue.expression`/`.literal` pair, `.componentTagEnd(selfClosing:)`
  and `.componentClose`. `DirectiveKeyword` covers `if`/`else`/`for`/`while`/
  `switch`/`case` plus `default` (a superset, justified: a `@switch` without
  `@default` is not exhaustive in Swift). Every case is exercised by
  `LexerTests.cases` and by the `template-header`, `directive-if-else`,
  `directive-for`, `component-call` goldens. `ComponentAttributeValue` keeps
  the two attribute forms as distinct typed cases rather than a string, per
  CLAUDE.md's "no stringly-typed APIs".

- **Swift expression bodies are captured as raw source with correct
  brace-depth tracking, including braces inside Swift string literals,
  character literals, comments, and closures — MET.**
  `SwiftSourceScanner.scanBalanced` (`SwiftSourceScanner.swift:20-61`) tracks
  `()`/`[]`/`{}` depth and delegates to literal- and comment-aware scanners.
  Confirmed by running the counterexamples in Non-blocking §1: plain,
  multiline, and raw strings with arbitrary `#` counts; `\(…)` and `\#(…)`
  interpolation containing closures and braces; `//` and nested `/* /* */ */`
  comments; trailing closures. Swift has no character-literal syntax, so that
  clause of the criterion has no referent — brace-in-`Character("}")` is the
  string-literal path and works. The one unhandled hider is a bare regex
  literal (Non-blocking §1), which I judge a documentation gap rather than an
  unmet criterion: the criterion enumerates strings, comments and closures,
  and all three are correct.
  `Tests/CumulusTemplatesTests/SwiftSourceScannerTests.swift` pins 19 of these
  as a parameterized table against the real scanner — no mocks, and each row
  asserts the exact captured substring, so a truncation by one character
  fails.

- **`\{` and `\}` continue to escape literal braces in text — MET.**
  `Lexer.swift:41-45` and `67-70`; `LexerTests` row "text and escaped braces";
  the `escaped-braces` golden is unchanged apart from its position prefix, and
  `html-passthrough` adds a second case.

- **Every token carries a source position (line + column, not just an offset)
  — MET.** `Token.position` is non-optional (`Token.swift:49-57`);
  `SourcePosition` carries `line`, `column` *and* `offset`
  (`SourcePosition.swift:12-27`). `Cursor` is the single place that advances
  offset/line/column together (`Cursor.swift:43-59`), which is the right
  structural guarantee — no call site can compute a position by hand.
  Positions are now part of the golden format, so any drift is a diff.
  Spot-checked `component-call/expected.tokens` by hand against
  `input.html`: `2:7`, `2:22`, `2:33`, `2:34`, `3:15`, `3:35`, `3:47`, `3:49`
  are all exactly right.
  Probed for sanity on the awkward inputs: `\r\n` is one line break and a lone
  `\r` is one line break (Swift treats `\r\n` as a single `Character`); a tab
  is one column; `héllo { a }` puts the interpolation at `1:7`; a ZWJ emoji
  family (`👨‍👩‍👧`) counts as one column; `e` + U+0301 counts as one. The
  grapheme-cluster choice is documented on `SourcePosition:9-11` along with
  the caveat that UTF-16-counting editors will disagree.

- **`LexError` messages name the construct and point at the offending
  line/column — MET, with the one wrong-construct case in Non-blocking §2.**
  `LexError.swift:8-90`: nine typed cases, each carrying a `SourcePosition`,
  each `message` naming the template construct and never the Swift inside it.
  Positions point where a developer must edit — the opening `{` for an
  unterminated interpolation, the `@` for an unclosed block (verified:
  `diagnostic-unclosed-block` reports `3:3`, the `@for` line, not EOF).
  `LexerErrorTests` asserts the full error value, position included, for all
  nine paths.

- **Ordinary HTML — attributes, `<script>`/`<style>` bodies, comments, doctype
  — passes through untouched — MET as scoped; see Non-blocking §5 for the
  brace caveat.** `Lexer.swift:196-200` gates `<` on a capitalized ASCII name,
  so `<div>`, `<!DOCTYPE`, `<!--`, `<x-widget />` and `a < b` are text.
  `Lexer.swift:114-125` gates `@` on a closed keyword table, so `@media`,
  `@apply`, `@iffy`, `@children_of` and `nick@example.com` are text (all six
  probed). The `html-passthrough` golden and the `plain-html` golden pin a
  single `text` token for a whole document.

## Golden files

The claim that the pre-existing expectations were regenerated prefix-only
checks out. Stripping `^[0-9]+:[0-9]+ ` from each modified `expected.tokens`
reproduces the `origin/master` file byte for byte, for all six:

| file | result |
| --- | --- |
| `GoldenHarnessFixtures/mismatched-tokens/expected.tokens` | identical after prefix strip |
| `GoldenHarnessFixtures/passing/expected.tokens` | identical after prefix strip |
| `Goldens/escaped-braces/expected.tokens` | identical after prefix strip |
| `Goldens/interpolation/expected.tokens` | identical after prefix strip |
| `Goldens/nested-braces-in-expression/expected.tokens` | identical after prefix strip |
| `Goldens/plain-html/expected.tokens` | identical after prefix strip |

No token text, and no token *sequence*, changed for any pre-existing input.
The three `expected.diagnostics` files change `offset N` to `line:col`, which
is the acceptance criterion itself, and the harness's `describe(_ error:)`
change is the only reason. No silently-edited expectation.

`layout-basic` and `component-children` really do pin nothing: each holds only
`PENDING` plus its inputs, and `GoldenRunner.checkPending`
(`GoldenHarness/GoldenRunner.swift`) actively fails a PENDING fixture that
pins any expectation, so the marker cannot go stale unnoticed. Their inputs are
not left uncovered — `LexerFullSyntaxTests` lexes all four files
(`input.html`, `layout.html`, `card.html`) and asserts the full token-kind
stream, which is the honest way to get lexer coverage without pinning codegen
that does not exist.

The five new goldens each exercise what they claim: `template-header`
(`@template`/`@layout`/`@children`), `directive-if-else` (the else-if-else
chain, including `@else` with an empty control clause), `directive-for`
(nested blocks), `component-call` (literal attribute, expression attribute,
self-closing, children, close tag), `swift-string-literal-braces` (brace in a
string, in a block comment, and in a raw string), `html-passthrough` (doctype,
comment, script, style, quoted attributes, `@` in text), and
`diagnostic-unclosed-block` (a new error path). All are discovered
automatically by `GoldenFixture.all` and run as individual parameterized
cases.

## Tests

`LexerTests` and `SwiftSourceScannerTests` are Swift Testing suites driving
the real lexer over real source and asserting exact values — no mocks, no
protocol seams. I confirmed they bite rather than rubber-stamp by constructing
counterexamples and running them; where a row asserts a captured substring,
truncating by one character fails the row. Coverage of the error paths is
complete (all nine `LexError` cases). `GoldenHarnessTests` still pins the
harness's own failure behaviour, and `mismatched-tokens` remains deliberately
wrong.

Gaps worth a follow-up row rather than a change here: no test pins the
`\r\n`/tab/non-ASCII column behaviour I probed by hand (the `Lexer positions`
suite has a CRLF line test but nothing on columns), and nothing pins the
regex-literal behaviour in either direction.

## CLAUDE.md compliance

- Swift 6 strict concurrency: all new public types are `Sendable`; no
  `@unchecked Sendable` anywhere in `Sources/`.
- CumulusTemplates stays dependency-free: no `import` statements at all in
  `Sources/CumulusTemplates/`, and `Package.swift` is untouched.
- Public API documented with `///` including the Rails/ERB analogue —
  `Token`, `TokenKind` (per case), `SourcePosition`, `LexError`,
  `DirectiveKeyword`, `Lexer` all name the ERB or Rails counterpart and, where
  it matters, the deliberate divergence. Internal types (`Cursor`,
  `SwiftSourceScanner`, `TemplateScanner`) are documented too.
- Typed errors: `LexError` is an enum of structured cases with typed payloads;
  no stringly-typed API. `ComponentAttributeValue` likewise.
- Swift Testing only; no `XCTest` reference in `Tests/`.
- `swift format lint -r -s` is clean on the changed sources and tests.
