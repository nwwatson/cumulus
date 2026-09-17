# Issue #8: Diagnostics that point at template lines

## Understanding

The compiler already knows *where* and *what* went wrong. Every `LexError`,
`ParseError` and `CodegenError` conforms to `TemplateDiagnostic` (a
`position: SourcePosition` and a one-sentence `message`), every position is
the construct the developer must edit (pinned by `Lexer positions`,
`Parser positions` and the nineteen `diagnostic-*` goldens), and codegen
emits `#sourceLocation(file:line:)` around every statement carrying
developer-written Swift. What does not exist is the *presentation* and the
*collection*:

- Nothing renders `file:line:col: error: message` with a source snippet and
  caret. The golden harness's `GoldenCompiler.describe(_ error:)` writes
  `error: 3:3: message` — a test-only stand-in the #4/#6 plans explicitly
  left for #8 to replace.
- Nothing carries a severity. `CodegenWarning` (from #6) mirrors
  `TemplateDiagnostic` but deliberately conforms to nothing; the harness
  *forbids* a warning because it has no channel to pin one.
- Nothing collects. `Lexer.tokenize()`, `Parser.parse()` and
  `TemplateCodegen.emit()` each throw on the first error, and there is no
  driver a caller (the golden harness today, #10's plugin executable
  tomorrow) can hand a file to and get back "the Swift, or the diagnostics".
- The `#sourceLocation` mapping was verified by hand in the #4 PR body,
  never by a test.

So this issue is: (1) a `Diagnostic` value with severity, file, position,
message, snippet, and one renderer whose output is the product; (2) a
`TemplateCompiler` driver that runs lexer → parser → type name → codegen for
one file and returns every diagnostic it can, plus the Swift when there is
no error; (3) codegen collecting its refusals instead of throwing at the
first; (4) the harness reading diagnostics through that renderer and
driver, which opens the warning channel #6 handed off; (5) a golden corpus
with one fixture per reachable error case; (6) an automated end-to-end
test that a Swift type error in a template expression is reported at the
`.html` file and line.

**Interpretations flagged:**

- *"Collects multiple diagnostics rather than throwing on the first."* The
  lexer and parser stay single-error. Their errors are structural — an
  unterminated `{`, an unclosed block, a mismatched tag — and any recovery
  the scanner could invent would produce cascades ("expected `}`" three
  times after one missing `{`), which is the ERB failure mode the issue
  says we are diverging from. The messages are the product; a second wrong
  message is a regression, not a feature. Codegen *does* collect: its
  refusals are local (one interpolation, one `@children`), the scanner
  reads an interpolation as empty text either way, and no Swift is
  returned when any error exists, so continuing cannot emit unsafe code.
  The result is "every codegen refusal and every warning in one run; at
  most one lexer or parser error". This is stated in `TemplateCompiler`'s
  doc comment so it reads as a decision, not a gap.
- *The issue's example message* (`unclosed @if block opened here`,
  lowercase, no quotes) is illustrative. Message *wording* is the house
  style already pinned (`Unclosed '@for' block — expected '}'`) and is
  #35's to change; this issue owns the line around the message, not the
  words inside it. No existing message text changes here.
- *"A Swift error pointing at the template line rather than at generated
  code."* Verified during planning with `swiftc -typecheck` (Swift 6.4,
  stub `CumulusView` module): the diagnostic's first line is
  `posts/show.html:2:26: error: value of type 'Post' has no member
  'titel'` — the template's line, the generated statement's column. Under
  Swift 6's default diagnostic style the snippet *below* that line shows
  generated source (`buffer.text(post.titel)` with the pragma visible);
  that is swiftc's rendering, not ours, and the codegen contract already
  says the column is not remapped. The end-to-end test asserts the first
  line's `file:line:` only.
