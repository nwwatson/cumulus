# Issue #173: Implement ADR 0012: .xml/.rss/.txt templates, XMLTemplate/TextTemplate, RenderedXML/RenderedText

## Understanding

Build what ADR 0012 (accepted 2026-09-24, PR #130) decided and never got:
the template compiler reads three more extensions under `views/` — `.xml`
and `.rss` compile to an `XMLTemplate`, `.txt` to a `TextTemplate` — the
view runtime gains the two buffers and protocols, the controller bridge
gains `RenderedXML`/`RenderedText` with their fixed `Content-Type`s, the
plugin discovers the new extensions, and the fixture app, goldens and the
conventions skill pin all of it. #118 was closed by accepting the ADR; the
ledger's `18-render-non-html` row (sized high) is this issue. #126 (the
Prose feed/sitemap/robots port) is blocked on it and its plan
(`docs/plans/issue-126.md`) is already written against ADR 0012's surface.

Verified on this branch (`automated/issue-126-8ba15c`, 0/0 against
`origin/master` at `679720c`, fetched 2026-11-06):

- `grep -rn "XMLBuffer\|XMLTemplate\|TextTemplate\|RenderedXML\|RenderedText\|mediaType" Sources Plugins Tests`
  returns nothing. `Plugins/CumulusTemplatePlugin/Plugin.swift:33` compiles
  only `sourceFiles(withSuffix: ".html")`; `Sources/CumulusCore/Rendered.swift:31`
  is the only `contentType` (`.html`); `TemplateTypeName.derive`
  (`TemplateTypeName.swift:69`) and the plugin's copy (`Plugin.swift:107`)
  strip only `.html`, so today `feeds/index.rss` would name `FeedsIndexRss`.
- The existing compiler already does most of what the ADR's "lexer, per
  format" paragraph promises for XML. Probed with the built
  `cumulus-template-compiler` on the ADR's feed shape (`<?xml …?>` prolog,
  `<rss … xmlns:atom=…>`, `<atom:link …/>`, `<content:encoded>{ post.body.value }</content:encoded>`,
  `@for`, `@if let`): compiles clean. `{ }` inside `<?xml …?>` is refused
  today as `CodegenError.interpolationInComment` — `MarkupContext` sends
  `<?` to its `bogusComment` state (`MarkupContext.swift:445`) — but the
  message names "a comment, a <!DOCTYPE>, a <![CDATA[ section or the <!
  that opens one" and not `<?…?>`, so the pinned diagnostic the ADR asks
  for needs one wording amendment (step B6). A capitalised tag (`<Style>`)
  lexes as a component call, which is what the ADR's "components are
  HTML-only" refusal must catch in codegen.
- What is genuinely missing on the compiler side is: the format, the
  text-mode lexer, the two whitespace rules, the HTML-only refusals, the
  conformance/buffer spelling in codegen, extension stripping, and the
  golden harness's hard-coded `input.html` (`GoldenFixture.swift:54,70,133`;
  `GoldenStage.swift:60`), which cannot discover a `.rss`/`.xml`/`.txt`
  primary at all.
- Today's codegen emits the newline that ends the `@template(…)` line as
  the first byte of every render (`template-header/expected.swift`:
  `buffer.raw("\n\n<main …")`; the probe's feed starts `"\n<?xml"`). That
  is ADR 0012 whitespace rule 1's reason. The lexer emits a `" "` text
  token between `}` and `@else` (`directive-if-else/expected.tokens:9`),
  which rule 2's implementation must treat as part of the directive line.

**Interpretation of the ADR text the issue flags as predating later
decisions — both resolved here, not re-opened:**

1. **Output file names are ADR 0020's, not ADR 0012's.** ADR 0012 says
   "generated file names keep the extension (`feeds/index.rss.swift`)";
   ADR 0020 (2026-11-04, extends 0007) names the file for the type:
   `Generated/<TemplateTypeName.qualified>.swift`, and #170 made the
   plugin refuse any two views whose file names are equal ignoring case.
   With extension stripping, `feeds/index.html` and `feeds/index.rss` both
   derive `FeedsIndex`, so they hit the *same* `claimed[key]` check
   (`Plugin.swift:51–59`) that #170 added — the stem-collision diagnostic
   ADR 0012 asks for is that check, once `fileName(forViewPath:)` strips
   any template extension. No second check and no extension-suffixed file
   name: the plan rewords the one diagnostic so it is true for both shapes
   (two views naming one type, and two views naming case-variant types)
   and names both files and the shared type. ADR 0020's injectivity claim
   ("two views collide on file name iff their type names are equal
   ignoring case") stays true because the type name is what both derive.
   ADR 0012 is not edited (docs/adr/README.md: records are never edited);
   the PR body for the plugin PR records that 0020 supersedes 0012's
   file-name sentence and that this plan is where the reconciliation was
   made.
2. **Fixtures stay Prose-agnostic.** ADR 0012's "CumulusFixtures gains
   Prose-shaped feed, sitemap and robots templates" conflicts with
   `Sources/CumulusFixtures/README.md:70` ("Keep it Prose-agnostic"). The
   fixture gains three generic documents over its own `Note` model
   (`views/feeds/notes.rss`, `views/sitemaps/notes.xml`,
   `views/robots/index.txt` — stems chosen so none collides with
   `notes/index.html`), byte-pinned in `FixtureTemplateTests`. The Prose
   byte pins live in prose-swift under #126 (its plan's Test Strategy
   already says so).

Everything app-developer-facing is spelled by ADR 0012 "The surface";
nothing new is designed here. The ADR's whitespace rules, refusals and
content types are implemented as written.

## Milestone

**M1 — Public Prose, read-only** (PRD §5 line 185: "feeds/sitemap/robots").
Pulling need: `prose-rails/app/controllers/{feeds,sitemaps,robots}_controller.rb`
with `feeds/index.xml.builder`, `sitemaps/index.xml.builder`,
`robots/index.text.erb` — #126 cannot render any of them (its plan's STOP
section) without this. Ledger: `docs/issues/m1/README.md:139`
`- [ ] #173 — Implement ADR 0012 …` (the box already exists on this
branch; tick it in the last PR, never add a second box). The
`18-render-non-html` row at line 57 is the sizing, not a box.

