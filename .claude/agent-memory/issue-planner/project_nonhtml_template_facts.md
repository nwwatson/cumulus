---
name: cumulus-nonhtml-template-facts
description: Verified facts for planning anything that adds a template format, touches the golden harness's input discovery, the plugin's extension set, or a second Rendered-style response type (ADR 0012 implementation, #173) — what the HTML compiler already accepts for XML, where `input.html` is hard-coded, the `" "` token between `}` and `@else`, Vapor media-type spellings, and the three-PR split shape for high-complexity compiler issues
metadata:
  type: project
---

Verified 2026-11-06 while planning #173 (implement ADR 0012). Re-check
against `Sources/CumulusTemplates` and `Tests/CumulusTemplatesTests/GoldenHarness`
— the implementer may have landed the harness changes.

- **The unmodified compiler already accepts an RSS document** (probed with
  the built `cumulus-template-compiler` on the ADR 0012 feed shape: `<?xml …?>`
  prolog, `<rss>` with three `xmlns:` attributes, `<atom:link …/>`
  self-closing, `<content:encoded>{ x.value }</content:encoded>`, `@for`,
  `@if let`) — the markup scanner needs no XML changes. `{ }` inside
  `<?xml …?>` is `interpolationInComment` today because `MarkupContext`
  sends `<?` to `bogusComment` (`MarkupContext.swift:445`); only the
  message wording needs to name `<?…?>`. A capitalised tag (`<Style>`)
  lexes as a component call in every format — the "HTML-only" refusal is
  codegen's.
- **Every render today starts with the newline that ends the `@template`
  line** (`template-header/expected.swift`: `buffer.raw("\n\n<main")`).
  That is why ADR 0012's whitespace rule 1 exists; rule 2 is Erubi `trim`.
  The lexer emits a `" "` text token between `}` and `@else`
  (`directive-if-else/expected.tokens:9`), which the parser swallows —
  any directive-line trimming must treat whitespace-only text *between*
  directive tokens as part of the directive line. Rule 1 is rule 2
  applied to the header; one token-level pass covers both.
- **The golden harness hard-codes `input.html`** in `GoldenFixture`
  (default `inputFileName`, `viewPath` = `"<name>.html"`, the companion
  filter `pathExtension == "html"`), `GoldenStage.path(of:)`
  (`"<name>.html"`) and `CumulusTemplateCompilerTests:117`. A new primary
  extension has to go through all of them; harness fixtures
  (`GoldenHarnessFixtures/`) never see update mode, so a self-test for a
  non-HTML primary is hand-written.
- **Vapor media types:** `.html` = `text/html; charset=utf-8`, `.xml` =
  `application/xml; charset=utf-8`, `.plainText` = `text/plain; charset=utf-8`
  (`HTTPMediaType.swift:225/227/253`); there is no `.rss` — construct
  `HTTPMediaType(type: "application", subType: "rss+xml", parameters: ["charset": "utf-8"])`.
  `HTMLBuffer.defaultCapacity` is internal `static let`; the escaper's
  `String` overload `appendEscaped(_:into:)` is `private static` — widen
  it rather than copy it for a sibling buffer.
- **`cumulus new` apps have `path: "app"` on the App target**, so
  `public/robots.txt` is outside the target and invisible to the plugin —
  a plugin that discovers `.txt` never sees it.
- **Stem collision = #170's check.** With extension stripping,
  `feeds/index.html` and `feeds/index.rss` derive one type and hit the
  plugin's existing case-folded `claimed[key]` refusal; ADR 0012's
  "extension-keeping output names" sentence is superseded by ADR 0020 and
  needs no second check — reword the one diagnostic so it is true for
  both shapes. Like #170's, it is probe-only (a colliding fixture fails
  the build it lives in).
