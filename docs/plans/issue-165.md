# Issue #165: Gap: { expr } inside <style> is HTML-escaped but RAWTEXT is never entity-decoded

## Understanding

`{ expr }` inside `<style>` compiles to `buffer.text(expr)`, which HTML-escapes.
A browser never entity-decodes RAWTEXT, so `"Playfair Display", Georgia, serif`
reaches the stylesheet as `&quot;Playfair Display&quot;, …` and the CSS is
silently invalid. ADR 0021 (accepted 2026-11-10, extends 0005; the file is in
this worktree, **untracked**) decides the fix, and this plan implements it:

1. `CumulusView` gains `SafeCSS` and an `HTMLBuffer.css(_:)` overload set whose
   `@available(*, unavailable)` members turn a `String` inside `<style>` into a
   compile error on the template's line.
2. `MarkupContext` stops giving every text element one *plain* verdict.
   `<title>`/`<textarea>`/`<noscript>` stay as they are, HTML `<style>` content
   gets a new *css* verdict (codegen emits `buffer.css(expr)`), and
   `<xmp>`/`<iframe>`/`<noembed>`/`<noframes>`/`<plaintext>` content is refused
   with a new `CodegenError.interpolationInRawText`.
3. The goldens and the compiled-golden test that pin the broken `&quot;` output
   change deliberately.

Everything below marked "probed" was run while planning: the overload set
against a patched copy of the real `CumulusView` sources on Swift 6.4.2 (macOS)
and 6.2.4 (`swift:6.2-noble`), and the compiler change against a patched copy
of `Sources/CumulusTemplates` with the whole existing `CumulusTemplatesTests`
suite run on top of it. The ADR is implementable: the overloads coexist without
ambiguity and the diagnostic lands on the template line. Three places where the
ADR's text does not match what the scanner can know are listed under
**Risks / ADR conflicts**. The plan states the interpretation it uses for each.
Read that section before approving the plan.

One correction to the brief that launched this plan: `Tests/CumulusViewTests/CompiledGoldens/`
is not compiled by the build plugin. The files are verbatim copies of
`expected.swift`, compiled as ordinary sources of the `CumulusViewTests` target.
The constraint is the same either way: no file there may fail to compile.

## Milestone

