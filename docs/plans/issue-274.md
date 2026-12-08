# Issue #274: Gap: `SafeHTML` interpolated in a `<textarea>`, `<title>` or attribute value is written raw

## Understanding

Every `{ expr }` that `MarkupContext` judges `.plain` or `.quoted` compiles to
`buffer.text(expr)`, and `HTMLBuffer.text(_: SafeHTML)` writes raw. That is
right in element text and wrong in `<title>`/`<textarea>` content and in
attribute values, where trusted markup ends the region it sits in.

The design is settled: **ADR 0038** (accepted, already on this branch,
`docs/adr/0038-safehtml-is-refused-in-text-only-positions.md`). Read it first;
it is authoritative. In short:

- `MarkupContext.Verdict.plain` splits. A new `.escaped` verdict is returned
  where today's verdict is `.plain` and at least one candidate path is in
  RCDATA content (`<title>`, `<textarea>`) or a quoted attribute value.
- Codegen emits `buffer.escaped(expr)` for `.escaped` and for `.quoted` (the
  value the compiler quotes itself). Element text and `<noscript>` content
  keep `buffer.text`; `<style>` keeps `buffer.css`.
- `HTMLBuffer.escaped(_:)` mirrors `text(_:)`'s escaping overloads; its
  `SafeHTML` and `SafeHTML?` overloads are `@available(*, unavailable,
  message:)`, so swiftc reports the refusal on the template line.

The first acceptance criterion (an ADR) is met by ADR 0038. This plan covers
the other four.

### What was probed (2026-12-08, Swift 6.4.2 on macOS and 6.2.4 in `swift:6.2-noble`)

All of this was run against scratch copies; nothing below is assumed.

**1. The verdict table.** A candidate patch (the one in Order of Operations
step 1) was applied to a copy of `Sources/CumulusTemplates` and the verdicts
printed:

| Text scanned before `{ x }` | Verdict today | Verdict after | Emits (HTML) |
|---|---|---|---|
| `<p>` | plain | plain | `text` |
| `<noscript>`, `<noscript><p>` | plain | plain | `text` |
| `<title>x</title>`, `<textarea>x</textarea><p>` (closed again) | plain | plain | `text` |
| `<title>`, `<textarea>`, `<svg><title>` | plain | **escaped** | `escaped` |
| `<noscript><title>`, `<noscript><textarea>` | plain | **escaped** | `escaped` |
| `<a title="`, `<a title='` | plain | **escaped** | `escaped` |
| `<noscript><img src="` (noscript path + quoted path) | plain | **escaped** | `escaped` |
| `<textarea><a x="` (RCDATA path + quoted path) | plain | **escaped** | `escaped` |
| join of element text and `<a title="` (`@if(c) { <a title=" }` with no `@else`), both orders | plain | **escaped** | `escaped` |
| join of element text and `<title>`, both orders | plain | **escaped** | `escaped` |
| join of element text and `<noscript>`, both orders | plain | plain | `text` |
| `<a href=` | quoted | quoted | **`escaped`** (was `text`) |
| `<style>`, `<noscript><style>` | css | css | `css` |
| `<title><style>`, `<style>a<b x="`, join of `<a title="` and `<style>` | ambiguous(textElement) | unchanged | refused |
| join of `<a href=` and `<a title="`; join of text and `<a href=` | ambiguous(arms) | unchanged | refused |
| `<noscript><img src=`, `<textarea><a x=` | ambiguous(textElement) | unchanged | refused |
| `<a href=/t/` | refuse(unquotedValue) | unchanged | refused |
| `<title>x</tit`, `<xmp>`, `<script>`, `<!-- `, `MarkupContext.unknown` | refused | unchanged | refused |

`uniformVerdict` (XML and RSS) was unchanged for every row.

**2. Existing pins that move.** The whole `CumulusTemplatesTests` suite was
run against the patched copy. Exactly these fail (plus the known false
failure of `PluginExtensionsTests` in a scratch copy):