## ADR Coverage

- **ADR 0012** (accepted) covers every new app-facing name: `XMLMediaType`,
  `XMLTemplate` (`static var mediaType`, `render(into: inout XMLBuffer, context:)`),
  `TextTemplate`, `XMLBuffer`/`TextBuffer` (`raw(StaticString)`,
  `text(String | some CustomStringConvertible | Optional)`, no `SafeHTML`
  overload), `renderedXML()`/`renderedText()`, `RenderedXML`/`RenderedText`,
  the two `render` overloads, the three `Content-Type`s with `charset=utf-8`,
  the whitespace rules, the HTML-only refusals, type names minus any
  template extension, plugin discovery (non-`.html` outside `views/` is
  ignored), "no `as:`", "no `SafeXML`".
- **ADR 0020** governs generated file names (reconciliation 1).
- **ADR 0007** type names; **ADR 0006** the `Rendered` contract the new
  types copy; **ADR 0005** why `{ }` is refused inside `<?…?>` (bogus
  comment); **ADR 0002** the language; **ADR 0011** `RenderContext`
  (unchanged, still built by `app.assets.renderContext(for:)`).
- The one wording-only diagnostic change (naming `<?…?>` in
  `interpolationInComment`) is a message, not API. **No `/design-api`
  needed.**

## Files to Touch

Grouped by the PR that carries them (see Order of Operations for the split).

**PR A — runtime (CumulusView + CumulusCore)**

- `Sources/CumulusView/HTMLBuffer.swift` — widen the `String` overload of
  `appendEscaped(_:into:)` from `private static` to `package static` (the
  one shared escaper; doc comment says `XMLBuffer` is its second caller);
  `defaultCapacity` stays internal (same module). No behaviour change.
- `Sources/CumulusView/XMLBuffer.swift` (new) — `public enum XMLMediaType: Sendable { case xml, rss }`;
  `public struct XMLBuffer: Sendable` with `[UInt8]` storage reserved at
  `HTMLBuffer.defaultCapacity`, `content`, `package withUnsafeBytes`,
  `raw(StaticString)`, `text(String)`, `text(some CustomStringConvertible)`,
  `text<V: CustomStringConvertible>(V?)` — escaping via
  `HTMLBuffer.appendEscaped`; doc comment carries `SafeHTML`'s must-not-gain
  list (no `SafeHTML` overload, no `SafeXML`, no `raw(String)`) per ADR 0012.
- `Sources/CumulusView/TextBuffer.swift` (new) — same members; `text`
  appends verbatim (`utf8` bytes, `description` for the generic overload);
  doc comment: "a `text/plain` body is not parsed as markup".
- `Sources/CumulusView/XMLTemplate.swift` (new) — `public protocol XMLTemplate: Sendable`
  (`static var mediaType: XMLMediaType { get }`, `render(into:context:)`)
  + `renderedXML(context: RenderContext = RenderContext()) -> String`.
- `Sources/CumulusView/TextTemplate.swift` (new) — `public protocol TextTemplate: Sendable`
  + `renderedText(context:)`.
- `Sources/CumulusCore/RenderedXML.swift` (new) — `public struct RenderedXML<Document: XMLTemplate>: AsyncResponseEncodable, Sendable`
  mirroring `Rendered` byte-for-byte in shape (`.buffer` body from
  `withUnsafeBytes`, context from `app.assets.renderContext(for:)`, status);
  `contentType` = `.xml` (Vapor: `application/xml; charset=utf-8`,
  `HTTPMediaType.swift:253`) for `.xml`, and
  `HTTPMediaType(type: "application", subType: "rss+xml", parameters: ["charset": "utf-8"])`
  for `.rss` (Vapor has no `.rss`). `extension Controller { render<Document: XMLTemplate>(_:status:) -> RenderedXML<Document> }`.
- `Sources/CumulusCore/RenderedText.swift` (new) — the same for
  `TextTemplate`, `contentType = .plainText` (`text/plain; charset=utf-8`,
  `HTTPMediaType.swift:225`) + the `render` overload.
- `Tests/CumulusViewTests/XMLBufferTests.swift`, `TextBufferTests.swift`,
  `XMLTemplateTests.swift` (new) — Test Strategy.
- `Tests/CumulusCoreTests/RenderedXMLTests.swift`, `RenderedTextTests.swift`
  (new) — the three `Content-Type` pins and the `Rendered` parity cases.
- `Tests/CumulusDataTests/CompileFail/view-safehtml-into-xml-buffer.swift`
  (new fixture) + one case in `CompileFailTests` — `XMLBuffer.text(SafeHTML)`
  does not compile (the `SafeHTML` rule as a build failure; the
  `CompileFail` idiom already typechecks against every built module in
  `.build/debug`, and `routes-*` is the precedent for a non-CumulusData
  fixture living there).

**PR B — compiler (CumulusTemplates + harness + goldens + corpus)**

