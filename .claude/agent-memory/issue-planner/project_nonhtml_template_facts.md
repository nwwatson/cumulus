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