- **CompileFail fixtures for a CumulusView property** (e.g. "`SafeHTML`
  does not reach `XMLBuffer.text`") go in `Tests/CumulusDataTests/CompileFail/`
  with a `view-` prefix — the suite typechecks against every module in
  `.build/debug`, and `routes-*` is the cross-target precedent.

**Why:** #173 is the first second-format change; these facts cost a
compiler probe and five file reads and would otherwise be re-derived by
any later format or harness issue.

**How to apply:** cite when planning a new template format, a harness
discovery change, a plugin suffix change, or a `Rendered` sibling. For a
`complexity:high` compiler issue spanning view/core/templates/plugin, plan
three PRs in dependency order — runtime (View+Core) → compiler (+ harness,
goldens, compiled corpus) → plugin + fixtures + skill + ledger tick — each
`bin/check`-clean; the compiled corpus is what forces runtime-before-
compiler. Related: [[cumulus-golden-harness-contract]],
[[cumulus-build-plugin-facts]], [[cumulus-codegen-contract]],
[[cumulus-issue-overlap]].

**Added 2026-11-09 after #173 merged (PRs #174–#177, master `ab0a4be`) —
the list above is pre-implementation; these are the merged facts:**
- Merged spellings: `render<Document: XMLTemplate>(_ document:, status:) ->
  RenderedXML<Document>` / `RenderedText<Document>` (stored property is
  `document`, not `page`); `static let mediaType: XMLMediaType = .rss|.xml`;
  `renderedXML(context:)` / `renderedText(context:)`. The plugin restates
  the four extensions (pinned to `TemplateFormat.allCases` by
  `PluginExtensionsTests`), matches exact lower-case, skips non-HTML files
  outside `views/` silently.
- SwiftPM's "found N unhandled file(s)" is a package-loading warning, not
  swiftc's: it is not promoted by `treatAllWarnings(as: .error)` and fires
  for skipped strays (`index.RSS`, non-HTML outside `views/`).
- `XMLBuffer.text` passes C0 control characters through (ill-formed XML);
  Rails' Builder replaces them. Known, undecided (#174 review nit).
- **Whole-document probe recipe without a package build:** compile
  templates with `.build/debug/cumulus-template-compiler`, build
  `Sources/CumulusView/*.swift` as a static lib (`swiftc -parse-as-library
  -emit-module -emit-library -static -module-name CumulusView -package-name
  cumulus`), add stand-in models/`Routes` in a stub file, link and print
  `renderedXML()`. Seconds, and gives byte-exact bodies to quote in a plan.
- A stacked-PR chain can strand: #175/#176 merged into their parent
  branches after #174 landed, so only PR A reached master until recovery
  PR #177. Before calling a prerequisite "merged", check `origin/master`
  for the code, not the PR state.

**Added 2026-11-12 while planning #179 (XML-forbidden characters) —
Rails Builder and `XMLParser` facts, all measured:**
- **Builder's substitute is U+FFFD, not `*`.** `Builder::XChar::REPLACEMENT_CHAR`
  is `"�"` on every Ruby with `String#encode` (1.9+); `*` is the Ruby
  1.8 fallback. Supersedes the "Builder replaces them" bullet above, and the
  issue body's `*`. Full sweep on builder 3.3.0 / Ruby 3.4.4: exactly the 29
  forbidden C0 controls + U+FFFE + U+FFFF become U+FFFD; 27 C1 controls
  (U+0080–U+009F minus 81/8D/8F/90/9D) are transliterated to Windows-1252
  characters; U+007F and other noncharacters pass. Builder escapes only
  `& < >` in text (`"`, LF, CR also in attributes) — byte comparison with
  Cumulus is only valid for quote-free inputs.
- **Replaying Builder locally:** `cd ~/Projects/full-stack-vapor/prose-rails
  && bundle exec ruby -e 'require "builder"; …'` works (rbenv 3.4.4, gem at
  `~/.rbenv/versions/3.4.4/lib/ruby/gems/3.4.0/gems/builder-3.3.0`). Keep the
  `-e` body ASCII-only (`\uXXXX` escapes) — a literal non-ASCII byte in a
  zsh single-quoted `-e` is a Ruby syntax error.
- **`XMLParser` differs by platform inside attribute values:** Linux
  `FoundationXML` (swift:6.2-noble) accepts raw U+0001–U+001F/U+FFFE/U+FFFF
  in an attribute value; macOS rejects them. In element text both reject
  all 31. Negative controls go in element text. `FoundationXML` needs no
  package dependency (bare `swiftc` links it in the container).
- The shared escaper is `HTMLBuffer.appendEscaped(_:into:)` (internal String
  overload + private byte scanner); `XMLBuffer` is its only other caller,
  `TextBuffer` never calls it. No escaper benchmark exists in the repo.
- A behaviour fix that falsifies a sentence in an accepted ADR gets an
  `extends` record in the same PR (0022 planned for #179), even with "no new
  API surface".