M1 (Prose public read path). The pulling need is
`prose-rails/app/helpers/site_helper.rb` (`typography_style_tag`,
`background_style_tag`, `dark_theme_style_tag`), rendered on every page by
`layouts/application.html.erb` (#123). `font_family_value` yields
`"Playfair Display", Georgia, serif`, CSS syntax whose quotes are mandatory.
prose-swift works around the gap today with the hand-written
`app/helpers/ThemeStyles.swift`.

## ADR Coverage

`docs/adr/0021-interpolation-inside-style-is-safecss.md` covers every new
app-facing name: `SafeCSS`, `SafeCSS(trusted:)`, `HTMLBuffer.css(_:)`,
`CodegenError.interpolationInRawText`. No `/design-api` run is needed. The ADR
file is untracked, so committing it is step 1 of this plan. ADR 0005 and
ADR 0002 are extended, not edited.

## Files to Touch

Framework sources:

- `Sources/CumulusView/SafeCSS.swift` (new) — `public struct SafeCSS: Sendable, Hashable, CustomStringConvertible` with `public init(trusted:)` and `description`; `///` docs carry the Rails analogue (`tag.style(css.html_safe)`) and the "must not gain" list (no `ExpressibleByStringLiteral`, no `+`), modelled on `SafeHTML.swift`.
- `Sources/CumulusView/HTMLBuffer.swift` — the `css(_:)` overload set (four available, four unavailable), the `</` → `<\/` writer, and one sentence in the type's doc comment saying generated code calls `css` inside `<style>`.
- `Sources/CumulusTemplates/MarkupContext.swift` — `Verdict.css`, `Path.Emission.css`, the per-element split in `Path.emission`, the two new rules in `verdict`, a second verdict accessor that keeps today's rules for XML, and the doc comments (`State.rawText`, `Verdict`, the numbered combine order).
- `Sources/CumulusTemplates/TemplateCodegen.swift` — the `.interpolation` case emits `buffer.css(…)` on a css verdict and asks the XML accessor when `!format.isHTML`; `needsQuotes` maps `.refuse(.rawText)` to the new error; the header doc and `needsQuotes` doc are updated.
- `Sources/CumulusTemplates/CodegenError.swift` — `case interpolationInRawText(position: SourcePosition)`, its `position` arm, its `message`, and a clause in the enum's header doc.

Template-compiler tests:

- `Tests/CumulusTemplatesTests/Goldens/codegen-text-regions/input.html` — prop `c: String` becomes `c: SafeCSS`; the line-1 comment stops saying "all String".
- `Tests/CumulusTemplatesTests/Goldens/codegen-text-regions/expected.tokens`, `expected.ast`, `expected.swift` — regenerated (the header payload and the comment text appear in all three; `expected.swift` also moves `buffer.text(c)` to `buffer.css(c)`).
- `Tests/CumulusTemplatesTests/Goldens/codegen-style-css/` (new: `input.html`, `expected.tokens`, `expected.ast`, `expected.swift`) — the issue's probe line plus numbers, an optional, `<noscript><style>`, `<title>` and a `style=` attribute.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-in-raw-text/` (new: `input.html`, `expected.diagnostics` only) — the five refused elements.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — the "text elements fork the scanner" section (around line 250) and one sentence in "Formats".
- `Tests/CumulusTemplatesTests/MarkupContextTests.swift` — two existing verdict rows change, new rows are added.
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — one row leaves `textElementContentWithoutMarkupIsPlain`; new tests in "Codegen attribute context" and "Codegen formats"; the new error joins `attributeErrorsAreDiagnostics`.
- `Tests/CumulusTemplatesTests/SourceLocationTests.swift` — the stub `CumulusView` gains `SafeCSS` and the `css` overloads; two new tests.

Runtime tests:

- `Tests/CumulusViewTests/SafeCSSTests.swift` (new) — the type's contract.
- `Tests/CumulusViewTests/HTMLBufferTests.swift` — new suite `"HTMLBuffer css"`.
- `Tests/CumulusViewTests/CompiledGoldens/codegen-text-regions.swift` — re-copied from the regenerated `expected.swift`.
- `Tests/CumulusViewTests/CompiledGoldens/codegen-style-css.swift` (new) — verbatim copy of the new `expected.swift`.
- `Tests/CumulusViewTests/CompiledGoldenTests.swift` — `expectedMirroredCount` 31 → 32, `textRegionsQuoteAndEscape` rewritten for `SafeCSS`, one new render test.
- `Tests/CumulusDataTests/CompileFail/view-css-string.swift`, `view-css-substring.swift`, `view-css-safehtml.swift`, `view-css-describable.swift` (new) — one unavailable overload each, against the real module.
- `Tests/CumulusDataTests/CompileFailTests.swift` — four new `@Test`s and a line in the suite doc.

Docs and bookkeeping:

- `docs/adr/0021-interpolation-inside-style-is-safecss.md` — committed as it stands (not edited).
- `.claude/skills/cumulus-conventions/SKILL.md` — the `{ }` rules (around lines 86–120) and the `@children` rule's element list are checked; two new lines are added.
- `docs/issues/m1/README.md` — tick the #165 box (line 135).
- `docs/plans/issue-165.md`, `.claude/agent-memory/issue-planner/*` — committed by explicit path (agent memory is versioned on purpose).

## Order of Operations

1. **Commit the inputs.** `git add` by explicit path:
   `docs/adr/0021-interpolation-inside-style-is-safecss.md`,
   `docs/plans/issue-165.md`, and the changed files under
   `.claude/agent-memory/issue-planner/`. Do not edit the ADR.

2. **`SafeCSS`** (`Sources/CumulusView/SafeCSS.swift`). Public surface is
   exactly the ADR's: the three conformances, `init(trusted:)`, `description`
   (returns the trusted string). Keep the stored string non-public, because the
   ADR lists no `value` member. No `Codable`, no literal conformance, no
   operators. Verify: `swift build --target CumulusView`.

3. **`HTMLBuffer.css(_:)`** (`Sources/CumulusView/HTMLBuffer.swift`). Eight
   overloads, all `public mutating func css(_:)`:

   | Parameter | Availability | Behaviour |
   |---|---|---|
   | `SafeCSS` | available | bytes as-is, `</` written `<\/` |
   | `SafeCSS?` | available | `nil` writes nothing, else as above |
   | `some BinaryInteger` | available | `description`, as-is |
   | `some BinaryFloatingPoint` | available | `String(describing:)`, as-is |
   | `String` | unavailable | message A |
   | `Substring` | unavailable | message B |
   | `SafeHTML` | unavailable | message C |
   | `some CustomStringConvertible` | unavailable | message D |

   Facts the implementer needs (all probed on 6.4.2 and 6.2.4):
   - `BinaryFloatingPoint` does not refine `CustomStringConvertible`, so
     `value.description` does not compile there (`value of type 'some
     BinaryFloatingPoint' has no member 'description'`). `String(describing:)`
     gives `1.5`, `0.1` for a `Float`, `1e-07`, `1.25` for a `CGFloat`.
   - Overload resolution needs no extra help. `SafeCSS` is itself
     `CustomStringConvertible` and still picks the concrete overload. `Int`,
     `UInt8`, `Double`, `Float`, `CGFloat`, integer and float literals,
     `t.size * 2`, `t.weight + 1` and `maybe ?? SafeCSS(trusted: "red")` all
     pick an available overload with no warning under `-warnings-as-errors`.
     `String`, a string literal, an interpolated literal, `Substring`,
     `SafeHTML`, `Bool`, `Character`, `Date`, `Decimal` and a
     `CustomStringConvertible` enum all pick an unavailable one.
   - The messages used in the probe, which lint clean and satisfy the
     acceptance criterion (each names `SafeCSS(trusted:)` and `style="…"`).
     Message A is the ADR's verbatim. swiftc prefixes each with
     `'css' is unavailable: `.
     - A: `a String inside <style> is written without HTML decoding — validate it and wrap it in SafeCSS(trusted:), or move the value to a style="…" attribute`
     - B: the same sentence with `a Substring`.
     - C: `SafeHTML is trusted as HTML, not as CSS — wrap validated CSS in SafeCSS(trusted:), or move the value to a style="…" attribute`
     - D: `only SafeCSS and numbers are written inside <style> — validate the value and wrap it in SafeCSS(trusted:), or move it to a style="…" attribute`
   - Shapes the ADR's table does not list fall through to swiftc's own
     wording, still on the template line: `String?` and `SafeHTML?` give
     `cannot convert value of type 'String?' to expected argument type
     'SafeCSS?'`; `Int?` and a type with no `description` give `no exact
     matches in call to instance method 'css'`. Leave them (see Non-Goals).

   The `</` writer: scan the value's UTF-8 once and write `<\/` wherever `<` is
   followed by `/`, reusing the contiguous-storage fallback pattern of
   `appendEscaped`. Also write a leading `/` as `\/` when the buffer's last
   byte is `<` (see conflict 3). Every byte involved is ASCII, so no scalar is
   split. Document each overload with `///`, Rails analogue included.
   Verify: step 4's tests.

4. **Runtime tests** (`SafeCSSTests.swift`, the `"HTMLBuffer css"` suite). See
   Test Strategy. Verify: `swift test --filter CumulusViewTests`.

5. **`MarkupContext`**. No scanner state changes; only what a path *wants* and
   how the wants combine.
   - `Path.Emission` and `Verdict` each gain `css`.
   - A path in `rawText(closer:, matched: 0)` wants, by closer: `</style` →
     `css`; `</title`, `</textarea`, `</noscript` → `plain` (unchanged);
     `</xmp`, `</iframe`, `</noembed`, `</noframes`, `</plaintext` →
     `refuse(.rawText(closer:))`. This reuses the existing `State.rawText`
     case; no new `State` case is needed.
   - `verdict`'s combine order becomes (new rules are 4 and 5):
     1. any path in a script → `refuse(.script)`;
     2. any path in a comment → `refuse(.comment)`;
     3. any `unknown` path → `ambiguous(.arms)`;
     4. any path refusing as raw text → `refuse(.rawText(closer:))`;
     5. any path wanting `css` → `css` if every *other* path is in element
        text (`State.text`) or in `<noscript>` content with no closer in
        progress, otherwise `ambiguous(.textElement)`;
     6. onwards: today's rules 4–7, unchanged.
   - XML must keep today's behaviour (ADR 0021: "XML and text templates … are
     unaffected"; `XMLBuffer` has no `css`). Add a second accessor that runs
     the *old* per-path emission and the old order. The probe named them
     `verdict` (HTML rules, so the existing tests keep their spelling) and
     `uniformVerdict`; the names are the implementer's. Do not thread a flag
     through `MarkupContext.init`: `static let unknown` is assigned over the
     context after a non-neutral loop and would drop it.
   - `isElementText`, `scan`, `union`, `isSubset`, `dedupe` are untouched.

6. **`CodegenError.interpolationInRawText(position:)`**. Message used in the
   probe (lints clean at 110 columns with `\` continuations, no trailing
   period):
   `An interpolation cannot sit inside <xmp>, <iframe>, <noembed>, <noframes> or <plaintext> — in HTML a browser reads their content without decoding entities, so an escaped value would arrive corrupted; move the value out of the element or onto an attribute`
   It names no single element on purpose: when directive arms open different
   elements, a named one would be false on some arm, and the list is true on
   all of them. The remedy holds for every shape that reaches the case.

7. **`TemplateCodegen`**. In the `.interpolation` case: take the HTML verdict
   when `format.isHTML`, the XML accessor otherwise (`.txt` still skips the
   scanner); emit `buffer.css(swift)` instead of `buffer.text(swift)` on a css
   verdict; nothing else about the statement, its pragma or the quote logic
   changes. In `needsQuotes`: `.css` returns `(false, nil)` like `.plain`, and
   an explicit `.refuse(.rawText)` arm returns the new error (today it would
   fall into the catch-all `interpolationInAmbiguousContext`).
   Verify: step 8.

8. **Unit tests for 5–7** (`MarkupContextTests`, `CodegenTests`). See Test
   Strategy. Verify: `swift test --filter CumulusTemplatesTests` fails only in
   `GoldenTests` on `codegen-text-regions`.

9. **Goldens.** Edit `codegen-text-regions/input.html`, add the two new fixture
   directories (inputs are given in Test Strategy), then run
   `CUMULUS_UPDATE_GOLDENS=1 swift test --filter CumulusTemplatesTests.GoldenTests`
   and read `git status --porcelain` and every hunk. Expected: three modified
   stage files in `codegen-text-regions`, three new ones in
   `codegen-style-css`, one `expected.diagnostics` and **no** stage file in
   `diagnostic-interpolation-in-raw-text`. `diagnostic-interpolation-in-text-element`
   and every other fixture must be byte-identical; a moved file anywhere else
   is a bug, not a refresh.

10. **Compiled goldens.** Copy both `expected.swift` files verbatim into
    `Tests/CumulusViewTests/CompiledGoldens/`, bump `expectedMirroredCount` to
    32, update and add the render tests. Verify:
    `swift test --filter CumulusViewTests`.

11. **Compile-failure proof.** Extend the `SourceLocationTests` stub and add
    its two tests; add the four `view-css-*.swift` fixtures and their tests.
    Verify: `swift test --filter SourceLocationTests` and
    `swift test --filter CompileFailTests` (the latter needs a prior
    `swift build`, which `swift test` performs).

12. **Docs.** `Goldens/README.md`: rewrite the paragraph that says an
    interpolation inside "`<title>`, `<textarea>`, `<style>` and the rest
    compiles when both readings agree" into the three-way split, name both new
    fixtures, and add to "Formats" that the split is HTML-only (the sentence
    "every refusal above holds in them" is no longer true of
    `interpolationInRawText`). `cumulus-conventions/SKILL.md`: change "Inside
    `<style>`, `<title>` and `<textarea>` it is legal where …" so `<style>` is
    described separately, and add the two lines the ADR promises: inside
    `<style>` a value must be `SafeCSS` or a number (a `String` is a compile
    error; `style="{ x }"` is the escaped alternative), and CSS braces in a
    template are written `\{ \}`. Also name the five refused elements.

13. **Ledger and gate.** Tick `#165` in `docs/issues/m1/README.md`. Run
    `bin/check` and state the result in the PR body, together with the
    planner's 6.2.4 container probe of the overload set (described above; it
    was run on a scratch copy, not on the branch). The CLI generator is not
    touched, so `CUMULUS_GENERATOR_BUILD=1` is not required. PR body ends with
    the attribution line; commit body says "serves M1".

## Test Strategy

**`SafeCSSTests` (new, Swift Testing).** `description` returns the trusted
string unchanged; equal strings are equal and hash equal; a `SafeCSS` passed to
`HTMLBuffer.text(_:)` is HTML-escaped (the `style="…"` path the ADR relies on:
`"Playfair Display"` renders `&quot;Playfair Display&quot;`).

**`"HTMLBuffer css"` suite (new, in `HTMLBufferTests.swift`).**
- `SafeCSS` is written byte-for-byte, quotes and `&` included (the issue's
  value, asserting no `&quot;`).
- `</` → `<\/`, as an argument table: `</style>`, `</STYLE>`, `a</b</c`, a lone
  `<`, a lone `/`, `<<//`, a non-ASCII value around `</`.
- `nil` `SafeCSS?` writes nothing; a non-nil one matches the non-optional.
- Numbers: `Int`, `UInt8`, `Double`, `Float(0.1)` (must print `0.1`, the reason
  `String(describing:)` is used rather than a `Double` conversion).
- Two consecutive calls, first ending `<`, second starting `/style>`, do not
  produce `</style` in `content` (conflict 3).
- A bridged, non-contiguous `NSString` value takes the fallback path (follow
  the existing "HTMLBuffer bridged strings" suite).

**`MarkupContextTests`.** In the `verdicts` table:
- `("<style>.a ", .plain)` becomes `.css`.
- `("<plaintext><a href=", .ambiguous(.textElement))` becomes
  `.refuse(.rawText(closer: "</plaintext"))`. This is deliberate: the element
  is refused whatever follows, and the old message's remedy ("quote the value")
  would only lead to the new refusal.
- New rows: `<svg><style>.a ` → `.css`; `<noscript><style>.a ` → `.css`;
  `<title><style>` → `.ambiguous(.textElement)`; `<style>a<b x="` →
  `.ambiguous(.textElement)`; `<xmp>`, `<iframe>`, `<noembed>`, `<noframes>`,
  `<plaintext>` → `.refuse(.rawText(closer:))`; `<iframe src=` → `.quoted`;
  `<xmp>x</xmp><a href=` → `.quoted`.
- Unchanged rows that must stay green without edits: `<title>`,
  `<textarea><a x="`, `<noscript><img src="`, `<style>x</sty`,
  `<style>a<b x=`, `<noscript><img src=`.
- One test for the XML accessor: `<style>.a ` and `<xmp>` are both `.plain`.

**`CodegenTests`.**
- `textElementContentWithoutMarkupIsPlain`: remove the `<style>` row (three
  rows remain) and add `styleContentIsEmittedAsCSS`, asserting
  `buffer.css(x)`, no `buffer.text(x)`, and the same two unmodified `raw` runs.
- `"Codegen attribute context"`: a parameterised test that each of the five
  elements throws `interpolationInRawText`; a test that
  `<iframe src={ z }></iframe>` still compiles with the quoted `href`-style
  output (regression control); `<title><style>{ x }` and `<style>a<b x="{ x }"`
  throw `interpolationInTextElement`.
- `"Codegen formats"`: in `.rss`, `<style>{ a }</style><xmp>{ a }</xmp>`
  compiles to two `buffer.text(a)` and no `buffer.css`.
- Add the new case to `attributeErrorsAreDiagnostics`' argument list.

**Goldens.** Inputs (comments are brace-free, per `/golden`):

`codegen-text-regions/input.html` — line 2 becomes
`@template(z: String, y: String, mode: String, title: String, body: String, c: SafeCSS)`
and line 1's `props: all String` becomes `props: String, except c: SafeCSS`.
Line 9 is unchanged. Not a regression: the fixture pinned the defect the issue
reports, and ADR 0021 names it.

`codegen-style-css/input.html` (probed; generates `struct CodegenStyleCss`,
five `buffer.css` and two `buffer.text`, and typechecks under
`-warnings-as-errors`):

```html
<!-- props: font: SafeCSS, size: Double, weight: Int, accent: SafeCSS? — inside HTML <style> every interpolation is buffer.css; the same value in a style attribute, and in <title>, is buffer.text -->
@template(font: SafeCSS, size: Double, weight: Int, accent: SafeCSS?)
<title>{ font }</title>
<style>:root \{ --font-display: { font }; \}</style>
<style>
  h1 \{ font-size: { size }rem; font-weight: { weight }; color: { accent }; \}
</style>
<noscript><style>h1 \{ font-family: { font }; \}</style></noscript>
<h1 style="font-family: { font }">x</h1>
```

`diagnostic-interpolation-in-raw-text/input.html` (probed; five errors at 4:6,
5:9, 6:10, 7:11, 8:12, and none on line 3, which is the control that an
attribute on `<iframe>` still compiles):

```html
<!-- props: a: String — deliberately broken: an interpolation inside each element whose content HTML reads without decoding entities; the attribute spellings compile -->
@template(a: String)
<iframe src={ a } title="{ a }"></iframe>
<xmp>{ a }</xmp>
<iframe>{ a }</iframe>
<noembed>{ a }</noembed>
<noframes>{ a }</noframes>
<plaintext>{ a }
```

Existing goldens that must not move: all of them except
`codegen-text-regions`. In particular
`diagnostic-interpolation-in-text-element` (the acceptance criterion) and
`xml-feed` (whose `<title>{ … }</title>` stays `buffer.text`).

**`CompiledGoldenTests`.**
- `textRegionsQuoteAndEscape`: keep `hostile` for the five `String` props; give
  `c` its own value, `SafeCSS(trusted: "red; } </style><script>x")`, and expect
  the style line to be `<style>.a { color: red; } <\/style><script>x }</style>`.
  Keep `!html.contains("<b>")` and `!html.contains("</title></textarea>")`, and
  add `!html.contains("</style><script>")`. After this no assertion expects
  `&quot;` inside `<style>` (the `escaped` constant is still used for the other
  five lines, where it is correct).
- New `styleInterpolationsAreCSS`: render `CodegenStyleCss` with
  `font: SafeCSS(trusted: "\"Playfair Display\", Georgia, serif")`,
  `size: 2.5`, `weight: 700`, `accent: nil`, and expect the exact line
  `<style>:root { --font-display: "Playfair Display", Georgia, serif; }</style>`
  (the issue's acceptance string), `font-size: 2.5rem; font-weight: 700; color: ;`,
  the `<title>` and `style="…"` occurrences escaped as `&quot;Playfair Display&quot;`.
- The parity suite picks both copies up by directory scan; only the count moves.

**Compile-failure proof.** Two layers, because no single one proves both halves
of the criterion:

1. *The real overload set refuses* — `CompileFailTests` (existing harness,
   `view-` prefix, real `CumulusView` module from `.build/debug`). Four
   fixtures, each a hand-written `Template` whose `render` holds one line
   marked `// COMPILE-FAIL` (`buffer.css(aString)`, `aSubstring`, `aSafeHTML`,
   `aBool`) and, beside it, the accepted spellings (`SafeCSS`, `SafeCSS?`,
   `Int`, `Double`), so the harness's built-in positive control (fixture minus
   the marked line, `-warnings-as-errors`) proves the available overloads
   resolve warning-free. Each test names `'css' is unavailable`,
   `SafeCSS(trusted:)` and `style=`. One marker per fixture is a harness rule,
   hence four files.
2. *swiftc reports it on the template's line* — `SourceLocationTests`
   (existing; stub `CumulusView`, real `TemplateCompiler`). The stub gains
   `SafeCSS` and the `css` overloads, with the `String` one unavailable.
   `aStringInsideStyleIsUnavailableAtTheTemplateLine` compiles
   `@template(font: String)\n<p>x</p>\n<style>:root \{ --font-display: { font }; \}</style>`
   and expects `reportedAt: "posts/show.html:3:"`, `naming: "'css' is unavailable"`.
   `aSafeCSSInsideStyleTypechecks` is the same template with `font: SafeCSS`
   and expects status 0. Pin the line only, never the column (it is 16, the
   generated statement's indentation). Probed output on both toolchains:
   `posts/show.html:3:16: error: 'css' is unavailable: a String inside <style> …`.

   What it costs: twelve extra `swiftc` processes per test run (four
   negatives and four controls in layer 1; two stub module builds and two
   typechecks in layer 2), each well under a second in the planning probes;
   all skip cleanly when `swiftc` is not on `PATH`. The stub
   duplicates the overload signatures, which is why layer 1 exists. Rejected: a
   generated temp package built with a nested `swift build` (minutes per run,
   and the repo's rule is no nested builds in tests), and a non-compiling file
   under `CompiledGoldens/` (breaks the test target).

No Mongo is involved. No generator test changes.

## Non-Goals

- No validating constructors (`SafeCSS(hex:)`, font-stack builders) and no CSS
  value types. ADR 0021 rejects both.
- No `Codable` for `SafeCSS`, no public `value` property, no literal
  conformance, no `+`.
- No `css` on `XMLBuffer` or `TextBuffer`, and no change to how `.xml`, `.rss`
  or `.txt` templates compile.
- No unavailable overloads beyond the ADR's four. `String?`, `Int?` and
  non-describable types keep swiftc's own wording; if that proves confusing in
  the port, file a follow-up rather than widening the set here.
- No change to `interpolationInTextElement`'s message, to the scanner's states
  or forks, or to `<noscript>`, `<title>`, `<textarea>` behaviour.
- No foreign-content (SVG/MathML) tracking in `MarkupContext` (conflict 1).
- No lexer change so that bare CSS `{ }` works inside `<style>`. `\{ \}`
  stays, and the conventions skill documents it.
- No edit to ADR 0005, 0008 or 0021, and no port work: replacing
  `prose-swift/app/helpers/ThemeStyles.swift` with an `.html` component is
  Prose's change, after this merges.
- No new `CumulusFixtures` view. `CompiledGoldens` plus the compile-fail tests
  cover it.

## Risks / ADR conflicts

The mechanism the brief worried about is fine: the unavailable overloads
coexist with the generic numeric ones on both toolchains, and
`#sourceLocation` puts the error on the template line. The conflicts are
elsewhere, in what the ADR assumes the scanner knows.

**Conflict 1 — "HTML-namespace `<style>`" is not something the compiler can
decide.** The ADR says foreign-content `<style>` keeps ADR 0005's rule and that
"the ambiguous cases are already refused". `MarkupContext` has no tree builder:
at any `<style>` start tag it forks into a RAWTEXT path and a data path and
keeps both until `</style>`. Probed on `master`:
`<svg><style>.a \{ fill: { c } \}</style></svg>` is **not** refused today; both
paths agree on *plain* and it compiles to `buffer.text(c)`, which is correct
for SVG (foreign `<style>` is entity-decoded). ADR 0005 refuses only when the
data path is somewhere other than element text (`<svg><style><b href={ z }>`).
So the same path set, {style RAWTEXT, element text}, describes HTML `<style>`
and SVG `<style>`, and one verdict must serve both.

This plan's interpretation: that path set is the *css* verdict. The
consequences for inline SVG `<style>` are (a) a `String` there stops compiling
and needs `SafeCSS`, and (b) a `SafeCSS` is written unescaped where the browser
does decode entities and parse markup, so the ADR's guarantee that "no value,
even a wrongly trusted one, can end the `<style>` element" holds for HTML
`<style>` only. The same applies to the one other producer of that path set,
directive arms: `@if on { <style> }{ c }@if on { </style> }` (probed: emits
`buffer.css(c)`).

Alternatives, neither planned: refuse whenever the css and text readings
coexist (refuses every `<style>` interpolation, which the ADR rejects), or
teach the scanner foreign content (`<svg>`/`<math>` depth, integration points,
breakout tags), which is a redesign of the part of the compiler that decides
escaping. If the maintainer wants SVG `<style>` handled differently, that is a
new extends-record before implementation, not a tweak during it. Prose has no
interpolated SVG `<style>`.

**Conflict 2 — two shapes that compile today become refusals; one nested shape
needs a rule the ADR does not state.** Where a css path coexists with a path
that is *not* element text, emitting `css` would be wrong on the other reading
and `text` is the bug being fixed, so the plan refuses with the existing
`interpolationInTextElement` ("wherever the two readings differ"):
- `<style>a<b x="{ c }"></style>` (data reading: a quoted attribute value);
- `<title><style>{ c }</style></title>` (HTML reading: RCDATA, which needs
  escaping).

Both compiled to `buffer.text` before. Neither is realistic. That message's
first remedy ("quote the value") does not help in these two shapes; its second
("move the value outside the element") does. The message is left unchanged so
the existing golden does not move.

`<noscript><style>{ c }</style></noscript>` is treated the other way: the ADR
says `<noscript>` is unchanged, and `css` is right on both readings (scripting
off: it is a real `<style>`; scripting on: the bytes are discarded RAWTEXT whose
only hazard, `</noscript`, the `</` rewrite removes). So a `<noscript>`-content
path is allowed beside a css path. This is a judgment call; the stricter option
is to refuse it like the two above.

Also changed, in a unit test only: `<plaintext><a href={ z }>` moves from
`interpolationInTextElement` to `interpolationInRawText`.

**Conflict 3 — "`</` is always written as `<\/`" cannot hold per call.** With a
stateless rewrite, `{ a }{ b }` with `a` ending in `<` and `b` starting with
`/style>` writes `</style>` across two `css` calls. The plan closes that by
having `css` check the buffer's last byte, which adds no API. If the maintainer
prefers the literal stateless reading, drop that check and its test. One
residual remains either way and is documented in the doc comment rather than
fixed: a value ending in `<` followed by template text that begins `/style>`.
The developer would have had to type a closer with no `<`, which is broken
markup by construction. (`<{ x }` inside `<style>` is already refused as
`interpolationAsElementName`.)

**Other risks.**
- Any app template interpolating a `String` in `<style>` stops compiling. That
  is the ADR's intent. Checked: nothing under `Sources/CumulusFixtures`,
  `Sources/cumulus/AppTemplate` or `prose-swift/app` does, and none of them
  interpolates inside the five newly refused elements.
- `verdict`'s combine order is load-bearing for messages. Insert the new rules
  exactly where step 5 says; the patched-copy run of the existing suite (422
  tests) failed only the four pins this plan changes on purpose
  (`codegen-text-regions`, the `<style>` row of
  `textElementContentWithoutMarkupIsPlain`, and the two `verdicts` rows).
- The post-change strings quoted here came from a scratch copy. If the
  implementer rewords a message, re-run the format lint and regenerate the
  golden rather than hand-editing `expected.diagnostics`.
- `bin/check` runs the local toolchain only. The swiftc wording was checked on
  6.2.4 against a scratch copy; nothing in this change is path- or
  Glibc-sensitive, so no further container run is required, but say in the PR
  body which probe was the planner's.

**Maintainer rulings (2026-11-10).** All three conflicts were resolved as
this plan proposes, and ADR 0021 was amended before its first commit to say
so: (1) every `<style>` path set, SVG included, is the css verdict, recorded
as a known limit; (2) the two nested shapes are refused and
`<noscript><style>` is allowed as css; (3) `css` checks the buffer's last
byte.

## Complexity Assessment

medium — the runtime half is small and fully probed, but the verdict split
touches the code that decides escaping, changes four existing pins on purpose,
and carries three interpretation points that need the maintainer's sign-off.

## Amendment 1 — review round 1 on PR #182 (2026-11-12)

Source: the issue-reviewer's findings posted on PR #182 (no Blocking findings,
one Should Fix, five nits). The maintainer asked for this follow-up. Every step
below stays inside ADR 0021 as accepted: no new overloads, no verdict changes,
no golden changes.

### Files to Touch

- `.claude/skills/cumulus-conventions/SKILL.md`
- `Tests/CumulusViewTests/HTMLBufferTests.swift`
- `Sources/CumulusTemplates/MarkupContext.swift` (doc comment only)
- `.claude/agent-memory/issue-reviewer/` (commit the reviewer's two existing
  uncommitted notes as they stand; do not edit them)

### Order of Operations

1. **Should Fix: optional numbers inside `<style>`.** In the `<style>` bullet
   of `cumulus-conventions` (around SKILL.md:124-133), add one sentence: an
   optional (`Double?`, `Int?`, `String?`) is not accepted inside `<style>`,
   swiftc reports `no exact matches in call to instance method 'css'` (or a
   `SafeCSS?` conversion error for `String?`), and the fix is to unwrap with
   `??` or `@if let`. Also make the general "`{ }` accepts … optionals of
   those" bullet (around :89-91) point at this exception, so the two don't
   contradict each other. Do NOT add optional `css` overloads; ADR 0021's
   table is the contract.
2. **Nit: SKILL.md:91 line length.** Reflow the line of about 100 characters
   to the file's prevailing width while making step 1's edit.
3. **Nit: untested shapes.** In `HTMLBufferTests.swift`'s `"HTMLBuffer css"`
   suite, add:
   (a) an empty `SafeCSS(trusted: "")` row that appends nothing and leaves a
       trailing `<` already in the buffer intact;
   (b) a three-call carry: `css(SafeCSS(trusted: "a<"))`, then
       `css(nil as SafeCSS?)`, then `css(SafeCSS(trusted: ""))`, then
       `css(SafeCSS(trusted: "/style>"))`, which must produce `a<\/style>`.
   Confirm each new test fails if `var previous = storage.last` is replaced by
   `var previous: UInt8? = nil` (revert the mutation afterwards; say in the
   report that you checked).
4. **Nit: `Verdict.css` doc comment.** Extend it by half a sentence: the same
   path set also comes from a one-armed directive such as
   `@if(x) <style> @end { c }`, which also gets `css`. That is accepted under
   ADR 0021 ("beside element text") and is not a bug to fix. Doc only.
5. Run `swift format` / lint and the affected suites, then commit (imperative
   subject; body names M1 and "review round 1 on PR #182"; end with
   `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`).

### Non-Goals (this amendment)

- `docs/PRD.md:120` ("Raw output only via the `SafeHTML` type"): the PRD's
  syntax section is marked locked. ADR 0021 is the record that extends it, as
  ADR 0005 did. Leave it unchanged.
- The hand-mirrored `css` overloads in the `SourceLocationTests` stub: covered
  by `CompileFailTests` against the real module. No change.
- Any change to verdicts, goldens, error messages or the overload set.

### Complexity Assessment

low — docs and tests only, plus one doc comment.