- Goldens, 20 lines in 9 `expected.swift` files, every one `buffer.text(` →
  `buffer.escaped(` and nothing else:
  `codegen-attribute-interpolation` (5), `codegen-coalesced-text` (1),
  `codegen-conditional-attribute-value` (2), `codegen-style-css` (2),
  `codegen-text-regions` (6), `layout-basic/layouts/public` (1),
  `layout-named-slot-filled` (2), `layout-named-slot-filled/layouts/page` (1),
  `layout-nested/layouts/outer` (1).
  `xml-feed`, `xml-sitemap`, `codegen-escaping-by-type` and every
  `expected.tokens`/`.ast`/`.diagnostics` are unchanged.
- `MarkupContextTests`: three rows of the `verdicts` table (`<title>`,
  `<textarea><a x="`, `<noscript><img src="`) and
  `isElementTextIsFalseWhenAnyPathDisagrees` (its `verdict == .plain`).
- `CodegenTests.swift`, tests that pin `buffer.text(` for an attribute or
  RCDATA value: "an unquoted attribute value is wrapped in the quotes it
  lacks", "a quote opened inside a block is closed inside that block", "an
  @if with no @else joins the arm the template did not write", "switch arms
  are joined, and no empty arm is invented", "each arm of a conditional
  attribute value quotes its own value", "arms that end in different tag
  names rejoin at the first attribute", "an abruptly closed comment does not
  lure a quote into a value", "an attribute on an iframe is still an ordinary
  attribute value", "the body's exit state does not leak to the caller", and
  all three arguments of "text element content with no markup before the
  interpolation is plain".
- `SourceLocationTests` "a fill of a declared Slot? type-checks": its stub
  `HTMLBuffer` has no `escaped`.

**3. Rendered HTML is unchanged.** The 9 re-blessed goldens were copied over
their `Tests/CumulusViewTests/CompiledGoldens/` mirrors and the whole
`CumulusViewTests` target was run against a patched `CumulusView`: 199 tests
pass, including every "Compiled goldens render" test, with no expectation
edited. No golden interpolates a `SafeHTML` in a text-only position.

**4. Overload resolution.** With the five overloads of step 2 added to the
real `CumulusView` (built with `-warnings-as-errors`), identical on 6.4.2 and
6.2.4:

- Compile clean, no ambiguity: `String`, `String?`, `Int`, `Int?`,
  `Substring`, `SafeCSS`, `SafeCSS?`, an app `CustomStringConvertible`
  struct, a string literal, an interpolated literal, `h.value`, `ho?.value`,
  `ho?.value ?? ""`, a ternary of Strings.
- `SafeHTML`, `SafeHTML?`, `ho ?? h`, `flag ? h : h`, `SafeHTML(trusted:)`,
  `Optional(h)`, `ho!` all report
  `posts/form.html:7:12: error: 'escaped' is unavailable: <message>` at the
  `#sourceLocation` line. The unavailable overloads win; nothing falls back
  to the generic ones (`SafeHTML` is deliberately not
  `CustomStringConvertible`).
- A type with no `description` still reports `instance method 'escaped'
  requires that 'Model' conform to 'CustomStringConvertible'`, as `text` does.

**5. The whole repo.** A `git archive` copy of this branch with the candidate
patch, the 9 re-blessed goldens and their 9 mirrors built with
`swift build --build-tests` (so `Sources/CumulusFixtures/views/**` compiles
against the real `escaped`), and `swift test --skip-build` with Mongo up
failed only the `CumulusTemplatesTests` unit pins listed in 2. Every other
target passed unedited, `CumulusFixturesTests` (the `</textarea><script>`
round trip) and `CompileFailTests` included. The generator run
(`CUMULUS_GENERATOR_BUILD=1`) was **not** run by the planner.

**6. prose-swift.** Builds and passes; see Test Strategy for the recipe and
the result.

### Readings of the ADR this plan commits to (flagged, none contradicts it)

- **The ADR's fourth text-only position is vacuous.** "An unquoted attribute
  value that has begun, where ADR 0005 allows one": no format allows one.
  `<a href=/t/{ slug }>` is `.refuse(.unquotedValue)` →
  `interpolationInsideTag` in HTML and in XML. Nothing is implemented for it
  and nothing changes.