- *Interpolation payload positions* (`{` on one line, expression on the
  next, mapped one line short — the #4 plan filed this "under #8, which
  owns position accuracy") are **not** fixed here. The fix changes
  `TokenKind.interpolation` and `NodeKind.interpolation` to carry a
  payload position (as `templateHeader` does via `RawSwift`), which moves
  `expected.tokens` in every fixture with an interpolation and is a
  lexer/parser format change unrelated to presenting diagnostics. It is a
  follow-up issue (see Non-Goals). Nothing in this issue's acceptance
  criteria depends on it: the end-to-end test uses a single-line
  interpolation, which is every interpolation in the corpus and in Prose.

Blockers #3 (parser), #4 (codegen) and #9 (harness) are all **CLOSED**
(checked with `gh issue view` on 2026-09-16). #2, #5, #6 and #14 are
closed too; #7 (components) and #10 (plugin) are open and come after this.

## Milestone

**M0 — Compiler + skeleton** (PRD §5 line 183). The pull is PRD §6's named
risk — "diagnostics quality is our responsibility" (§4.2) and "lexer/parser/
codegen with good diagnostics is weeks, not days" — and the concrete Prose
need is the port loop itself: the M0 acceptance is "edited template
rebuilds and renders", and the first edit that fails must tell the author
which `.html` line to fix. `docs/issues/m0/README.md` orders the work
#9 → #2 → #3 → #14 → #4 → #5 → **#8** → #6 → #7 → #10 (#6 landed early);
#10 lists #8 under Blocked By because the plugin needs "diagnostics in
parseable form" and a single call that compiles one file.

## ADR Coverage

**No new ADR is needed; existing accepted ADRs cover this work.**

- The app-developer-facing behaviour — "generated code carries
  `#sourceLocation` so errors point at template lines" — is ADR 0002's own
  consequence, and the escaping refusals whose messages this issue renders
  are ADR 0002 / ADR 0005 decisions already made.
- `Diagnostic` and `TemplateCompiler` are *compiler-tooling* API: their
  consumers are the golden harness and #10's `cumulus-template-compiler`
  executable. An app developer never types either; they read the build
  log. The `file:line:col: severity: message` shape is the convention
  every editor and CI log parser already understands, not a design
  choice that needs a record.
- No syntax changes, no new template construct, no change to which inputs
  compile, no new dependency (`CumulusTemplates` stays import-free; the
  end-to-end test shells out to `swiftc` from the test target, which may
  use Foundation).

## Files to Touch

Framework (`Sources/CumulusTemplates`):

- `Sources/CumulusTemplates/Diagnostic.swift` — **new.** `Diagnostic`
  (severity, message, file, position, optional snippet), inits from a
  `TemplateDiagnostic` and from a `CodegenWarning`, `render()`, and the one
  static `collect(errors:warnings:file:source:)` that sorts by position.
- `Sources/CumulusTemplates/TemplateCompiler.swift` — **new.** The
  single-file driver: lexer → parser → `TemplateTypeName.derive` →
  `TemplateCodegen`; returns `Result` (Swift when error-free, typed errors,
  warnings, rendered-ready `[Diagnostic]`).
- `Sources/CumulusTemplates/TemplateCodegen.swift` — the walk records
  `CodegenError`s and continues instead of throwing; `emit()` keeps its
  signature (throws the first recorded error); new `errors() ->
  [CodegenError]`; doc comment gains the collection rule.
- `Sources/CumulusTemplates/TemplateDiagnostic.swift` — doc comment only:
  "#8 formats…" becomes "`Diagnostic` formats…".
- `Sources/CumulusTemplates/CodegenWarning.swift` — doc comment only: the
  severity/collection owner is now `Diagnostic`/`TemplateCompiler`.

Tests (`Tests/CumulusTemplatesTests`):

- `Tests/CumulusTemplatesTests/DiagnosticTests.swift` — **new.** Renderer
  unit suite.
- `Tests/CumulusTemplatesTests/TemplateCompilerTests.swift` — **new.**
  Driver collection suite.
- `Tests/CumulusTemplatesTests/SourceLocationTests.swift` — **new.** The
  end-to-end `swiftc -typecheck` test (skips when `swiftc` cannot run).
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — new `Codegen collected
  errors` suite; existing `#expect(throws:)` cases stay as they are.
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenStage.swift` —
  `produce(.swift)` and diagnostics come from `TemplateCompiler`;
  `describe(_ error:)`, `describe(_ warning:)` and `warnings(fixture:)` are
  deleted.
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift` —
  `Output.warnings` removed; `Output.diagnostics` holds every rendered
  diagnostic; check/update messages reworded for "reported diagnostics"
  rather than "compilation failed".
- `Tests/CumulusTemplatesTests/GoldenHarnessTests.swift` —
  `unexpectedWarning` becomes "warned with nothing pinned"; new
  `pinnedWarning`.
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/pinned-diagnostics/expected.diagnostics`,
  `…/unexpected-success/expected.diagnostics` — rewritten in the new format.
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/pinned-warning/` —
  **new** (`input.html`, `expected.diagnostics`).
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/README.md` — table
  rows for `unexpected-warning` (new meaning) and `pinned-warning`.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-*/expected.diagnostics`
  (all 19) — rewritten in the new format;
  `diagnostic-interpolation-as-element-name` additionally gains its second
  refusal (see step 4).
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-<case>/` — **19 new
  fixtures**, one per reachable error case with no golden today, plus
  `diagnostic-collected` (listed in step 6).
- `Tests/CumulusTemplatesTests/Goldens/warning-unused-children/` — **new**,
  the first fixture that compiles *and* pins a warning.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — the diagnostics
  contract paragraph, the `expected.diagnostics` row ("landed by #8"), the
  warning-channel paragraph under "Slots", and the diagnostics format.

Not touched, deliberately: `Lexer.swift`, `Parser.swift`, `LexError.swift`,
`ParseError.swift`, `CodegenError.swift` (no wording or position changes),
`Token.swift`/`TemplateNode.swift` (no payload positions), `Package.swift`,
`Plugins/`, `Sources/cumulus/`, `Sources/CumulusView/`,
`Tests/CumulusViewTests/` (no new mirrored copy —
`expectedMirroredCount` stays 19), `docs/adr/`, the conventions skill.

## Order of Operations

Each step leaves `swift build && swift test` green. Steps 2 and 4 are the
two golden-moving steps; keep them as separate commits so the format diff
and the behaviour diff are reviewable apart.

**1. `Diagnostic` and its renderer.** `Sources/CumulusTemplates/Diagnostic.swift`:

```swift
public struct Diagnostic: Equatable, Sendable, CustomStringConvertible {
    public enum Severity: String, Equatable, Sendable { case error, warning }
    public let severity: Severity
    public let message: String
    /// The template's path as the developer sees it — the same string
    /// codegen writes into `#sourceLocation(file:)`.
    public let file: String
    public let position: SourcePosition
    /// The source line `position` is on, line terminator stripped, tabs
    /// rendered as one space so the caret lands where the column says;
    /// `nil` when no source was supplied or the line does not exist.
    public let snippet: String?

    public init(severity:message:file:position:snippet:)
    public init(_ error: any TemplateDiagnostic, file: String, source: String?)
    public init(_ warning: CodegenWarning, file: String, source: String?)

    public func render() -> String
    public var description: String { render() }

    /// Every diagnostic for one template, ordered by position (stable, so
    /// an error and a warning at the same position keep the order given:
    /// errors first). The one composition rule; `TemplateCompiler` and the
    /// golden harness both call it.
    public static func collect(
        errors: [any TemplateDiagnostic], warnings: [CodegenWarning],
        file: String, source: String?
    ) -> [Diagnostic]
    public static func render(_ diagnostics: [Diagnostic]) -> String  // joined by "\n"
}
```

The rendered shape, pinned exactly because goldens pin it:

```
posts/show.html:14:8: error: Unclosed '@if' block — expected '}'
   14 |   @if let user = currentUser {
      |        ^
```

Line 1 is `file:line:column: severity: message` — nothing else on it, so
`swiftc`-style log parsers and editors pick it up. Line 2 is the line
number right-aligned in a five-character gutter (wider only if the number
has more digits), then ` | `, then the snippet. Line 3 is a blank gutter of
the same width, ` | `, `column − 1` spaces, `^`. When `snippet` is `nil`,
only line 1 is rendered. Multiple diagnostics are joined by a single `\n`
with no blank line between. Snippet extraction splits the source on
`Character.isNewline` — the same predicate `Cursor` advances lines on — so
CRLF (one `Character`) and Character-counted columns agree with the
lexer's numbers by construction. Rails analogue for the doc comment:
`ActionView::Template::Error#annotated_source_code`.

Write `DiagnosticTests` (Test Strategy) alongside. Nothing else changes yet.

**2. Switch the harness to the renderer (format change only).** In
`GoldenCompiler`, replace the body of `describe(_ error:)` with
`Diagnostic(error, file: "\(fixture.name).html", source: source).render()`
(pass `fixture` and `source` through; non-`TemplateDiagnostic` errors keep
the `error: \(error)` fallback) and `describe(_ warning:)` likewise — this
step keeps both functions so the diff is small; step 4 deletes them.
Update `GoldenHarnessFixtures/pinned-diagnostics/expected.diagnostics` and
`unexpected-success/expected.diagnostics` by hand (the latter is a message
that must never fire — write it in the new format with a made-up snippet
line; its content is irrelevant, only that it mismatches). Then:

```
CUMULUS_UPDATE_GOLDENS=1 swift test --filter "Golden files"
git status --porcelain
```

Exactly the 19 `diagnostic-*/expected.diagnostics` files may show as
modified — plus the update-mode quirk: `expected.tokens`/`expected.ast`
appear in `diagnostic-*` fixtures rejected after the lexer (#36 is the
open issue for this). Delete those by hand:
`git clean -n Tests/CumulusTemplatesTests/Goldens/diagnostic-*` lists
them; do not add them. Prove the change is format-only with a mechanical
check before committing — for every modified file, the old message must be
the tail of the new first line and the new first line must start with
`<fixture>.html:<L>:<C>: error: ` where `<L>:<C>` is the old position:

```
for f in $(git diff --name-only -- 'Tests/CumulusTemplatesTests/Goldens/diagnostic-*/expected.diagnostics'); do
  old=$(git show HEAD:"$f" | head -1)                    # error: L:C: message
  pos=$(echo "$old" | sed -E 's/^error: ([0-9]+:[0-9]+): .*/\1/')
  msg=$(echo "$old" | sed -E 's/^error: [0-9]+:[0-9]+: //')
  new=$(head -1 "$f")
  name=$(basename $(dirname "$f"))
  [ "$new" = "$name.html:$pos: error: $msg" ] || echo "MOVED: $f"
done
```

Zero `MOVED` lines, and every file is exactly three lines long
(`wc -l`). Read every caret: this is the first time the position numbers
become *visible*, and a caret one column off the construct is a lexer
bug to report, not a golden to bless (none is expected — positions are
unit-pinned — but look). Commit: "Render template diagnostics as
file:line:col with a source caret".

**3. Codegen collects; `TemplateCompiler` drives.**

*Codegen.* Refactor `TemplateCodegen` so the walk appends to a
`[CodegenError]` and continues:

- Introduce a private `run() -> (lines: [String], errors: [CodegenError])`
  holding today's `emit()` body. `emit() throws -> String` becomes
  `let (lines, errors) = run(); if let first = errors.first { throw first };
  return lines.joined(…) + "\n"` — every existing `#expect(throws:)` in
  `CodegenTests` passes unchanged because the first recorded error is the
  error today's walk throws at (same sites, same order; the loop-hazard
  check runs after the body walk in both). Add `public func errors() ->
  [CodegenError] { run().errors }`, documented next to `warnings()`.
- Each `throw CodegenError.x` inside the walk becomes "record and go on":
  `needsQuotes(_:at:)` returns the verdict *and* an optional error instead
  of throwing; a refused interpolation is recorded and emits no statement
  (its lines are discarded anyway when an error exists); `requireValueEnds`
  returns an optional error; `undeclaredChildren`/`childrenOutsideContent`
  record and emit nothing; `notYetSupported` (component) records and
  emits nothing (deleted by #7 either way). The one place with a control-
  flow decision: the loop-hazard branch (`firstHazard`) records its error
  **and sets `context = .unknown`**, exactly what the no-hazard branch
  does, so everything after a non-neutral loop keeps being refused, one
  diagnostic per later interpolation. No scanner state changes anywhere
  else: an interpolation was never scanned (`MarkupContext` reads it as
  empty), so recording instead of throwing leaves every path, fork and
  join identical to today — the acceptance bar is that **no
  `expected.swift` moves** (checked in step 4).
- `TemplateTypeName.derive` keeps throwing; the driver collects it.

*Driver.* `Sources/CumulusTemplates/TemplateCompiler.swift`:

```swift
/// Compiles one template file. Rails analogue: `ActionView::Template#compile!`,
/// except that this runs at build time and reports every problem it can
/// see at once rather than raising the first.
public struct TemplateCompiler: Sendable {
    public let source: String
    /// The view path relative to the views root (`posts/show.html`): it
    /// names the generated type (`TemplateTypeName.derive`), the
    /// `#sourceLocation(file:)` and every diagnostic's `file`.
    public let path: String
    public init(source: String, path: String)
    public func compile() -> Result

    public struct Result: Sendable {
        /// The generated Swift, or `nil` when any error was reported — a
        /// broken template never yields a file.
        public let swift: String?
        /// Typed, in the order found, for callers that switch on a case.
        public let errors: [any TemplateDiagnostic]
        public let warnings: [CodegenWarning]
        /// `Diagnostic.collect` over the two above — rendered-ready, sorted.
        public let diagnostics: [Diagnostic]
        public var hasErrors: Bool
    }
}
```

`compile()`: tokenize (a `LexError` ends the run with that one error);
parse (a `ParseError` likewise); derive the type name (a
`CodegenError.unnameablePath` is recorded and codegen is skipped); run
`TemplateCodegen.errors()` and `.warnings()`; if `errors` is empty, run
`emit()` for the Swift. Warnings are computed whenever an AST exists,
errors or not. The doc comment states the single-error rule for the lexer
and parser and why (cascades). Write `TemplateCompilerTests` and the
`Codegen collected errors` suite. Goldens do not move in this step (the
harness still throws on `emit()`).

**4. Move the harness onto the driver (behaviour change).**
`GoldenRunner.compile` runs `TemplateCompiler(source:, path:
"\(fixture.name).html").compile()` first. `output.diagnostics =
result.diagnostics.isEmpty ? nil : Diagnostic.render(result.diagnostics)`.
The `.tokens`/`.ast` stages keep their `describe` production (a throw
there just means "unavailable" — the driver already reported it; use
`try?`). The `.swift` stage is `result.swift`. The `notYetSupported`
special case survives in one place: if `result.errors` contains a
`CodegenError.notYetSupported`, the Swift stage is unavailable and the
harness recomputes `diagnostics` with `Diagnostic.collect(errors:
<the rest>, warnings:, …)` — `nil` if nothing remains — so `component-call`
still pins nothing for Swift and no diagnostics. Mark the block "delete
with #7's throw", as the current catch is marked. Delete
`GoldenCompiler.describe(_ error:)`, `describe(_ warning:)`,
`warnings(fixture:source:)` and `GoldenRunner.Output.warnings`; the
"compiled, but warned" failure block goes with them (step 5 gives warnings
their real home).

Regenerate and check: `git status --porcelain` must show **exactly one**
changed golden, `diagnostic-interpolation-as-element-name/expected.diagnostics`,
which gains a second `interpolationAsElementName` block for the `</{ tag }>`
at 3:17 (`MarkupContext`'s `endTagOpen` state reports the `elementName`
verdict) — the fixture's input has two element-name interpolations and
collection now reports both. Justify that hunk in the PR body. No `expected.swift`, no
`expected.tokens`, no `expected.ast` may move; if one does, the codegen
refactor changed a scan path and the step is not done.

**5. The warning channel.** With diagnostics of any severity in one file,
the contract becomes: *a fixture pins `expected.diagnostics` iff the
compiler reports anything; it pins stage outputs iff the stages produced
them.* A rejected fixture has diagnostics and no later stages; a fixture
that compiles with a warning has both. In `GoldenRunner.check`, the
`(nil, .some)` message becomes "reported diagnostics, but no
`expected.diagnostics` is checked in" (keep that exact substring — the
existing `unpinnedDiagnostics` test asserts it) and `(.some, nil)` keeps
"compiled cleanly". Update mode is unchanged in shape: write diagnostics
when any, remove the file when none.

- `GoldenHarnessFixtures/unexpected-warning` keeps its input; the test
  `unexpectedWarning` now expects one failure containing
  `no expected.diagnostics is checked in` and `warning:`.
- New `GoldenHarnessFixtures/pinned-warning/` (`input.html` identical to
  `unexpected-warning`'s; `expected.diagnostics` with the rendered
  `warning:` block) and test `pinnedWarning` asserting `check` is empty.
- New corpus fixture `Goldens/warning-unused-children/`:
  `@template(title: String, children: Slot)` + `<h1>{ title }</h1>` —
  bless with update mode and keep everything it writes (`expected.tokens`,
  `expected.ast`, `expected.swift`, `expected.diagnostics`). The warning's
  caret sits under `children` at 1:26. Not mirrored into
  `CompiledGoldens/` (it renders a `Layout` that ignores its slot; the
  slot machinery is already compiled by `layout-basic`).
- READMEs: `GoldenHarnessFixtures/README.md` rows; `Goldens/README.md` —
  rewrite the "Diagnostics are the shared failure channel" sentence to the
  contract above, the `expected.diagnostics` table row to "every
  diagnostic, errors and warnings, rendered as `file:line:col:` blocks
  (#8)", and the "Slots" paragraph's "needs the warning channel #8
  designs" to name `warning-unused-children`. Add a sentence for #36: its
  option 2 ("a fixture with `expected.diagnostics` is diagnostic-only")
  must read "with an `error:` line", now that warning fixtures pin both.

**6. The diagnostics corpus.** One fixture per reachable error case that
has none today. Each `input.html` is the smallest template that trips the
case and nothing else; bless, delete the quirk files, and **read the
caret against the case's doc comment** ("Position: the `@`" etc.). Keep
leading HTML comments free of braces and `@`-keywords.

| Fixture | Case | Caret must sit on |
|---|---|---|
| `diagnostic-unterminated-argument-list` | `LexError.unterminatedArgumentList(.template)` | the `@` of `@template(` |
| `diagnostic-unterminated-string-literal` | `LexError.unterminatedStringLiteral` | the opening `"` inside `{ … }` |
| `diagnostic-unterminated-block-comment` | `LexError.unterminatedBlockComment` | the `/*` inside `{ … }` |
| `diagnostic-unmatched-closing-brace` | `LexError.unmatchedClosingBrace` | the stray `}` |
| `diagnostic-directive-missing-block` | `LexError.directiveMissingBlock(.if)` | the `@` of the `@if` |
| `diagnostic-attribute-missing-value` | `LexError.componentAttributeMissingValue` | the attribute name |
| `diagnostic-unterminated-component-tag` | `LexError.unterminatedComponentTag` | the `<` |
| `diagnostic-dangling-else` | `ParseError.danglingElse` | the `@` of `@else` (message is #35's to change) |
| `diagnostic-unexpected-component-close` | `ParseError.unexpectedComponentClose` | the `</` |
| `diagnostic-unclosed-directive-block` | `ParseError.unclosedDirectiveBlock` | the directive's `@` (`@if x {\n<Card>\n}\n</Card>`; #35 will reword) |
| `diagnostic-prop-missing-type` | `ParseError.propMissingType` | the prop entry |
| `diagnostic-prop-default-value` | `ParseError.propDefaultValueUnsupported` | the prop entry |
| `diagnostic-duplicate-header` | `ParseError.duplicateHeader` | the second `@template` |
| `diagnostic-duplicate-layout` | `ParseError.duplicateLayout` | the second `@layout` |
| `diagnostic-header-not-top-level` | `ParseError.headerNotAtTopLevel` | the `@` inside the block |
| `diagnostic-layout-not-top-level` | `ParseError.layoutNotAtTopLevel` | the `@` inside the block |
| `diagnostic-case-outside-switch` | `ParseError.caseOutsideSwitch(.case)` | the `@` of `@case` |
| `diagnostic-content-outside-switch-case` | `ParseError.contentOutsideSwitchCase` | the first character of the stray content |
| `diagnostic-collected` | three diagnostics in one file | see below |

`diagnostic-collected` is the collection-and-ordering proof:
`@template(children: Slot, attrs: String, tag: String)` on line 1, then
`<div { attrs }>x</div>` on line 2 and `<{ tag }>y</p>` on line 3. Expected:
`warning:` at 1:11 (unused `children`), `error:` at 2:6
(`interpolationInsideTag`), `error:` at 3:2 (`interpolationAsElementName`)
— in that order, proving position sort and severity mixing, and that a
warning is reported even when errors are. The two unreachable-from-`Lexer`
parser cases (`unexpectedBlockOpen`, `unexpectedBlockClose`,
`componentTagTokenOutsideTag`) and `unnameablePath` (a path, not an input)
stay unit-tested only; say so in the README's diagnostics section.

**7. End-to-end `#sourceLocation` test.**
`Tests/CumulusTemplatesTests/SourceLocationTests.swift`, suite
`Source location`, one case: compile `@template(post: Post)\n<h1>{
post.titel }</h1>` through `TemplateCompiler(path: "posts/show.html")`;
write the Swift, a `models.swift` (`struct Post: Sendable { let title:
String }`) and a stub `CumulusView` (`HTMLBuffer` with `raw(StaticString)`
and `text(String)`, `RenderContext`, `protocol Template: Sendable`) into a
temp directory; run `swiftc -emit-module -module-name CumulusView
-parse-as-library -emit-module-path …` then `swiftc -typecheck -I <dir>
generated.swift models.swift` via Foundation `Process` with
`/usr/bin/env swiftc`; assert the exit status is non-zero and stderr
contains the line prefix `posts/show.html:2:` followed later on the same
line by `error:` and `titel`. Skip (Swift Testing `.enabled(if:)` on a
one-shot `swiftc -version` probe) when `swiftc` cannot run, the same
courtesy the Mongo suites extend. A stub module is deliberate: the
property under test is swiftc's line remap, which does not depend on
`CumulusView`'s real definitions; that generated code compiles against
the real module is already proved by `CompiledGoldens/`. Verified during
planning on Swift 6.4/macOS with exactly these commands; CI's
`swift:6.2-noble` container has `swiftc` on `PATH`.

**8. Doc comments and READMEs.** `TemplateDiagnostic.swift` and
`CodegenWarning.swift` drop their "#8 will…" future tense;
`TemplateCodegen`'s header gains a paragraph on `errors()` vs `emit()`;
`Goldens/README.md` (step 5 items plus a short "Diagnostics format" section
showing one rendered block and the file-name rule `<fixture>.html`).

**9. Preflight and PR.** `/preflight` (format lint → build → test). Stage
the paths in Files to Touch explicitly — never `git add -A` or
`commit -a` (`.claude/agent-memory/**` is versioned on purpose and must
not be swept in). The PR body names: the one behaviour hunk from step 4,
the follow-up issues from Non-Goals (payload positions; #35 wording is
already filed; #36 quirk observed again), and the hand-off to #10 (call
`TemplateCompiler(source:path:).compile()`, write `swift` when
`!hasErrors`, print `Diagnostic.render(diagnostics)` to stderr, exit
non-zero on errors). Tick #8 wherever epic #17 / `docs/issues/m0` tracks
completion.

## Test Strategy

Swift Testing throughout; new suites and cases by name.

**`Diagnostic rendering`** (`DiagnosticTests.swift`, new):
- `errorRendersFileLineColumnSeverityMessage` — first line is exactly
  `posts/show.html:14:8: error: <message>`.
- `snippetShowsTheLineAndCaretUnderTheColumn` — three lines; gutter is
  `   14 | `; caret line has `column − 1` spaces before `^`.
- `warningUsesTheWarningWord` — from a `CodegenWarning.unusedChildren`.
- `noSourceMeansNoSnippet` — `source: nil` → one line.
- `lineBeyondTheSourceMeansNoSnippet` — position on line 9 of a two-line
  source → one line (this is the `unnameablePath`/EOF safety).
- `crlfSourceSnippetsTheRightLine` — `"a\r\nb{ x"` → line 2 is `b{ x`.
- `tabsRenderAsOneSpaceSoTheCaretAligns`.
- `wideLineNumbersWidenTheGutter` — line 123456.
- `collectSortsByPositionThenKeepsErrorBeforeWarning` — inputs given
  warning-first at equal and unequal positions.
- `renderJoinsBlocksWithOneNewline`.

**`Template compiler`** (`TemplateCompilerTests.swift`, new):
- `aLexErrorIsTheOnlyDiagnosticAndYieldsNoSwift`.
- `aParseErrorIsTheOnlyDiagnosticAndYieldsNoSwift`.
- `anUnnameablePathIsReportedAndCodegenIsSkipped` — `path: "///.html"`.
- `codegenErrorsAreAllReported` — two refused interpolations → two errors,
  `swift == nil`.
- `warningsAreReportedWithErrors` — `diagnostic-collected`'s shape.
- `aCleanTemplateYieldsSwiftAndNoDiagnostics`.
- `aWarningOnlyTemplateYieldsSwiftAndTheWarning`.
- `diagnosticsCarryThePathAsTheirFile`.

**`Codegen collected errors`** (in `CodegenTests.swift`, new suite):
- `errorsReturnsEveryRefusalInSourceOrder` — hand-built tree with an
  interpolation in tag position and an element-name interpolation.
- `emitStillThrowsTheFirstRecordedError` — same tree; `emit()` throws the
  tag-position one.
- `aNonNeutralLoopRecordsTheHazardAndPoisonsWhatFollows` — loop body with
  an interpolation that is a second-iteration hazard, followed by a plain
  interpolation: two `interpolationInAmbiguousContext` errors at the two
  positions. This pins the one control-flow decision in step 3.
- `aRefusedInterpolationDoesNotMoveTheScanner` — a refused interpolation
  inside a tag followed by `name={ x }` on the same tag: the second is
  still auto-quoted on the (discarded) lines, i.e. `errors()` has exactly
  one entry, not two.
- All existing `Codegen …` suites unchanged — they are the proof that
  `emit()`'s contract held.

**`Golden harness`** (existing suite): `unexpectedWarning` re-targeted
(message contains `no expected.diagnostics is checked in` and
`warning:`); new `pinnedWarning`; `diagnosticsFixtureKind`,
`unpinnedDiagnostics`, `unexpectedSuccess`, `updateModeRemovesStaleDiagnostics`
keep passing with the new-format fixture files.

**`Golden files`** (existing suite, discovery-driven): 19 rewritten
`expected.diagnostics`, one of which (`diagnostic-interpolation-as-element-name`)
gains a second block; 19 new `diagnostic-*` fixtures and
`warning-unused-children`. **Existing goldens that change and why it is not
a regression:** the 19 rewrites are the format this issue exists to
introduce (step 2's script proves message and position are unchanged);
the element-name fixture's extra block is the collection criterion
(step 4); `pinned-diagnostics`/`unexpected-success` are the harness's own
format mirrors. No `expected.swift`, `expected.tokens` or `expected.ast`
changes anywhere; no `CompiledGoldens/` change.

**`Source location`** (`SourceLocationTests.swift`, new): the generate-
then-typecheck case from step 7, skipping cleanly without `swiftc`. It is
the repo's "generate into a temp dir and build the result" idiom applied
to the compiler.

## Non-Goals

- **No lexer or parser error recovery.** `tokenize()` and `parse()` keep
  throwing on the first structural error; do not add synchronisation
  points, "expected `}`" cascades, or multiple `LexError`s per file.
- **No message wording changes** — not the `mismatchedComponentClose`
  "opened at 3:3" (which could now name a file), not the `danglingElse`
  and crossing-component messages #35 owns, not shortening the long
  escaping messages. The house style (capitalised, one sentence, no
  trailing period, `'…'` around syntax) stays; the issue's lowercase
  example is not a spec.
- **No payload positions for interpolations or directive clauses.** *(The
  interpolation half is superseded by Amendment 1 below, which fixes the
  off-by-one in the lexer without a payload position; the clause half
  stands.)* File a follow-up only if a clause-level case ever surfaces.
- **No fix for the update-mode quirk** (`expected.tokens`/`expected.ast`
  written into rejected fixtures) — #36 is open for it; delete by hand as
  every predecessor did, and note the count in the PR body.
- **No separate `expected.warnings` stage**, no `GoldenStage.diagnostics`
  case: diagnostics stay the one shared file.
- **No notes, fix-its, related-location lines, colour, or column-faking**
  (padding statements so swiftc's column matches). The issue's out-of-
  scope list plus the codegen contract.
- **No plugin, no `cumulus-template-compiler` executable, no
  `Package.swift` change, no CLI printing** — #10 consumes
  `TemplateCompiler`; this issue only makes it exist.
- **No de-duplication or suppression** of repeated refusals after a
  poisoned loop; one diagnostic per interpolation is the Swift compiler's
  own behaviour and each is a real edit site.
- **No reserved-name checks for `buffer`/`context`/`render`/`self`** — the
  standing #4/#6 follow-up; not a diagnostics-presentation change.
- **No `Diagnostic` conformance for `CodegenWarning`** (it must stay
  non-`Error`) and no protocol for "things that become diagnostics" — two
  concrete inits are enough.
- **No un-PENDing `component-children`**, no deletion of the
  `notYetSupported` throw — #7.
- **No ADR edits or new ADR**; no change to the conventions skill (nothing
  an app developer writes changes).

## Risks

- **Golden churn hides a real move.** 21 diagnostics files are rewritten in
  step 2; a caret or position that silently shifted would be blessed with
  them. Mitigation is the step-2 script (message and position must be
  byte-equal to the old line) plus reading every caret.
- **Codegen collection is a change inside the escape-deciding walk.** The
  safety argument is that recording never touches `MarkupContext` (an
  interpolation is never scanned either way) and no Swift is returned when
  an error exists. The mechanical guard is step 4's "only one golden
  moves" check plus `aRefusedInterpolationDoesNotMoveTheScanner`. If the
  refactor tempts a "while we are here" restructure of the walk, stop —
  #40's history says that walk is where holes come from.
- **The loop-hazard path now falls through.** Today `firstHazard` throws
  and the code after it never runs for that loop; after step 3 it must set
  `context = .unknown` explicitly or the join would leave `entry ∪ body`
  behind, which is the exact under-specification #5's Amendment 2 fixed.
  The `aNonNeutralLoopRecordsTheHazardAndPoisonsWhatFollows` case exists
  for this.
- **The `swiftc` test is a process spawn in the unit-test run.** Roughly
  two seconds; must clean its temp directory; must skip (not fail) where
  `swiftc` is absent or `-emit-module` differs. If the Linux container's
  driver rejects `-parse-as-library` with `-emit-module`, drop the flag
  (the stub has no top-level code, so it is optional). Assert only the
  first line of stderr — Swift 6's snippet shows generated source and its
  layout differs between toolchain versions.
- **Warning fixtures loosen the "never both" invariant** that #36's
  decision was drafted against. The README sentence for #36 in step 5 is
  the hand-off; do not decide #36 here.
- **Character-counted columns vs. editor columns** (tabs, emoji): known
  and documented on `SourcePosition`; the tab-as-space rendering keeps the
  caret aligned in our own output, nothing more.
- **`#35` will move several of the new fixtures** (`dangling-else`,
  `unclosed-directive-block`, `unclosed-component`'s mirror). That is
  expected — #35 says "extend the `diagnostic-*` fixtures" — and pinning
  today's wording first is what lets #35's diff show the wording change
  alone.

## Complexity Assessment

**medium** — disagreeing with the `complexity:high` label. Every hard part
the label was sized for (positions, messages, `#sourceLocation` emission)
landed with #2/#3/#4/#5/#6 and is already pinned; what remains is a
renderer, a driver, a throw-to-record refactor whose correctness is
mechanically checkable ("no `expected.swift` moves"), a harness re-wire,
one process-based test, and a corpus of tiny fixtures. It is wide (many
files) rather than deep. Routing does not change either way:
`area:templates` + medium already routes to opus per
`.claude/commands/implement-issue.md`.

*Amendment 1 does not change this verdict.* Its three items are one
lexer helper, a mechanical typed-throws pass over signatures the compiler
then checks, and folding three codegen walks into one; no existing golden
moves and one fixture is added.

*Amendment 2 does not change it either.* Two predicate edits in one file,
two doc sentences, one lexer test and one swiftc case; no golden moves.

## Amendment 1 (PR #45 review)

The build landed as commit `40f926b` on
`issue-8-diagnostics-that-point-at-template-lines`; the review found no
blocking items and three should-fixes. This amendment plans those three
against the code *as built* (read at `40f926b`), not against the original
steps above, which are done and are not redone.

### A1. Understanding

1. **Multi-line interpolation maps one line short.** `Lexer.scanInterpolation`
   trims the captured expression on both ends (`Lexer.trim`, used by four
   call sites), so `{\n  post.titel }` becomes the payload `post.titel`
   positioned at the `{`. Codegen writes `#sourceLocation(line: <brace
   line>)` above `buffer.text(post.titel)` and swiftc reports the brace's
   line. **Decision: fix it in this PR (option b), in the lexer, without a
   payload position.** The original plan deferred this because the fix it
   had in mind — a `RawSwift`-style payload position on
   `TokenKind.interpolation` and `NodeKind.interpolation` — moves
   `expected.tokens`/`expected.ast` in every fixture with an interpolation.
   There is a smaller fix that needs no new field: keep the newlines of the
   expression's *leading* whitespace run. `{\n  post.titel }` then carries
   `"\npost.titel"`, codegen emits it verbatim, the generated statement
   spans two lines, and `#sourceLocation(line: 2)` + one newline puts
   `post.titel` on line 3 by swiftc's own counting. Interior newlines are
   already kept, so every later line of a multi-line expression was
   already right; only the leading run lost information. Against AC #4
   ("a genuine Swift type error in a template expression reports the
   `.html` file and line"): the criterion has no "single-line" qualifier,
   and the reviewer's probe is a genuine template expression reported on
   the wrong line, so leaving it documented is a known hole in the
   criterion this issue exists to close. Against the churn argument: the
   corpus was scanned during this amendment — no `input.html` under
   `Goldens/` has an interpolation whose expression starts on the line
   after its `{` (the only end-of-line brace is `codegen-multiline-clause`'s
   directive, which is a *clause*, untouched) and no `LexerTests`/
   `ParserTests`/`CodegenTests` case pins a newline-led interpolation — so
   **no existing golden or test moves**. Directive clauses and component
   attribute expressions keep the full trim: a clause always begins on its
   `@` line in practice, `@else` detection reads the clause's prefix, and
   component codegen is #7's, which inherits this note.
2. **`preconditionFailure` arms in `TemplateCompiler.compile()`.** The
   arms exist because `tokenize()`, `parse()` and `derive(fromViewPath:)`
   are untyped `throws`. Every `throw` in `Lexer.swift` and
   `SwiftSourceScanner.swift` is a `LexError`; every one in `Parser.swift`
   and `TemplateProp.swift` is a `ParseError` — except that
   `TemplateProp.scanEntry` calls `SwiftSourceScanner.scanBalanced`, which
   throws `LexError`. That path is unreachable from the lexer's output
   (the lexer already scanned the same argument list with `scanBalanced`
   and would have thrown `unterminatedStringLiteral` first) but *is*
   reachable through the public `TemplateProp.parseList(_:startingAt:)`
   with an unbalanced literal, so it needs a real answer, not another
   precondition: map it to `ParseError.malformedProp` at the entry (an
   honest message for "this entry is not a `label: Type`"). With that,
   `throws(LexError)` / `throws(ParseError)` / `throws(CodegenError)` are
   exact and the compiler deletes the two catch-all arms. Verified during
   planning (Swift 6.4, `-swift-version 6`): a `do { try typed() } catch`
   block infers `error`'s concrete type, typed-throwing closures pass
   through `map`, and `Result { () throws(LexError) in … }` is typed;
   swift-format parses `throws(LexError)`. CI builds on `swift:6.2-noble`,
   where SE-0413 is complete; if that toolchain types a `catch`'s `error`
   as `any Error`, the `Result(catching:)` form is the fallback (same
   deletion of the arms, explicit closure signature).
3. **`try? codegen.emit()` can produce `swift == nil` with no error.**
   `compile()` calls `errors()`, `warnings()` and `emit()` — three walks —
   and `emit()`'s "throws iff `errors()` is non-empty" is true but unstated.
   Fix structurally: one public codegen pass returning errors, warnings and
   the output, where the output is set from the *same* error list it
   returns, so "`swift` is `nil` exactly when there is an error" holds by
   construction. That is the reviewer's nit 1 (three walks) as well; it is
   absorbed because it is the same change, and nothing more is.

### A1. Files to Touch

- `Sources/CumulusTemplates/Lexer.swift` — `scanInterpolation` uses a new
  `trimKeepingLeadingNewlines` (leading run reduced to its newlines,
  trailing run removed); the other three `trim` call sites unchanged; all
  `throws` become `throws(LexError)`.
- `Sources/CumulusTemplates/Token.swift` — `.interpolation` doc: "leading
  newlines kept so the expression's line survives codegen".
- `Sources/CumulusTemplates/SwiftSourceScanner.swift` — three signatures
  become `throws(LexError)`.
- `Sources/CumulusTemplates/Parser.swift` — ten signatures become
  `throws(ParseError)`.
- `Sources/CumulusTemplates/TemplateProp.swift` — `parseList` and `parse`
  become `throws(ParseError)`; `scanEntry` becomes `throws(LexError)` and
  `parseList` maps its failure to `.malformedProp(source:position:)`.
- `Sources/CumulusTemplates/TemplateTypeName.swift` — `derive` becomes
  `throws(CodegenError)`.
- `Sources/CumulusTemplates/TemplateCodegen.swift` — new `public struct
  Output: Equatable, Sendable { swift: String?; errors: [CodegenError];
  warnings: [CodegenWarning] }` and `public func compile() -> Output`
  (the one walk plus `warnings()`); `emit() throws(CodegenError)` and
  `errors()` become one-line wrappers over `compile()`; header paragraph
  "What `#sourceLocation` can and cannot do" gains the multi-line rule.
- `Sources/CumulusTemplates/TemplateCompiler.swift` — three typed
  `do/catch` blocks, no `preconditionFailure`, no `try?`; `Result.swift`
  and `hasErrors` come from one `Output`; `///` on `source` (nit 2).
- `Sources/CumulusTemplates/Diagnostic.swift` — `///` on `position` and the
  "raw values are the wire format" note on `Severity` (nits 2 and 4; both
  one line, in files this amendment already opens).
- `Tests/CumulusTemplatesTests/LexerTests.swift` — two `Lexer` cases.
- `Tests/CumulusTemplatesTests/TemplatePropTests.swift` — one case.
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — one `Codegen
  structure` case, one `Codegen collected errors` case.
- `Tests/CumulusTemplatesTests/TemplateCompilerTests.swift` — the corpus-
  wide invariant case.
- `Tests/CumulusTemplatesTests/SourceLocationTests.swift` — second swiftc
  case for the multi-line form.
- `Tests/CumulusTemplatesTests/Goldens/codegen-multiline-interpolation/` —
  **new** (`input.html`, `expected.tokens`, `expected.ast`,
  `expected.swift`).
- `Tests/CumulusTemplatesTests/Goldens/README.md` — codegen table row.
- `Tests/CumulusViewTests/CompiledGoldens/codegen-multiline-interpolation.swift`
  — **new** verbatim mirror; `CompiledGoldenTests.expectedMirroredCount`
  19 → 20 and an inline render assertion.
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift` — drop
  `@testable` (nit 3, one token, file already touched by this PR).

Not touched: any existing `expected.*`, `Parser`/`Lexer` behaviour beyond
the interpolation trim, `MarkupContext`, `Diagnostic.render`, the corpus
of `diagnostic-*` fixtures, the conventions skill (no syntax change).

### A1. Order of Operations

1. **Lexer: keep leading newlines of an interpolation.** Add the helper
   beside `trim`; switch only `scanInterpolation` to it. Unit-pin in
   `Lexer`: `{ post.title }` still yields `"post.title"`; `{\n  post.title }`
   yields `"\npost.title"`; `{ \n\n post.title  }` yields `"\n\npost.title"`
   (spaces in the leading run dropped, both newlines kept, trailing run
   gone). Update the `Token.swift` doc. `swift test` stays green with no
   golden change (`git status --porcelain` shows only the two source files
   and the test) — that is the "no corpus multi-line interpolation" claim,
   checked mechanically.
2. **Codegen doc and golden.** Add to the `#sourceLocation` header
   paragraph: an interpolation whose expression begins on a later line
   than its `{` keeps that many leading newlines, so the emitted
   `buffer.text(` statement spans lines and the expression's line is
   `pragma line + newline count` — exact, with no payload position. New
   fixture `codegen-multiline-interpolation`:
   `@template(post: Post)` / `<h1>{` / `  post.title }</h1>` (plus a
   brace-free leading comment). Bless; read `expected.swift`: the pragma
   says line 3 (the `{`), `buffer.text(` is on the next generated line and
   `post.title)` on the one after — template line 4. Mirror it into
   `CompiledGoldens/` (its free name `post.title` resolves against
   `Models.swift`, as `codegen-props` does), bump `expectedMirroredCount`,
   add the render assertion (`<h1>…</h1>` with the title). Add the
   `Codegen structure` case that pins the same shape from a hand-built
   node (`.interpolation(swift: "\npost.title")` → two generated lines
   between the pragma pair).
3. **Second swiftc case.** In `Source location`:
   `typeErrorOnALaterLineReportsThatLine` compiles
   `@template(post: Post)\n<h1>{\n  post.titel }</h1>` and requires a
   `posts/show.html:3:` … `error:` … `titel` line. Same stub module, same
   skip rule; factor the process/stub setup out of the existing case
   rather than copying it.
4. **One codegen pass.** Introduce `TemplateCodegen.Output` and
   `compile()`: runs the walk once, computes `warnings()`, and sets
   `swift = errors.isEmpty ? lines.joined(...) + "\n" : nil`. Rewrite
   `emit()` as `let output = compile(); if let first = output.errors.first
   { throw first }; return output.swift!` — the force-unwrap is the one
   place the invariant is *stated* in code, and it is on the branch where
   `errors` is empty, so `swift` is non-nil by the line above it; or
   avoid the unwrap with `guard let swift = output.swift else { throw
   output.errors[0] }` — pick the second, it reads as the invariant.
   `errors()` becomes `compile().errors`. All 42 `#expect(throws:
   CodegenError…)` cases and the three `errors()` calls pass unchanged.
   Add the `Codegen collected errors` case pinning `Output` directly.
5. **Typed throws.** Change the signatures listed in Files to Touch, from
   the leaves up: `SwiftSourceScanner` → `Lexer`; `TemplateProp` (with the
   `scanEntry` mapping in `parseList`: `do { text = try scanEntry(...) }
   catch { throw ParseError.malformedProp(source: <rest of the list from
   entry>, position: absolute(entry, in: start)) }`) → `Parser`;
   `TemplateTypeName`; `TemplateCodegen.emit()`. Build after each file;
   an untyped `throw` that the compiler now rejects is a finding, not a
   nuisance — there should be none. Pin the new `TemplateProp` path:
   `parseList("title: \"unterminated", …)` throws `.malformedProp` at 1:1
   of the list.
6. **Driver.** `compile()` becomes three `do/catch` blocks whose `error`
   is `LexError`, `ParseError`, `CodegenError` respectively (each returned
   as `[error]`), then `let output = codegen.compile()` and
   `result(swift: output.swift, errors: output.errors, warnings:
   output.warnings)`. Delete both `preconditionFailure` arms and the
   `try?`. Rewrite `Result.hasErrors`'s doc: "`swift` is `nil` exactly
   when this is true: both come from one codegen pass, which returns
   output only when its error list is empty". Add the corpus-wide
   invariant test (Test Strategy). If the CI toolchain rejects the
   inferred `catch`, switch to the `Result(catching:)` form noted in
   A1 Understanding §2 — do not reintroduce a catch-all.
7. **Nits 2–4** as listed (docs on `Diagnostic.position`,
   `TemplateCompiler.source`, `Severity`; `@testable` → `import`).
8. **Preflight and push.** `/preflight`; `git status --porcelain` must
   show exactly the files in A1 Files to Touch; stage them explicitly.
   PR body: item 1 resolved by fixing (not filing), why no golden moved,
   the new fixture and mirror; item 2's one real diagnostic on the
   `TemplateProp` path; item 3's `Output` and the invariant test.

### A1. Test Strategy

- **`Lexer`** (existing suite): `aSingleLineInterpolationIsTrimmed`,
  `anInterpolationKeepsItsLeadingNewlines` (the three payload shapes in
  step 1).
- **`Codegen structure`**: `aMultiLineInterpolationSpansGeneratedLines` —
  hand-built `.interpolation(swift: "\npost.title")` at line 3 emits
  `#sourceLocation(line: 3)`, then `buffer.text(`, then `post.title)`,
  then `#sourceLocation()`, as four consecutive lines.
- **`Codegen collected errors`**: `compileReturnsOutputOnlyWithoutErrors` —
  two-refusal tree → `Output.swift == nil`, two errors; clean tree →
  non-nil Swift, no errors; and `emit()`/`errors()` agree with `compile()`.
- **`Template props`**: `anUnbalancedLiteralIsAMalformedProp`.
- **`Template compiler`**: `swiftIsNilExactlyWhenAnErrorWasReported` —
  parameterised over `GoldenFixture.all` (the harness is in the same test
  target; read each fixture's source, run `TemplateCompiler`, assert
  `(result.swift == nil) == result.hasErrors`). This pins the item-3
  invariant across every rejected, warning-only, clean and PENDING input
  in the corpus, so a future stage cannot break it silently.
- **`Source location`**: `typeErrorOnALaterLineReportsThatLine`.
- **`Golden files`**: one new fixture, `codegen-multiline-interpolation`,
  pinning tokens, AST and Swift. **No existing golden changes** — the
  acceptance check for steps 1–2 is `git status --porcelain` listing no
  `expected.*` outside the new directory.
- **`Compiled goldens parity`**: the new mirror; `expectedMirroredCount`
  20; render asserts `<h1>Hello</h1>`-style output for a stub `Post`.
- Typed throws has no runtime test: the proof is that the two catch-all
  arms are gone and the package builds.

### A1. Non-Goals

- **No payload position field** on `TokenKind.interpolation`,
  `NodeKind.interpolation`, or directive clauses; no change to
  `expected.tokens`/`expected.ast` formats.
- **No change to directive-clause or component-attribute trimming.**
  `@if\n  cond {` keeps mapping to the `@` line; component attribute
  expressions are #7's to map when component codegen exists.
- **No lexer/parser error collection** (unchanged decision from the
  original plan); typed throws does not change what is thrown, only that
  the compiler knows its type.
- **No wrapping `LexError` inside `ParseError`** (a `case lexical(LexError)`)
  to keep the `TemplateProp` path's original error: the path is
  unreachable from the lexer's output and `malformedProp` is the honest
  message through the public entry point.
- **No `Result` init privatisation or `hasErrors` stored property**; the
  invariant is by construction of `Output` and pinned by the corpus test.
- **No further nit-driven refactors** (e.g. reshaping `GoldenRunner`
  beyond the import), and no change to `Diagnostic.render` or any message.
- **No follow-up issue for the interpolation off-by-one**: it is fixed
  here. The clause half stays a non-goal with no Prose need behind it.

### A1. Risks

- **Generated statements now span lines.** `buffer.text(` + newline +
  `post.title)` is valid Swift and the pragma reset follows on its own
  line, so `#sourceLocation` bookkeeping is unaffected; the mirrored
  fixture compiles it under strict concurrency in CI, which is the proof.
- **Typed throws on Swift 6.2 (CI) vs 6.4 (local).** Signature typing is
  SE-0413 core and stable; only `do/catch` inference is worth a fallback,
  named in step 6.
- **`scanEntry`'s mapped error hides a lexer-class message** — only via
  `TemplateProp.parseList` called directly with an unbalanced literal;
  through the compiler the lexer reports `unterminatedStringLiteral`
  first, which the existing `diagnostic-unterminated-string-literal`
  fixture continues to pin.

## Amendment 2 (PR #45 review round 2)

Amendment 1 is built at `836df64`; CI is green on macOS (6.4) and Linux
(`swift:6.2-noble`), including both swiftc end-to-end cases. Round 2 found
nothing blocking and two non-blocking items. This amendment plans exactly
those two, against the code as built (read at `836df64`).

### A2. Understanding

1. **CRLF is one `Character` and neither lexer trim helper matches it.**
   `Lexer.trim` (`Lexer.swift:319,322`) and `trimKeepingLeadingNewlines`
   (`:338`) test `first == " " || first == "\n" || first == "\t" ||
   first == "\r"`. Swift's `"\r\n"` is a single grapheme equal to none of
   those, so a CRLF stops the loop: `{\r\n}` lexes as `"\r\n"` rather than
   `""`, `{ post.title\r\n}` keeps a trailing CRLF in the payload (codegen
   then writes `buffer.text(post.title\r\n)`), and a CRLF-led leading run
   keeps the spaces after it too. Pre-existing on `origin/master`; the
   line mapping from Amendment 1 still holds for CRLF sources because the
   CRLF survives in the payload and swiftc counts it (reviewer's probe:
   `f(\r\n  post.titel)` under a `line: 3` pragma reports line 4). So this
   is a payload-hygiene bug for Windows-authored templates, not a
   correctness bug in mapping — but a token stream with `\r\n` inside
   Swift payloads is wrong on its face and would surface in
   `expected.tokens` the first time a CRLF fixture is written.

   **Predicate decided:** `first == " " || first == "\t" || first.isNewline`
   for both the leading and the trailing loop, in both helpers.
   `Character.isNewline` is the predicate the rest of the compiler already
   defines "line break" by — `Cursor.advance` (line counting),
   `Diagnostic.snippet` (line extraction) and `SwiftSourceScanner` (line
   comments, single-line string literals) all use it — so the trim agrees
   with the positions the lexer reports by the same rule. **Not
   `isWhitespace`**, as the reviewer says: that also matches NBSP,
   U+2028 and other Unicode spaces and would change token streams for
   text no one intends as trimming. The set therefore grows from
   {space, tab, LF, CR} to {space, tab} ∪ `isNewline`, which is exactly
   LF, CR, CRLF, and the exotic line breaks (VT, FF, NEL, LS, PS) that
   `Cursor` already counts as lines; a payload edge is the only place they
   can appear and be trimmed, and being consistent with the cursor there
   is the point.

   **Kept newlines are kept as-is, not normalised.** In
   `trimKeepingLeadingNewlines` the leading run's matched newline
   characters are appended verbatim (`newlines.append(first)` — the
   existing branch, which the fixed predicate now reaches for CRLF), so a
   CRLF template yields `"\r\npost.title"`. swiftc counts CRLF as one line
   (probed by the reviewer and pinned below), text runs already carry the
   template's own line endings into generated literals
   (`CodegenTests` CRLF cases at `:1173-1177`, `:1400-1414`), and
   normalising would be the one place the compiler rewrote a developer's
   bytes for no rendering reason.

   **Call sites whose behaviour changes** (only for inputs whose leading
   or trailing whitespace run contains a CRLF or exotic line break):
   `Lexer.swift:105` (`{ expr }` payload — via `trimKeepingLeadingNewlines`
   and its inner `trim(String(rest))`), `:171` (`@template(…)`/`@layout(…)`
   raw argument list — note `RawSwift.position` is computed by the cursor
   before trimming, so positions do not move), `:188` (directive clause),
   `:281` (component attribute `={ … }` expression). `TemplateProp.trim`
   (`TemplateProp.swift:242`) already uses `isWhitespace` and handles CRLF;
   it is *not* aligned (see Non-Goals). `MarkupContext.swift:768` and
   `TemplateCodegen.swift:517` compare *unicode scalars*, where CRLF is two
   scalars and already handled — untouched.

   **Golden impact: none.** No file under `Goldens/` or
   `GoldenHarnessFixtures/` contains a `\r` (checked with
   `grep -rl $'\r'`), and the repo has no `.gitattributes`, so a CRLF
   fixture would be at the mercy of editors and git autocrlf. The proof is
   therefore a unit test plus one swiftc case, not a golden; no
   `expected.*` and no `CompiledGoldens/` mirror moves.

2. **Two stale doc sentences.** `Lexer.swift:16` ("Collecting several
   diagnostics is #8's job") and `Parser.swift:21-22` ("… #8's job, exactly
   as it is for `Lexer.tokenize()`") describe #8 as future work, while
   `TemplateCompiler`'s header (`TemplateCompiler.swift:8-16`) records
   #8's actual decision: these stages stop at their first error on
   purpose. Point both at that decision. `LexError.swift:4` ("which is what
   #8 formats") is accurate and stays.

### A2. Files to Touch

- `Sources/CumulusTemplates/Lexer.swift` — the three predicate lines
  (`:319`, `:322`, `:338`) become `first == " " || first == "\t" ||
  first.isNewline` (and `last` likewise); one shared `private static func
  isTrimmable(_:)` is fine if the implementer prefers, but nothing else
  in the helpers changes; the `tokenize()` doc sentence at `:16`.
- `Sources/CumulusTemplates/Parser.swift` — the `parse()` doc sentence at
  `:21-22`.
- `Tests/CumulusTemplatesTests/LexerTests.swift` — one new `Lexer` case.
- `Tests/CumulusTemplatesTests/SourceLocationTests.swift` — one new case
  using the existing `expectTypeError(in:reportedAt:)` helper.

Nothing else: no `Token.swift` wording change is needed ("whitespace-
trimmed" stays true), no golden, no README, no `TemplateProp`.

### A2. Order of Operations

1. **Predicate.** Edit the three loops in `Lexer.swift`. Build and run the
   whole test suite: it must stay green with `git status --porcelain`
   showing only `Lexer.swift` — the mechanical check that no LF-only
   golden or unit expectation depended on the old set (the corpus has no
   CRLF, and the only `isNewline`-but-not-LF/CR characters would have to
   sit at a payload edge to matter).
2. **Unit test.** `Lexer` suite, `carriageReturnLineFeedIsTrimmedFromPayloads`,
   parameterised over the four call sites so each is pinned once:
   - interpolation `"{\r\n  post.title\r\n}"` → `.interpolation("\r\npost.title")`
     (leading CRLF kept as-is, spaces after it dropped, trailing CRLF gone);
   - blank interpolation `"{\r\n}"` → `.interpolation("")`;
   - directive `"@if x\r\n{\r\n}"` → clause `"x"`;
   - header `"@template(\r\npost: Post\r\n)"` → `RawSwift.source == "post: Post"`
     with `position` unchanged from what the LF form reports at the same
     line/column (line 2, column 1);
   - component attribute `"<Card title={ 3\r\n } />"` → `.expression("3")`.
   Also assert positions in the interpolation case equal the LF twin's
   (`carriageReturnLineFeedIsOneLineBreak` already pins line counting; this
   pins that trimming did not disturb it).
3. **swiftc case.** `Source location` suite,
   `aCarriageReturnLineFeedTemplateReportsTheExpressionLine`:
   `expectTypeError(in: "@template(post: Post)\r\n<h1>{\r\n  post.titel }</h1>",
   reportedAt: "posts/show.html:3:")`. This is the one automated proof
   that swiftc counts a kept CRLF as a line, which a golden cannot carry
   safely. Same skip rule as its siblings.
4. **Docs.** `Lexer.tokenize()`: "Scans the whole template and stops at
   the first construct it cannot delimit. That is by design, not a gap: a
   lexical error loses the structure after it, and any recovery would
   report cascades about lines that are fine — `TemplateCompiler` records
   the decision and reports this one error beside whatever else the run
   produced." `Parser.parse()`: "Parses the whole template and stops at
   the first construct that does not nest, for the reason
   `Lexer.tokenize()` gives — see `TemplateCompiler`, which owns the
   collect-or-stop decision per stage." No other comment changes.
5. **Preflight and push.** `/preflight`; stage the four files explicitly.
   PR body: the predicate and why not `isWhitespace`, "kept as-is, not
   normalised", the four call sites, and "no golden moves — CRLF is proved
   by unit + swiftc because fixtures cannot carry line endings reliably".

### A2. Test Strategy

- **`Lexer`**: `carriageReturnLineFeedIsTrimmedFromPayloads` (step 2), a
  single parameterised case covering all four trim call sites and the
  blank-payload rule; existing `anInterpolationKeepsItsLeadingNewlines`
  and `carriageReturnLineFeedIsOneLineBreak` unchanged and still passing.
- **`Source location`**: the CRLF case (step 3); runs on macOS and Linux
  CI as the two existing cases do.
- **`Golden files` / `Compiled goldens parity`**: no change; the
  acceptance check for step 1 is that nothing under `Tests/` moves.
- No golden is added for CRLF, deliberately: git and editors may
  normalise line endings in fixture files, so a CRLF golden could pass or
  fail depending on checkout settings rather than on the compiler.

### A2. Non-Goals

- **No `isWhitespace`** in the lexer helpers and no widening beyond
  {space, tab} ∪ `isNewline`.
- **No normalisation of kept line breaks** (CRLF → LF) in payloads or
  anywhere else; the template's bytes flow through.
- **No change to `TemplateProp.trim`** — it already accepts CRLF through
  `isWhitespace`; narrowing it to the lexer's predicate would turn an NBSP
  in a prop entry from silently trimmed into `malformedProp`, a behaviour
  change with no need behind it. If the two predicates should ever be
  unified, that is its own small issue.
- **No `.gitattributes`** or CRLF fixtures; no change to
  `MarkupContext`/`TemplateCodegen` scalar comparisons, which are already
  CRLF-correct.
- **No other doc rewrites** (`LexError.swift:4` stays; round-2 nits 1 and
  2 are not in scope of this amendment).

### A2. Risks

- **Exotic line breaks and swiftc.** `isNewline` also matches VT, FF,
  NEL, U+2028 and U+2029. `Cursor` already counts those as line breaks
  while swiftc does not, so a template containing one is already
  mis-mapped by one line regardless of trimming; keeping such a character
  at the front of a payload would put it into generated Swift source
  outside a literal. No real template does this and no Prose view can;
  it is noted, not modelled. If a reviewer wants the kept set narrower
  than the stripped set, the answer is "keep only `\n`, `\r`, `\r\n`;
  strip anything `isNewline`" — two lines, no other consequence.
- **A trailing CRLF that used to survive into `buffer.text(x\r\n)`** is
  now stripped; that generated form compiled before and compiles after,
  so no user-visible behaviour changes except cleaner tokens.