- `Sources/CumulusTemplates/TemplateFormat.swift` (new) —
  `public enum TemplateFormat: String, Sendable, CaseIterable { case html, xml, rss, txt }`;
  `init(viewPath:)` reads the last extension, `.html` for `.html` and for
  any other/no extension (the plugin only ever passes the four; existing
  tests pass arbitrary `.html` paths); `static let extensions`
  (`[".html", ".xml", ".rss", ".txt"]`, one source for `derive` and the
  tool's usage string); `var isHTML`; `var trimsDirectiveLines` (`!isHTML`);
  `var scansMarkup` (`!= .txt`); `var mediaType: XMLMediaType?`.
- `Sources/CumulusTemplates/Lexer.swift` — `Lexer(source:format: = .html)`;
  `TemplateScanner` takes the format: `isComponentTag` is `false` when
  `!format.scansMarkup` (text mode: `<` and a capitalised word are text;
  `@`-directives, `{ }` and `\{ \}` escapes unchanged); after `scan()`,
  `LineTrimmer.apply` runs when `format.trimsDirectiveLines`.
- `Sources/CumulusTemplates/LineTrimmer.swift` (new) — the two whitespace
  rules as one pass over `[Token]` (spec below in step B2).
- `Sources/CumulusTemplates/TemplateTypeName.swift` — `derive` drops any of
  `TemplateFormat.extensions` (longest match on the suffix, exactly one);
  doc comment: "the view path minus its template extension" (ADR 0012
  extends 0007).
- `Sources/CumulusTemplates/CodegenError.swift` — new cases
  `htmlOnlyConstruct(construct: HTMLOnlyConstruct, format: TemplateFormat, position:)`
  with `public enum HTMLOnlyConstruct: Equatable, Sendable { case component(name:), layout, children, slot(name:), fill(name:), slotProp(label:) }`,
  and `htmlOnlyDirectory(path: String, format: TemplateFormat)` (no
  position, like `unnameablePath`); `interpolationInComment`'s message gains
  "a <?…?> instruction" (see B6); `position`, `message` updated.
- `Sources/CumulusTemplates/TemplateCodegen.swift` — `init(ast:typeName:sourceFile:format: = .html)`;
  the struct line and `render` signature per format
  (`XMLTemplate` + `static let mediaType: XMLMediaType = .rss|.xml` +
  `inout XMLBuffer`; `TextTemplate` + `inout TextBuffer`); in non-HTML
  formats every `.component`, `.layout`, `.children`, `.slot`, `.fill` node
  and every `Slot`/`Slot?` header prop is recorded as `htmlOnlyConstruct`
  and emits nothing (the walk continues, like every collected refusal); in
  `.txt` the `MarkupContext` is never scanned or consulted (every
  interpolation emits `buffer.text(expr)`; `needsQuotes` skipped); `.xml`
  and `.rss` keep the scanner unchanged (ADR 0012). Header doc comment
  gains a "Formats" paragraph.
- `Sources/CumulusTemplates/TemplateCompiler.swift` — derives
  `TemplateFormat(viewPath: path)`, passes it to `Lexer` and `TemplateCodegen`;
  before codegen, a non-HTML path whose first segment is exactly
  `components/` or `layouts/` returns `htmlOnlyDirectory` and no Swift
  (beside `unnameablePath`'s early return); doc comment updated.
- `Sources/cumulus-template-compiler/TemplateCompilerTool.swift` — usage
  string and doc comment say `<input.html|.xml|.rss|.txt>`; no logic change
  (format comes from the view path).
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenFixture.swift` — the
  primary is the unique `input.<ext>` for `ext` in the four (two or more is
  a harness failure reported like a stale PENDING); `inputFileName` and
  `viewPath` carry the real extension (`"<name>.<ext>"`); companions stay
  `.html` only (non-HTML companions are refused by the compiler anyway).
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenStage.swift` —
  `path(of:)` returns `"<name>.<ext>"`; `produce(.tokens/.ast)` lexes with
  `TemplateFormat(viewPath: fixture.viewPath)` so the token/AST stages
  describe what the driver saw (trimmed, text-mode).
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/text-primary/` (new
  self-test fixture: `input.txt` + hand-written `expected.tokens`,
  `expected.ast`, `expected.swift`) + a row in its `README.md` + one case
  in `GoldenHarnessTests` — discovery of a non-`.html` primary and the
  `text-primary.txt` pragma/diagnostic name.
- `Tests/CumulusTemplatesTests/Goldens/{xml-feed,xml-sitemap,text-trim,diagnostic-xml-interpolation-in-prolog,diagnostic-xml-html-only-features,diagnostic-text-html-only-features}/`
  (new) + `Goldens/README.md` rows and its "file is the fixture's name with
  `.html` appended" sentence generalised.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-in-comment/expected.diagnostics`
  — message text refresh only (B6).
- `Tests/CumulusTemplatesTests/{LexerTests,CodegenTests,TemplateCompilerTests}.swift`
  — new suites/cases (Test Strategy); `CodegenTests`' "Template type names"
  suite gains the extension cases.
- `Tests/CumulusViewTests/CompiledGoldens/{xml-feed,xml-sitemap,text-trim}.swift`
  (verbatim copies) + `CompiledGoldenTests.swift` (`expectedMirroredCount`
  28 → 31, three render cases) + `Models.swift` unchanged if the goldens
  use `Post`/`Tag` (they should).

**PR C — plugin, fixtures, skill, ledger**

- `Plugins/CumulusTemplatePlugin/Plugin.swift` — discover
  `sourceFiles(withSuffix:)` for all four extensions (sorted once);
  `viewPath(of:under:)` nil → error only for `.html`, silent `continue` for
  the other three (ADR 0012 "Plugin discovery"); `fileName(forViewPath:)`
  strips any of the four; the collision diagnostic reworded (step C1);
  header doc comment lists the extensions and the stem rule.
- `Sources/CumulusFixtures/views/feeds/notes.rss`,
  `views/sitemaps/notes.xml`, `views/robots/index.txt` (new) — generic
  documents over `[Note]`/`Bool`/`String` props.
- `Sources/CumulusFixtures/README.md` — inventory: "Three non-HTML
  templates — … compiled to `FeedsNotes` (`XMLTemplate`, `.rss`),
  `SitemapsNotes` (`XMLTemplate`, `.xml`), `RobotsIndex` (`TextTemplate`);
  they exist to integration-test ADR 0012 through the real plugin (#173);
  nothing routes to them."
- `Tests/CumulusFixturesTests/FixtureTemplateTests.swift` — byte pins.
- `.claude/skills/cumulus-conventions/SKILL.md` — a "Non-HTML templates
  (ADR 0012)" subsection under "Template language"; "How templates get
  compiled" (four extensions, non-`.html` outside `views/` ignored, stem
  collision); "Controllers and routing" (`render` → `RenderedXML`/`RenderedText`
  and the three content types).
- `docs/issues/m1/README.md` — tick line 139.
- `.claude/agent-memory/issue-planner/*` — the planner memory written in
  this session (already modified on this branch by the #126 plan; commit
  by explicit path in whichever PR goes first, as the #126 plan's step 12
  says).

Not touched: `Sources/CumulusView/{Template,SafeHTML,RenderContext,Slot,Layouts}.swift`,
`Sources/CumulusCore/Rendered.swift`, `Parser.swift`, `MarkupContext.swift`,
`PragmaFileName.swift`, `Package.swift`, every existing `expected.swift`.

## Order of Operations

Three PRs under this one issue, merged **A → B → C**. A and B can be
developed in parallel branches, but B's compiled-corpus step (B9) needs A on
`master` (the corpus links `CumulusView`), and C needs both (the fixture
target compiles through the plugin against the real runtime). Each PR is
`bin/check`-clean on its own; only C ticks the ledger. One PR would be a
2,000-line review across four targets; the seams are clean, so split.

Step 0 (each PR): `git fetch origin && git rev-list --left-right --count HEAD...origin/master`;
rebase onto `origin/master`. Build once.

**PR A — `issue-173-runtime`**

- A1. `HTMLBuffer.appendEscaped(_:into:)` (String overload) → `package static`.
  Build; `HTMLBufferTests` unchanged and green.
- A2. `XMLMediaType` + `XMLBuffer`. `XMLBufferTests`: escaping identical to
  `HTMLBuffer.escape` for `& < > " '`, optional `nil` renders nothing,
  `raw(StaticString)` verbatim, `content` == bytes, bridged non-ASCII
  string (the `HTMLBuffer bridged strings` case) — reuse the HTML suite's
  shapes.
- A3. `TextBuffer`. `TextBufferTests`: `text("a & b <c>")` is verbatim,
  `text(3)`, `text(nil as Int?)` nothing.
- A4. `XMLTemplate`/`TextTemplate` + `renderedXML`/`renderedText`.
  `XMLTemplateTests` (mirror `TemplateTests`): probe structs, context
  argument accepted, values cross a concurrency boundary.
- A5. CompileFail fixture: a `struct P: XMLTemplate` whose `render` calls
  `buffer.text(SafeHTML(trusted: "<b>"))`; negative must fail on a
  "no exact matches in call to instance method 'text'"-class error
  (pin the substring after running it on 6.4; the `CompileFailTests`
  positive control is mandatory — the same file with `.value` appended).
- A6. `RenderedXML`/`RenderedText` + overloads. `RenderedXMLTests`/
  `RenderedTextTests` as in Test Strategy. `bin/check`. PR body: "no app
  code can reach these until PR B; surface = ADR 0012 verbatim".

**PR B — `issue-173-compiler`** (golden-first, `/golden`)

- B1. `TemplateFormat` + `TemplateTypeName.derive` extension stripping +
  the plugin-independent unit cases ("Template type names":
  `feeds/index.rss` → `FeedsIndex`, `robots/index.txt` → `RobotsIndex`,
  `sitemaps/index.xml` → `SitemapsIndex`, `posts/show.html` unchanged,
  `a/b.rss.html`?: only the last extension is dropped → `ABRss`; a
  `.xml` under `layouts/` still derives `Layouts.X` — the directory
  refusal is the compiler's, not `derive`'s). No golden moves (no golden
  path carries the new extensions). Build + `swift test --filter CumulusTemplatesTests`.
- B2. `LineTrimmer` + `Lexer(source:format:)` text mode. **Spec** (the
  implementer pins each line of this in `LexerTests`, suite "Lexer formats"):
  - A *directive group* is a maximal run of tokens each of which is
    `.templateHeader`, `.directive`, `.blockOpen`, `.blockClose`, or a
    `.text` made only of spaces/tabs that sits between two such tokens
    (the `" "` in `} @else {`). `.interpolation`, `.children`, `.slot`,
    `.fill`, `.layout` and component tokens are *not* directive syntax
    (an interpolation is output; the others are refused later and must
    keep their positions and surrounding text for the diagnostic).
  - The group is *alone on its line(s)* iff the text token before it is
    absent (file start) or ends with `\n` followed only by spaces/tabs,
    **and** the text token after it is absent (file end) or begins with
    spaces/tabs followed by `\n` (or `\r\n`), or is only spaces/tabs to
    the end of file.
  - When alone: the preceding text loses its trailing spaces/tabs after
    its last `\n` (an all-spaces preceding text becomes empty and is
    dropped); the following text loses its leading spaces/tabs and *one*
    line break, and its `position` advances past what was removed
    (next line, column 1; keep `offset` honest too). A following text
    that becomes empty is dropped. A second blank line is the author's and
    stays (`@template(…)\n\n<?xml` keeps one `\n` — say so in the doc
    comment and pin it).
  - Rule 1 is the header's instance of rule 2 — one mechanism; the
    `LineTrimmer` doc comment cites both ADR rules and Erubi's `trim`.
  - Trace to pin as a test and as the `text-trim` golden: the ADR's
    robots template → `"User-agent: *\n"`, `"Disallow: /\n"`,
    `"Allow: /\nDisallow: /admin/\nDisallow: /mcp\n"`, `"\nSitemap: "`,
    `{ sitemapURL }`, `"\n"` (verified by hand against today's token
    stream: `"\nUser-agent: *\n"`, `"\nDisallow: /\n"`, `" "`,
    `"\nAllow: …\n"`, `"\n\nSitemap: "`, `"\n"`).
  - Text mode: `<Card>` and `</Card>` are text; `@if`/`@for`/`{ }`/`\{`
    unchanged; `LexError` set unchanged. XML mode: components still lex
    (codegen refuses them with the ADR's message).
  - HTML mode is byte-identical: run `swift test --filter CumulusTemplatesTests.GoldenTests`
    before committing — zero golden diffs is the tripwire.
- B3. Harness: `GoldenFixture` primary discovery for `input.<ext>`,
  `viewPath`/`path(of:)` with the real extension, `produce` lexing with
  the format; `GoldenHarnessFixtures/text-primary/` (hand-written
  expectations — harness fixtures never go through update mode) + README
  row + `GoldenHarnessTests` case. Self-test green.
- B4. Codegen conformance per format (`TemplateCodegen(format:)`,
  `TemplateCompiler` wiring). Emitted shape to pin in "Codegen structure":
  ```
  struct FeedsIndex: XMLTemplate {
      static let mediaType: XMLMediaType = .rss
  #sourceLocation(file: "…", line: 1)
      let posts: [Post]
  #sourceLocation()

      func render(into buffer: inout XMLBuffer, context: RenderContext) {
  ```
  (`mediaType` first, unpragma'd — it is codegen's line, not the
  template's; `.xml` → `= .xml`; `.txt` → `TextTemplate` /
  `inout TextBuffer`, no `mediaType`). `.txt` never scans `MarkupContext`.
  Goldens `xml-feed` (`input.rss`: prolog, `<rss>` with three namespace
  attributes, `<atom:link …/>`, `<content:encoded>{ post.body.value }</content:encoded>`,
  `@for`, `@if let`, `{ tag.name }` in a quoted attribute), `xml-sitemap`
  (`input.xml`: default-namespace root, `@for`, `.xml` mediaType) and
  `text-trim` (`input.txt`: the robots shape plus one `{ x }`-only line
  kept, one literal `<Robot>` and a `\{ \}` escape). Update mode, read
  every hunk, commit.
- B5. HTML-only refusals: `htmlOnlyConstruct` in codegen,
  `htmlOnlyDirectory` in the compiler. Goldens
  `diagnostic-xml-html-only-features` (`input.rss`: `children: Slot` prop,
  `@layout(Layouts.Public(title: "t"))`, `<Card title="x" />`, `@children`
  — collected, four errors; note that `fillDiagnostics`/`unusedChildren`
  must not add noise: the header's `children: Slot` is refused as
  `slotProp` and the walk skips the layout preamble entirely in non-HTML,
  so `declaresChildren`/`layoutNode` paths are bypassed — pin exactly
  which diagnostics appear) and `diagnostic-text-html-only-features`
  (`input.txt`: `@slot(head)` and `@fill(head) { }` after a `@layout`;
  pin the set). Message shape (one per construct, truthful for every
  shape): `'<Card>' is HTML-only — a .rss template cannot call a component; write the markup inline`;
  `'@layout(…)' is HTML-only — a .txt template has no layout; write the whole document here`;
  `'@children' / '@slot(head)' / '@fill(head)' / 'children: Slot' is HTML-only — a .xml template declares no slots`;
  `'components/x.rss' is HTML-only territory — components and layouts are .html; move the file out of components/`.
  Directory refusal unit-tested in `TemplateCompilerTests` (the harness
  has no non-HTML companion, same as `unnameablePath`). Message truth
  table in the PR body (construct × format).
- B6. `interpolationInComment` message: append "or a <?…?> instruction
  such as <?xml …?>" to the construct list (ADR 0005's bogus-comment rule
  already covers it; the message just stops being specific-but-false for
  XML). Refresh `diagnostic-interpolation-in-comment/expected.diagnostics`
  and the `CodegenTests` string pin; add golden
  `diagnostic-xml-interpolation-in-prolog` (`input.xml`:
  `<?xml version="1.0" encoding="{ enc }"?>`). Justify the one refreshed
  hunk in the PR body as wording-only.
- B7. `TemplateCompilerTool` usage/doc strings; `CumulusTemplateCompilerTests`
  gains one case compiling a `.txt` through the binary (view path
  `robots/index.txt`, output contains `TextTemplate`).
- B8. `Goldens/README.md`: table rows, the generalised file-name sentence,
  a "Formats" subsection stating the trim rules and refusals in one
  paragraph each (pointing at the goldens).
- B9. Compiled corpus: copy the three positive goldens to
  `CumulusViewTests/CompiledGoldens/`, `expectedMirroredCount` → 31, three
  render cases: `XmlFeed(posts: …).renderedXML()` starts with
  `<?xml version="1.0" encoding="UTF-8"?>\n<rss` (byte 0 is `<`), the
  `SafeHTML.value` body renders `&lt;p&gt;x &amp;amp; y&lt;/p&gt;`,
  `XmlFeed.mediaType == .rss`, `XmlSitemap.mediaType == .xml`;
  `TextTrim(block: true/false, …).renderedText()` equals the two
  byte-exact strings from B2's trace (blank line preserved, trailing `\n`).
  `bin/check`.
- B10. Linux: `swift:6.2-noble` container, repo via `git archive "$(git write-tree)"`
  (never a bind mount), `swift build --build-tests && swift test --filter "CumulusTemplatesTests|CumulusViewTests"`.
  Record in the PR body.

**PR C — `issue-173-plugin-fixtures`**

- C1. Plugin: four suffixes; non-`.html` outside `views/` skipped
  silently (doc comment: "those extensions are routinely fixtures and
  resources"); `fileName` strips any of the four; diagnostic reworded:
  `"\(template.path): compiles to \(fileName) (\(fileName).swift), the same type as \(previous.viewPath) — two views may not name one type, and names must also differ ignoring case (ADR 0007, 0012, 0020)"`
  (true for `feeds/index.html`+`feeds/index.rss`, for `NotesRSS`+`NotesRss`,
  and for `a/b_c.html`+`a_b/c.html`). Build the package: the fixture target
  still compiles (negative control for both refusals).
- C2. Fixture templates (`feeds/notes.rss`: `@template(siteName: String, baseURL: String, notes: [Note])`
  with `<title>{ note.title }</title>`, `<description>{ note.body }</description>`,
  `<dc:creator>{ note.author.name }</dc:creator>`, `<guid>{ baseURL }/notes/{ note.title }</guid>`;
  `sitemaps/notes.xml`: `@template(baseURL: String, notes: [Note])`;
  `robots/index.txt`: the ADR shape with `@template(blockCrawlers: Bool, sitemapURL: String)`).
  `swift build` runs them through the real plugin — this is also where
  "SwiftPM does not warn about unhandled `.rss`/`.xml`/`.txt` in a target
  that has the plugin attached" gets verified; if it does warn, `exclude:`
  is *not* the fix (excluded files are invisible to `sourceFiles`) — stop
  and report, the ADR's discovery rule would need rethinking.
- C3. `FixtureTemplateTests`: `FeedsNotes(…).renderedXML()` byte-pinned
  (prolog first, `&lt;b&gt;` for a `<b>` in a title, `&amp;` for `&`),
  `FeedsNotes.mediaType == .rss`, `SitemapsNotes.mediaType == .xml`,
  `SitemapsNotes(…).renderedXML()` byte-pinned, `RobotsIndex(blockCrawlers: true/false, …).renderedText()`
  both strings byte-pinned (blank line + trailing newline). README
  inventory + growth note citing #173.
- C4. Stem-collision probe (scratchpad only, never in-repo): `git archive`
  the tree, add `Sources/CumulusFixtures/views/notes/index.rss`, `swift build`
  → the C1 diagnostic naming `notes/index.html`, `notes/index.rss` and
  `NotesIndex`; also under `--build-system native` with a fresh
  `--scratch-path` (native serves stale plugin outputs otherwise). Paste
  both into the PR body. Repeat the #170 case probe only if `fileName`'s
  shape changed beyond the suffix list.
- C5. Skill sections. `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
  (the plugin changed; `cumulus new` apps use it — note `public/robots.txt`
  is outside the App target's `path: "app"`, so the plugin never sees it;
  say so in the PR body).
- C6. Tick ledger line 139; commit the agent-memory files by explicit
  path. `bin/check`; Linux container build of the whole package (plugin
  discovery on the native build system, case-sensitive filesystem).
  Comment on #126: "ADR 0012 is implemented at <sha>; names/overloads as
  in docs/plans/issue-173.md § What #126 can pin".

## Test Strategy

All Swift Testing. Suite/case names below are the contract.

**CumulusViewTests (PR A)**
- `@Suite("XMLBuffer")`: `escapesTheFiveEntitiesLikeHTMLBuffer` (asserts
  `XMLBuffer` output == `HTMLBuffer.escape(input)` for the mixed string —
  the "no duplicate escaper" proof), `rawAppendsStaticStringsVerbatim`,
  `optionalNilRendersNothing`, `customStringConvertibleIsEscaped`,
  `bridgedNonASCIIStringEscapes`.
- `@Suite("TextBuffer")`: `textAppendsVerbatim` (`a & b <c> "d"` unchanged),
  `optionalNilRendersNothing`, `rawAndTextShareOneByteStream`.
- `@Suite("XMLTemplate and TextTemplate")`: `renderedXMLMatchesAnExplicitContext`,
  `renderedTextMatchesAnExplicitContext`, `valuesCrossAConcurrencyBoundary`,
  `mediaTypeIsAStaticRequirement`.

**CumulusDataTests/CompileFail (PR A)**: `safeHTMLDoesNotReachAnXMLBuffer`
(negative + positive control, `-warnings-as-errors` on the control).

**CumulusCoreTests (PR A)**
- `@Suite("RenderedXML")`: `rssDocumentIsApplicationRssXml` (header string
  exactly `application/rss+xml; charset=utf-8`), `xmlDocumentIsApplicationXml`
  (`application/xml; charset=utf-8`), `bodyBytesAreExactlyRenderedXMLsUTF8`,
  `statusIsCarriedFromRender`, `aMethodReferenceOnAControllerRegistersAsARoute`
  (`app.get("probe", use:)` → content type over HTTP).
- `@Suite("RenderedText")`: `textDocumentIsTextPlain` (`text/plain; charset=utf-8`),
  `bodyIsNotEscaped` (`a<b` stays `a<b`), `bodyBytesAreExactlyRenderedTextsUTF8`,
  `statusIsCarriedFromRender`.
- `RenderedTests` unchanged (ADR 0006 contract untouched — that is the
  regression guard for `Rendered`).

**CumulusTemplatesTests (PR B)**
- Goldens (new, listed in B4–B6) — the primary proof; `GoldenTests`
  iterates them automatically. **Existing goldens: exactly one file
  changes**, `diagnostic-interpolation-in-comment/expected.diagnostics`
  (message wording, B6) — not a regression because the construct list
  grew by one spelling and no position, severity or other text moved;
  every other `expected.*` is byte-identical (check with `git status`
  after update mode; any other diff is a bug).
- `GoldenHarnessTests`: `aNonHTMLPrimaryIsDiscoveredAndNamedWithItsExtension`
  (`text-primary`), `twoPrimariesInOneFixtureIsAFailure`.
- `@Suite("Lexer formats")`: `textModeTreatsCapitalisedTagsAsText`,
  `textModeKeepsDirectivesInterpolationsAndEscapes`,
  `xmlModeStillLexesComponents`, `headerLineBreakIsDropped`,
  `directiveOnlyLineIsDroppedWithItsIndentation`,
  `elseLineWithSpaceTokenIsDropped`, `closingBraceAloneIsDropped`,
  `directiveFollowedByTextOnItsLineIsKept`, `interpolationOnlyLineIsKept`,
  `secondBlankLineIsKept`, `crlfLineBreakIsDropped`, `groupAtEndOfFileWithoutNewline`,
  `followingTextPositionAdvances`, `htmlModeIsUntouched` (same input, two
  formats, HTML tokens == today's).
- `@Suite("Template type names")`: the B1 cases.
- `@Suite("Codegen formats")`: `rssEmitsXMLTemplateWithRssMediaType`,
  `xmlEmitsXMLTemplateWithXmlMediaType`, `txtEmitsTextTemplate`,
  `txtIgnoresMarkupContext` (an interpolation after an unclosed `<` in
  `.txt` compiles; the same input as `.xml` is refused `interpolationInsideTag`),
  `xmlKeepsAttributeQuoting`, one case per `HTMLOnlyConstruct` ×
  {`.rss`,`.txt`} proving collection and the message, `htmlFormatIsByteIdentical`.
- `@Suite("Template compiler")`: `aNonHTMLFileUnderComponentsIsRefused`,
  `aNonHTMLFileUnderLayoutsIsRefused`, `formatComesFromTheViewPath`.
- `SourceLocationTests`: no change needed (pragma mechanics are
  format-independent); do not add non-HTML negatives there — the stub
  `CumulusView` would need stubs of the new types for no new fact.

**CumulusViewTests/CompiledGoldens (PR B)**: parity for the three new
copies; render cases in B9.

**CumulusTemplateCompilerTests (PR B)**: `compilesATextTemplateThroughTheTool`.

**CumulusFixturesTests (PR C)**: `FixtureTemplateTests` cases
`feedRendersThroughThePlugin` (byte pin + `mediaType`),
`sitemapRendersThroughThePlugin`, `robotsRendersBothBranches`. No Mongo
needed (pure renders, as the existing cases). `FixtureAppTests` unchanged.

**Probe-only (PR C, PR body)**: stem collision (C4) under both build
systems; Linux container build. These cannot be fixtures (a colliding
fixture fails the build it lives in — ADR 0020 "Pinned by" precedent).

## What #126 can pin (the contract this issue delivers)

- Types: `app/views/feeds/index.rss` → `FeedsIndex: XMLTemplate`,
  `FeedsIndex.mediaType == .rss`; `sitemaps/index.xml` → `SitemapsIndex`,
  `.xml`; `robots/index.txt` → `RobotsIndex: TextTemplate`. Generated files
  `FeedsIndex.swift`, `SitemapsIndex.swift`, `RobotsIndex.swift` (ADR 0020).
  No `.html` may share those stems (plugin error naming both files).
- Controller: `render(FeedsIndex(…))` → `RenderedXML<FeedsIndex>`;
  `render(RobotsIndex(…))` → `RenderedText<RobotsIndex>`; `status:` as for
  HTML; an action returns `some AsyncResponseEncodable` unchanged.
- Headers, exact: `application/rss+xml; charset=utf-8`,
  `application/xml; charset=utf-8`, `text/plain; charset=utf-8`.
- Test helpers: `FeedsIndex(…).renderedXML()` / `RobotsIndex(…).renderedText()`
  return the response's exact bytes as a `String`; `context:` optional.
- Bytes: with `@template(…)` on line 1 and `<?xml …?>` on line 2, byte 0 of
  the document is `<`. Every line holding only `@if … {`, `} @else if … {`,
  `} @else {`, `@for … {`, `@switch … {`, `@case … {`, `@default {`, or `}`
  (plus indentation) vanishes with its line break and indentation; a line
  holding `{ x }` (even alone) stays; blank lines stay; the file's final
  newline stays (so the robots body ends `\n`, as Rails' `.erb` does);
  CRLF sources are trimmed the same way.
- Escaping: `XMLBuffer.text` is the HTML five-entity escaper
  (`& < > " '` → `&amp; &lt; &gt; &quot; &#39;`); an HTML body goes in as
  `{ post.bodyHTML.value }` and renders `&lt;p&gt;x &amp;amp; y&lt;/p&gt;`
  (double-escaped entity is correct); `{ post.bodyHTML }` without `.value`
  does not compile. `TextBuffer.text` is verbatim — a URL's `&` is
  untouched in `robots.txt`.
- Refusals the port must not trip: capitalised element names in XML
  (`components are HTML-only`), `@layout`/`@children`/slots in any non-HTML
  file, `{ }` inside `<?xml …?>` (write the prolog literally), and
  `interpolationInsideTag` rules unchanged for XML (quote attribute values:
  `href="{ baseURL }/feed.xml"` compiles; `href={ x }` is auto-quoted as
  in HTML).
- `.txt`: `<` and capitalised words are literal; `\{`/`\}` still escape
  braces; `@`-words from the directive table are still directives.
- Routes: unchanged (ADR 0012 "literal routes"); nothing here registers
  `/feed`, `/sitemap.xml` or `/robots.txt`.
- `RenderContext` is built the same way for all three (`assetPath`
  available but irrelevant).

## Non-Goals

- **No Atom, JSON feed, `Accept` negotiation, per-format layouts or
  components, `SafeXML`, `raw(String)`, `XMLBuffer.text(SafeHTML)`, or a
  `static var contentType` on `Template`** (ADR 0012 "Rejected").
- **No change to HTML whitespace.** The trim pass runs only for non-HTML
  formats; zero existing `expected.swift` may move. Do not "unify" by
  applying rule 2 to HTML (ADR 0012 rejected it: 74 goldens, no visible
  change).
- **No framework date helper** (`rfc822` is app code, ADR 0012 "Not
  provided"); no `Date` overloads on the buffers.
- **No Prose-shaped fixture content, routes or controllers in
  `CumulusFixtures`** (reconciliation 2; README growth rule). No fixture
  routes for the three documents either: the HTTP path is proven in
  `CumulusCoreTests` with probe templates, exactly as ADR 0006's HTML
  bridge was; #126 is the real route consumer.
- **No edit to ADR 0012 or ADR 0020** (docs/adr/README.md). The
  reconciliation is recorded in this plan and the plugin PR body; if a
  reviewer wants a record, that is a new `extends` ADR filed as a chore,
  not a quiet edit.
- **No per-extension output file names** (`feeds/index.rss.swift`) — ADR
  0020 wins; and no second collision check beside #170's.
- **No non-HTML companions in the golden harness** (components/layouts are
  HTML-only, so there is nothing to compile); companion discovery stays
  `.html`.
- **No `MarkupContext` changes** for XML (ADR: "the existing markup scanner
  unchanged"; the `<script>`/`<style>` over-refusal in XML is accepted).
  Do not add an XML tokenizer.
- **No relaxing of `interpolationInComment` for `<?…?>`** — only its
  wording grows.
- **No `cumulus new` template changes** (`public/robots.txt` is outside
  the App target; a generated app with no robots route keeps the stub —
  #126's plan says prose-swift deletes its own copy).
- **No SwiftPM `exclude:` or resource rules** for the new extensions.
- **No speculative `TemplateFormat` cases** (`.json`, `.atom`), no
  `init(extension:)` that accepts them.

## Risks

- **SwiftPM "unhandled files" for `.rss`/`.xml`/`.txt`.** Memory records
  that `.html` arrives via `sourceFiles(withSuffix:)` with no warning once
  the plugin is attached; the other three are verified only by C2's build.
  If SwiftPM warns, it is a manifest warning (not under
  `-warnings-as-errors`), but the discovery rule would need a decision —
  stop and report rather than suppress.
- **Harness `input.html` is load-bearing in three places** (`GoldenFixture`
  default, `viewPath`, companion filter, `GoldenStage.path(of:)`, the
  `GoldenHarnessFixtures/companion` flat case, `CumulusTemplateCompilerTests:117`
  which reads `Goldens/<name>/input.html` by name). Grep `input.html`
  across `Tests/` after B3 and make every reader go through
  `fixture.inputFileName`.
- **Trim pass vs positions.** `expected.tokens` pins `line:col` of every
  token; a following text token whose prefix is removed must report the
  position *after* the removal, or the tokens golden lies and `#8`-style
  diagnostics inside later text are off by a line. The `LineTrimmer`
  works on `Token` values and must recompute `SourcePosition` (line+1,
  column 1, offset advanced by the removed scalar count — `\r\n` counts
  two).
- **Collected-refusal interplay in non-HTML.** `fillDiagnostics()`,
  `warnings()` (`unusedChildren`/`unusedSlot`) and the `@layout` preamble
  all assume HTML; in non-HTML the plan refuses the constructs instead,
  and the warning pass must not also warn about a `children: Slot` prop it
  just refused (one diagnostic per construct — pin the exact set in the
  two diagnostic goldens; `diagnostic-collected` is the precedent for
  reading a collected file).
- **`static let mediaType` and pragmas.** The `#sourceLocation` pairs
  around props must stay exactly as HTML emits them; inserting the
  `mediaType` line *before* the first prop pragma keeps every HTML golden
  identical and the `.txt` path adds nothing. Probe the emitted shape
  under `-warnings-as-errors` in the compiled corpus before blessing
  (`static let` on a struct conforming via `static var … { get }` is
  fine; a `static var` would be a strict-concurrency error).
- **Vapor `HTTPMediaType` serialization.** `.xml`/`.plainText` carry one
  parameter, so order is not an issue; `rss+xml` must be constructed
  (no `.rss` in Vapor). Pin the exact strings over `headers.first(name:)`,
  not `contentType ==`.
- **`package` access across targets.** `withUnsafeBytes` is `package`
  on `HTMLBuffer` and read by CumulusCore; the new buffers need the same,
  and `HTMLBuffer.appendEscaped` becomes `package` for the same-module
  callers only (could stay `internal` — choose `package` only if a
  cross-target caller exists; otherwise `static` internal is enough and
  smaller).
- **Native build system staleness** when probing plugin changes (C4):
  always a fresh `--scratch-path`.
- **Case-insensitive scratchpad** when probing `NotesRSS`-style cases
  (#170 memory): the stem-collision probe does not need it.
- **#126 re-pin.** The port's byte pins (`<?xml` at byte 0, robots blank
  line) are the first external consumer of the trim rules; the B2 trace is
  what they should match. Any deviation found while building #126 is a
  bug here, not a port adjustment.

## Complexity Assessment

**high — agree with `complexity:high`.** PR A and PR C are each medium
(mirror existing types; one plugin suffix list and a reworded diagnostic;
three fixture files), but PR B changes the lexer's mode, adds a
position-preserving token transform with a byte-exact spec, touches the
golden harness's discovery and naming contract, adds six goldens and three
compiled-corpus copies, two collected refusal families, and must leave 74
HTML goldens byte-identical — all while reconciling two ADRs written
ten weeks apart. The split into three PRs is what keeps each review
tractable.