- **"`String`, `some CustomStringConvertible` and their optionals"** means
  the three overloads `text` has: `String`, `some CustomStringConvertible`,
  and generic `Value?`. There is no separate `String?` overload today and
  none is added; `String?` resolves to the generic one (probed).
- **XML and RSS keep `buffer.text` for a compiler-quoted value.**
  `XMLBuffer` has no `escaped` and no `SafeHTML` overload at all (ADR 0022),
  so `.quoted` emits `escaped` only when `format.isHTML`. `uniformEmission`
  is not touched, so `.escaped` never arises outside HTML.
- **The `SafeHTML?` overload's message says `?.value`.** `{ post.notes.value }`
  does not compile for an optional; `{ post.notes?.value }` does (probed). The
  ADR requires the message to name `.value`, which `?.value` does.
- **An arm disagreement now refuses `SafeHTML` in what reads as element
  text.** After `@if(c) { <a title=" }` (no `@else`) one path is in element
  text and one in a quoted value. Today that is `.plain`; after, `.escaped`.
  This is the ADR's "at least one candidate path" rule and the message is
  true for the quoted path.

## Milestone

**M2** (admin and forms). The pulling Prose need is the #218 admin post form:
`app/views/components/admin/post_fields.html` puts `post.bodyHTML` (a
`SafeHTML`) in a `<textarea>`, and is safe today only because the author wrote
`.value`. It recurs in M3 (`admin/newsletters/_form`) and M5 (the rich-text
editor's hidden `value=`).

## ADR Coverage

**ADR 0038** (accepted) covers the one new app-developer-facing symbol,
`HTMLBuffer.escaped(_:)`, which is `public` only because generated code calls
it. It extends ADR 0002, 0005, 0021, 0028 decision 6 and 0036. No further
`/design-api` run is needed. No ADR file is edited by this issue.

## Files to Touch

Framework source:

- `Sources/CumulusTemplates/MarkupContext.swift` — add `Verdict.escaped` and
  `Path.Emission.escaped`; `Path.emission` returns `.escaped` for a quoted
  value and for `<title>`/`<textarea>` content; `combine` returns `.escaped`
  when every emission is plain or escaped and one is escaped; update the
  `Verdict.plain` doc, the `State.rawText` doc and the numbered rule list on
  `verdict`.
- `Sources/CumulusTemplates/TemplateCodegen.swift` — pick the method
  (`css` / `escaped` / `text`) from the verdict and the format; add `.escaped`
  to `needsQuotes`; update the type's doc comment (the paragraph ending
  "`<title>`, `<textarea>` and `<noscript>` content stays `buffer.text`") and
  `needsQuotes`'s doc.
- `Sources/CumulusView/HTMLBuffer.swift` — add `escaped(_:)`: three escaping
  overloads and two unavailable ones; update the type's doc comment.

Tests:

- `Tests/CumulusTemplatesTests/MarkupContextTests.swift` — move the four pins
  listed above; add rows for the new verdict and both-order join tests.
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — move the pins listed
  above; add the `.escaped` emission, the `<noscript>` content, and the
  XML/RSS-unchanged pins.
- `Tests/CumulusTemplatesTests/SourceLocationTests.swift` — extend the stub
  runtime; add the template-line must-fail tests and their positive controls.
- `Tests/CumulusTemplatesTests/Goldens/` — re-bless the 9 `expected.swift`
  files listed above; add one fixture directory
  `codegen-text-only-positions/` (`input.html`, `expected.tokens`,
  `expected.ast`, `expected.swift`).
- `Tests/CumulusTemplatesTests/Goldens/README.md` — add the new fixture's
  row; correct the rows and paragraphs that say `<title>`/`<textarea>`/
  attribute values are `buffer.text` (rows `codegen-escaping-by-type`,
  `codegen-text-regions`, `codegen-style-css`; the "Inside `<title>`,
  `<textarea>` and `<noscript>`" bullet). The XML paragraph ("`<style>` and
  `<xmp>` content there is `buffer.text`, as `<title>`'s is") stays true and
  is not edited.
- `Tests/CumulusViewTests/CompiledGoldens/` — refresh the 9 mirrored copies
  (`codegen-attribute-interpolation.swift`, `codegen-coalesced-text.swift`,
  `codegen-conditional-attribute-value.swift`, `codegen-style-css.swift`,
  `codegen-text-regions.swift`, `layout-basic.layouts.public.swift`,
  `layout-named-slot-filled.swift`,
  `layout-named-slot-filled.layouts.page.swift`,
  `layout-nested.layouts.outer.swift`); add
  `codegen-text-only-positions.swift`.
- `Tests/CumulusViewTests/CompiledGoldenTests.swift` — bump
  `expectedMirroredCount` 32 → 33; add one render test for the new fixture.
- `Tests/CumulusViewTests/HTMLBufferTests.swift` — unit tests for `escaped`.
- `Tests/CumulusDataTests/CompileFail/view-escaped-safehtml.swift` and
  `view-escaped-optional-safehtml.swift` (new) — real-module must-fail
  fixtures, one `// COMPILE-FAIL` line each.
- `Tests/CumulusDataTests/CompileFailTests.swift` — two tests for those
  fixtures; add ADR 0038 to the suite's doc comment.
- `Tests/CumulusCLITests/GenerateScaffoldCommandTests.swift` — line 516: the
  expected swiftc excerpt `buffer.text(memo.body as String)` /
  `buffer.text(memo.notes as String?)` becomes `buffer.escaped(…)` (the
  scaffold's textarea is now an escaped position). This test only runs under
  `CUMULUS_GENERATOR_BUILD=1`, so `bin/check` will not show it red.

Docs and ledger:

- `.claude/skills/cumulus-conventions/SKILL.md` — the template rules (around
  lines 86–90 and 186): say that a `SafeHTML` in `<title>`/`<textarea>`
  content or an attribute value is a compile error and `.value` is the fix
  (ADR 0038), replacing "write `.value`, never the `SafeHTML` itself" as a
  convention.
- `docs/issues/m2/README.md` — tick the `#274` box (line 125).

Not touched: any ADR; `Sources/cumulus/**` (generators and their templates,
including `AuthGenerator`/`AuthTemplate` and `ScaffoldEmitter`'s `as String`);
`Sources/CumulusView/XMLBuffer.swift` and `TextBuffer.swift`;
`Sources/CumulusFixtures/**` (its textareas hold `String`s and keep compiling);
`Sources/CumulusAssets/ImportmapTags.swift` (hand-written `buffer.text`);
prose-swift.

## Order of Operations

Each step leaves the tree building. `swift build --build-tests` after steps
1–3; tests go green at step 6.

1. **`MarkupContext`.**
   - `Verdict`: add `case escaped` after `plain`. Doc: "Emit the value through
     `buffer.escaped` (ADR 0038): every path is individually plain, and at
     least one is in `<title>`/`<textarea>` content or a quoted attribute
     value." Narrow `plain`'s doc to "every path is in element text or
     `<noscript>` content".
   - `Path.Emission`: add `case escaped`.
   - `Path.emission` (the HTML one): before the `rawText` guard, return
     `.escaped` when `state` is `.quotedValue`; in the closer switch, `"</title"`
     and `"</textarea"` return `.escaped`, `Path.noscriptCloser` keeps `.plain`.
     Do **not** edit `uniformEmission`: XML and RSS keep every one of these
     `.plain`.
   - `combine`: before the all-equal check, add
     `if emissions.contains(.escaped), emissions.allSatisfy({ $0 == .plain || $0 == .escaped }) { return .escaped }`,
     and add `case .escaped: return .escaped` to the switch (unreachable after
     the new rule, but the switch must stay exhaustive).
   - Leave rule 5 (`css`) alone. Its `othersAreText` test looks at `state`,
     not at the emission, so an escaped path beside a css path is still
     `ambiguous(.textElement)` (probed).
   - Renumber the rule list on `verdict`: new rule 6 "every path wants plain
     or escaped, and one wants escaped → escaped".
2. **`HTMLBuffer.escaped`.** Add, after the `text` overloads:
   - `public mutating func escaped(_ value: String)` → `appendEscaped(value)`;
   - `public mutating func escaped(_ value: some CustomStringConvertible)` →
     `appendEscaped(value.description)`;
   - `public mutating func escaped<Value: CustomStringConvertible>(_ value: Value?)`
     → nothing for `nil`, else as above;
   - `@available(*, unavailable, message: …) public mutating func escaped(_ value: SafeHTML) {}`
     with the ADR's message, verbatim:
     ``SafeHTML is written raw, which could end this <textarea>, <title> or attribute value — write `.value` to show the markup as text``;
   - the same for `SafeHTML?`, with `` `?.value` `` in place of `` `.value` ``.

   Doc comments: say `escaped` is `public` only because generated code in the
   app module calls it (as `css` says), name ADR 0038, and give the Rails
   analogue from the ADR (tag helpers escape an `html_safe` attribute value;
   `text_area` does not, which is the breakout this closes). Update the
   type-level comment's sentence about what generated code calls.
3. **`TemplateCodegen`.** Replace
   `let method = verdict == .css ? "css" : "text"` with a three-way choice:
   `css` for `.css`; `escaped` for `.escaped`, and for `.quoted` when
   `format.isHTML`; otherwise `text`. Add `.escaped` to the
   `case .plain, .css:` arm of `needsQuotes`. `verdict` is `nil` for `.txt`,
   which stays `text`. Update the doc comments named in Files to Touch.
4. **Unit pins.** Move the `MarkupContextTests` and `CodegenTests` pins listed
   in Understanding, and add the new ones from Test Strategy.
5. **`SourceLocationTests` stub.** Add to `stubRuntime`: a `SafeHTML` struct
   (`public let value: String`, `init(trusted:)`), `text(_ value: SafeHTML)`,
   `escaped(_ value: String)`, and the two unavailable `escaped` overloads
   with the same messages as step 2 (the stub duplicates `css`'s messages the
   same way). Then add the tests from Test Strategy.
6. **Goldens.** Add `codegen-text-only-positions/input.html` (below), then
   `CUMULUS_UPDATE_GOLDENS=1 swift test --filter CumulusTemplatesTests` and
   read the diff hunk by hunk (`/golden`): the only change to an existing file
   must be `buffer.text(` → `buffer.escaped(` on the 20 lines listed. Any
   other hunk, or any changed `.tokens`/`.ast`/`.diagnostics`, is a bug in
   steps 1–3, not something to bless.

   The new fixture's input, one line per context:

   ```html
   <!-- props: post: Post — ADR 0038: escaped in text-only positions, text in element text and noscript -->
   @template(post: Post)
   <title>{ post.title }</title>
   <textarea name="body">
   { post.body.value }</textarea>
   <input type="hidden" name="body" value={ post.body.value }>
   <p title="{ post.title }">{ post.title }</p>
   <div class="body">{ post.body }</div>
   <noscript>{ post.body }</noscript>
   ```

   `Post` is the model in `CompiledGoldens/Models.swift` (`body: SafeHTML`).
   Probed emission, in order: `escaped(post.title)`,
   `escaped(post.body.value)`, `escaped(post.body.value)`,
   `escaped(post.title)`, `text(post.title)`, `text(post.body)`,
   `text(post.body)`; no codegen error, and the output typechecks
   warning-free beside the other mirrors against the patched `CumulusView`.
7. **Compiled goldens.** Copy each re-blessed `expected.swift` over its
   mirror, add `codegen-text-only-positions.swift`, bump
   `expectedMirroredCount` to 33, add the render test.
8. **Compile-fail fixtures** and their two `CompileFailTests` cases.
9. **`GenerateScaffoldCommandTests` line 516**, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.
10. **Docs:** `Goldens/README.md`, `SKILL.md`.
11. **prose-swift build** (Test Strategy), recorded in the PR body.
12. **Gate:** `swift format --in-place --recursive Sources Tests Plugins`, then
    `bin/check`. Tick `#274` in `docs/issues/m2/README.md` in the same PR.

## Test Strategy

Swift Testing throughout. No Mongo is involved.

**`MarkupContextTests` (suite in `MarkupContextTests.swift`)**
- `verdicts` table: change `<title>`, `<textarea><a x="` and
  `<noscript><img src="` to `.escaped`; add rows `<textarea>` → `.escaped`,
  `<a title="` → `.escaped`, `<a title='` → `.escaped`, `<svg><title>` →
  `.escaped`, `<noscript><title>` → `.escaped`, `<noscript>` → `.plain`,
  `<p>` → `.plain`, `<title>x</title>` → `.plain`.
- `isElementTextIsFalseWhenAnyPathDisagrees`: `verdict == .escaped`.
- New, both arm orders each (`a.union(b)` and `b.union(a)`): text ∪
  `<a title="` → `.escaped`; text ∪ `<title>` → `.escaped`; text ∪
  `<noscript>` → `.plain`; `<a href=` ∪ `<a title="` → `.ambiguous(.arms)`;
  `<a title="` ∪ `<style>` → `.ambiguous(.textElement)`.
- New: `uniformVerdict` is `.plain` for `<title>`, `<textarea>` and
  `<a title="` (XML is untouched).

**`CodegenTests.swift`**
- Move the listed pins from `buffer.text(` to `buffer.escaped(`.
- Split "text element content with no markup before the interpolation is
  plain": `<title>`, `<textarea>` and `<noscript><img src="…">` emit
  `buffer.escaped(x)`; add `<noscript>`/`</noscript>` emitting
  `buffer.text(x)`.
- New: one HTML template with all contexts emits `escaped` for the quoted,
  compiler-quoted, `<title>` and `<textarea>` values and `text` for element
  text and `<noscript>` content.
- New, in `CodegenFormatTests`: the same markup as `.rss` and `.xml` emits
  only `buffer.text` (probed: `<a href={ x } title="{ y }"><title>{ z }</title></a>`
  gives three `buffer.text`), and `.txt` likewise.

**Mutant check (run once, report in the PR body, do not commit).** Each of
these must turn at least one test above red, filtered to
`CumulusTemplatesTests`: (a) `.quotedValue` returns `.plain` again; (b)
`"</textarea"` returns `.plain`; (c) `Path.noscriptCloser` returns `.escaped`;
(d) the new `combine` rule removed (text ∪ quoted becomes ambiguous); (e)
`.quoted` emits `text` in HTML; (f) `.quoted` emits `escaped` in RSS.

**Goldens (`/golden`)**
- 9 existing `expected.swift` files change, 20 lines, method name only. This
  is not a regression: ADR 0038 § Consequences says exactly these move, and
  the compiled mirrors render byte-identical HTML (probed; the existing
  "Compiled goldens render" expectations are not edited).
- New `codegen-text-only-positions` covers the issue's five contexts
  (textarea, title, quoted attribute, compiler-quoted attribute, element
  text) plus `<noscript>`.
- `codegen-escaping-by-type` must not change: it is the "element text stays
  raw" golden.

**`CompiledGoldenTests`**
- Parity runs for 33 copies.
- New render test: `CodegenTextOnlyPositions(post:)` with
  `body = SafeHTML(trusted: #"<p>a</p></textarea><input name="evil" value="1">"#)`
  and a title containing `</title>` and `"`. Expect the textarea and the
  `value="…"` to hold the body fully escaped (`&lt;/textarea&gt;`,
  `&quot;`), the `<div class="body">` and `<noscript>` to hold it raw, and no
  unescaped `</title>` inside the title.

**`HTMLBufferTests`**
- `escaped` writes exactly what `text` writes for a `String`, an `Int`, a
  `String?` (value and `nil`), and a `SafeCSS` (escaped, not raw).

**Must-fail compile proof, real module — `CompileFailTests`.** Reuse the
ADR 0021 pattern (`view-css-safehtml.swift` and `expectCompileFailure`):
- `view-escaped-safehtml.swift`: a `Template` whose `render` calls
  `buffer.escaped(html)  // COMPILE-FAIL` and, as accepted spellings,
  `buffer.escaped(html.value)`, `buffer.escaped(title)` (`String`),
  `buffer.escaped(subtitle)` (`String?`), `buffer.escaped(count)` (`Int`),
  `buffer.escaped(css)` (`SafeCSS`), `buffer.text(html)`. Test names
  `["'escaped' is unavailable", "SafeHTML is written raw", "`.value`"]`.
- `view-escaped-optional-safehtml.swift`: the same with `html: SafeHTML?`,
  accepted spelling `buffer.escaped(html?.value)`. Test names
  `["'escaped' is unavailable", "SafeHTML is written raw", "`?.value`"]`.
- The harness's built-in positive control (the fixture minus its marked line
  typechecks warning-free) proves the accepted spellings resolve without
  ambiguity. Both fixtures sit under the `CompileFail` directory, which
  `Package.swift` already excludes.

**Must-fail compile proof, template line — `SourceLocationTests`.** Reuse
`expectTypeError(in:reportedAt:naming:)`, as
`aStringInsideStyleIsUnavailableAtTheTemplateLine` does. Line only, never the
column:
- `@template(body: SafeHTML)\n<p>x</p>\n<textarea name="b">{ body }</textarea>`
  → `reportedAt: "posts/show.html:3:"`, `naming: "'escaped' is unavailable"`.
- The same for `<title>{ body }</title>`, `<input value={ body }>` and
  `<p title="{ body }">`.
- One with `body: SafeHTML?`.
- One asserting the message text: stderr contains `` write `.value` ``.
- Positive controls (status 0, no `warning:`): `{ body.value }` in the
  textarea; `<div>{ body }</div>`; `<noscript>{ body }</noscript>`.

**Fixtures app.** `swift build --build-tests` compiles
`Sources/CumulusFixtures/views/**` through the real plugin against the real
`escaped`; `ReminderFormRoundTripTests` (a `details` of
`</textarea><script>`) must stay green unedited.

**Generators.** `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
(not part of `bin/check`). It rebuilds `cumulus new`, `g auth` and
`g scaffold` output against the new compiler. Their templates put only
`String`s and `RoutePath`s in attribute values and `<title>` (checked by
reading `AppTemplate/app/views` and `AuthTemplate/app/views`), so the one
expected edit is the swiftc excerpt at `GenerateScaffoldCommandTests` line
516. ADR 0036's two coercion messages on that test must still appear.

**prose-swift.** `~/Projects/full-stack-vapor/prose-swift/Package.swift` depends
on cumulus by path: `.package(name: "cumulus", path: "../cumulus")`, i.e. the
**main checkout**, which sits on `master` (and was 21 commits behind
`origin/master` on 2026-12-08), not on this branch. Do not edit prose-swift's
manifest and do not switch the main checkout. Instead build a throwaway pair
of sibling directories so `../cumulus` resolves to this branch:

```sh
T=$(mktemp -d)
mkdir "$T/cumulus" "$T/prose-swift"
git -C <this worktree> archive "$(git -C <this worktree> write-tree)" | tar -x -C "$T/cumulus"   # or HEAD once committed
git -C ~/Projects/full-stack-vapor/prose-swift archive HEAD | tar -x -C "$T/prose-swift"
(cd "$T/prose-swift" && swift build --build-tests)
(cd "$T/prose-swift" && swift test --filter AdminPostsFormTests)   # needs Mongo; skips cleanly without it
```

`swift build --build-tests` succeeding is the proof that no prose-swift
template has a `SafeHTML` in a text-only position. The #218 test named by the
issue is `AdminPostsFormTests.textareaBreakoutStaysInTheBox` ("a body
containing </textarea> stays in its box",
`prose-swift/Tests/AppTests/AdminPostsFormTests.swift:98`); run it and
`AdminPostsViewTests` and state the result (pass, or skipped for want of
Mongo) in the PR body.

Planner's run of exactly this recipe against the candidate patch (2026-12-08,
prose-swift `3bed45b`, Mongo up): `swift build --build-tests` succeeded; the
plugin emitted 166 `buffer.escaped(` calls across 33 generated files, all of
which compiled; `AdminPostsFormTests` and `AdminPostsViewTests` passed (13
tests) unedited. As a negative control, changing line 15 of the scratch copy's
`app/views/components/admin/post_fields.html` to `{ post.bodyHTML }` failed
the build with
``components.admin.post_fields.html:15:16: error: 'escaped' is unavailable: SafeHTML is written raw, which could end this <textarea>, <title> or attribute value — write `.value` to show the markup as text``.
Repeat the negative control once and quote its error line in the PR body; it
is the end-to-end proof through the real build plugin.

**Linux.** CI is off. The probe above already ran the overload matrix on
6.2.4; before the PR, build and run `CumulusTemplatesTests`,
`CumulusViewTests` and the `CompileFailTests` suite in a `swift:6.2-noble`
container on its native filesystem (pipe `git archive` in; do not mount the
worktree as the build directory).

**Gate.** `bin/check` green, result stated in the PR body, plus the generator
run and the prose-swift build.

## Non-Goals

- Do not escape `SafeHTML` in text-only positions. The ADR rejects it.
- Do not add a `CodegenError`; the compiler does not know Swift types.
- Do not add `escaped` to `XMLBuffer` or `TextBuffer`, and do not change
  `uniformEmission`/`uniformVerdict`.
- Do not change `<noscript>` content, `<style>` content, component props,
  slots or `@children`.
- Do not make an unquoted value that has begun legal. It stays
  `interpolationInsideTag`.
- Do not remove or change the scaffold's `as String` casts (ADR 0036 stays),
  and do not touch `AuthGenerator`, `AuthTemplate`, `ScaffoldEmitter` or any
  generator golden.
- Do not rename `text`, deprecate `text(_: SafeHTML)`, or route
  `ImportmapTags`' hand-written `buffer.text` through `escaped`.
- Do not add unavailable overloads for other types (`[SafeHTML]`, `Slot`).
  `[SafeHTML]` compiles and is escaped via `Array.description`, exactly as
  with `text` today.
- Do not edit any ADR, including ADR 0028 decision 6 and ADR 0021's examples
  that show `buffer.text` for a `style="…"` value. ADR 0038 supersedes them
  by extension; say so in the PR body if a reviewer asks.
- Do not edit prose-swift. Its `.value` in `post_fields.html` is already the
  required spelling.
- Do not rewrite existing "Compiled goldens render" expectations. If one
  needs editing, the change is wrong.

## Risks

- **A hidden pin.** `GenerateScaffoldCommandTests` line 516 only runs under
  `CUMULUS_GENERATOR_BUILD=1`; skipping that run leaves a red test on
  `master` that `bin/check` never shows.
- **`{ nil }` in a text-only position** now reports the `SafeHTML?` message
  (probed: the literal picks the concrete optional overload). It is a
  nonsense template; `buffer.text(nil)` is no better today. Accept; do not
  add an overload for it.
- **Arm disagreement** (see Understanding): a `SafeHTML` that reads as
  element text after an unbalanced `@if` is now refused. No template in this
  repo or in prose-swift has that shape (the builds prove it).
- **Apps outside this repo** with a `SafeHTML` in an attribute value or
  `<title>` stop compiling, by design. The message names the fix.
- **Stub drift.** `SourceLocationTests`' stub duplicates the messages; the
  `CompileFailTests` fixtures are what pin the real module's wording.
- **swift-format** may reflow the long `@available` message; follow `css`'s
  existing layout (attribute arguments on their own lines).

## Complexity Assessment

**medium** — about fifteen lines of compiler and runtime change that were
fully probed, but roughly forty moved or new pins across four test targets,
ten golden pairs, two must-fail harnesses, a generator run and a cross-repo
build.

## Review follow-up (approved 2026-12-08)

The PR #276 review found no blocking issues. The user approved fixing its two Should Fix items:

1. Scope the `HTMLBuffer.text(_: SafeHTML)` doc comment to element text and `<noscript>`, and point at `css` (ADR 0021) and `escaped` (ADR 0038).
2. Commit the issue-planner and issue-reviewer agent memory written during #253/#274. While doing so, correct the planner note that claimed `Draft` and view errors always print together.

The review's nits are left as they are.
