---
name: cumulus-form-test-helper-facts
description: Probed facts for planning anything on CumulusTesting as an app-facing product, RenderedForm, Date.datetimeLocal or plain-HTML form templates (#211, then #212/#213/#218) — what the template compiler emits for form attributes, package-access narrowing and its outside-the-package diagnostic, a generated app linking the product, Mirror and UTC-calendar behaviour on both toolchains, and how an ADR that gives usage but not signatures was planned
metadata:
  type: project
---

Probed 2026-12-06 while planning #211 on a patched scratch copy of master b1af43b
(Swift 6.4.2 macOS; items marked **both** also in `swift:6.2-noble`, 6.2.4).

- **What the compiler emits for ADR 0028's form markup** (real `cumulus-template-compiler`):
  every interpolated attribute is double-quoted (`value=\"` + `buffer.text(…)` + `\"`); a nil
  optional renders `value=""` (the attribute is not dropped); `@if x { selected }` /
  `{ checked }` inside a tag compile to `buffer.raw(" selected ")`; a textarea with the value on
  the next line emits `<textarea …>\n` before `buffer.text`. Single-quoted, unquoted and
  upper-case spellings only come from hand-written literal HTML, which passes through verbatim.
- **CumulusTesting as a product** (**both** for the build): adding
  `.library(name: "CumulusTesting", …)`, a direct `CumulusCore` dependency, `package` on
  `TestDatabase` and its members, and `package` on `FormDecoder.decode` builds the whole test
  tree with no other edit (83 s macOS, 188 s container). A `public func … throws(FormError)` in
  CumulusTesting calling the `package` decoder compiles and runs from an app's test target.
- **Outside the package** (`CompileFailTests.typecheckArguments` passes no `-package-name`, so a
  probe file there stands where an app stands): a `package` type is
  `cannot find type 'X' in scope` on 6.4.2 macOS — not an "inaccessible" diagnostic. Wording
  not checked on 6.2.4.
- **The harness cannot `import Testing`** (`no such module`). On macOS add
  `-F "$(xcrun --show-sdk-platform-path)/Developer/Library/Frameworks" -I "$(xcrun --show-sdk-platform-path)/Developer/usr/lib"`
  for a one-off name check beside `Testing`/`VaporTesting`; it is not pinnable in the suite.
- **A `cumulus new --path` app with `.product(name: "CumulusTesting", package: "cumulus")` in
  `AppTests`** builds with tests in 154 s cold and runs a test using `RenderedForm` and
  `TestBrowser` (macOS).
- **`Mirror` for "nil optional or false Bool"** (**both**): `child.value as? Bool` catches
  `Bool` and `Bool?`; `Mirror(reflecting: value).displayStyle == .optional && children.isEmpty`
  catches nil of any optional (`String?`, `Date?`, `ObjectID?`). Labels come in declaration order.
- **UTC `Calendar(identifier: .gregorian)`** (**both**): `dateComponents` floors fractions
  (`…215.9` → `:15`, `-0.5` → `23:59:59` the day before); it is Julian before 1582
  (`-62135596800` → year 1 January **3**), so a formatter and a parser agree on old dates only
  if they share the calendar; year 10000 is representable and a 4-digit parser refuses it.
- **Fixture facts that shape a form plan:** `layouts/public.html` output is byte-pinned
  (`FixtureTemplateTests`), so a page needing `csrfMetaTags` writes its own `<head>`;
  `FixtureAppTests` pins the route table rows; a non-GET fixture route needs
  `secrets.configure()` in `CumulusFixtures.configure`; `ObjectID("hex")` is a failable init;
  `Resources`' param type must be `LosslessStringConvertible`, so an id route takes a `String`.
- **CumulusTesting's own tests live in `Tests/CumulusCoreTests/`** (`TestBrowserTests`,
  `RenderedFormTests`) and use no `@testable import`: an internal helper such as
  `TestBrowser.decodeReferences` is pinned through `absorb` (meta tag) and `RenderedForm`
  (attribute/textarea), its only two callers. Compare `Array(x.utf8)`, never `String ==`.
- **`Character` scans left in `TestBrowser` after #242** (probed **both**): any grapheme
  extender after a reference (U+0301, U+200D, U+FE0F) broke the old decoder; `metaToken`'s
  `range(of: metaOpening)` still misses a token that *starts* with a combining mark, and
  `absorb`'s cookie parsing is `Character`-based too. Neither is filed as an issue.
- **Shell:** in zsh `grep --include=*.swift` dies with "no matches found" (quote it or drop it);
  `${pipestatus[1]}` not `PIPESTATUS`. `COPYFILE_DISABLE=1 tar --exclude .build -cf - . |
  docker run --rm -i --name <n> swift:6.2-noble bash -c 'mkdir … && tar -xf - && find . -name
  "._*" -delete && …'` gives a clean native-filesystem tree from a scratch copy; send tar's
  stderr away or the xattr warnings bury the output.

**Process (worked, reuse):**
- An ADR that shows *usage* of a helper but no signatures: fill in only what the usage forces,
  keep everything else (`body`, entry list, error type) at `package` access for the repo's own
  tests, and list "not added because no ADR covers it" in ADR Coverage. A throwing public init
  can throw a `package` error type.
- "No second reader" constraints (ADR 0032) are met by having the generic helper contain no
  token-specific code and by naming, per test, where the token comes from.
- When a sibling issue edits the app template in parallel: change one manifest line, and prove
  "a generated app uses X" with a file the gated generator test plants after `generate()`.
- A criterion of the form "a broken template makes the test fail" cannot mutate a compiled
  template: edit the rendered HTML string instead, and assert the edit changed it.

**Why:** ADR 0028's "Not probed" list (the real decoder, importing CumulusTesting from an app,
`TestDatabase` at `package`) was the unknown part of #211; these close it.

**How to apply:** cite for #212 (generated tests link the product), #213 (scaffolded forms and
their round-trip tests), #216/#218 (port forms), and any later change to CumulusTesting's public
surface (repeat the name check; ask what each already-public name means to an app). Related:
[[cumulus-form-decoding-facts]], [[cumulus-csrf-and-turbo-facts]],
[[public-type-naming-facts]], [[cumulus-swift62-existential-hang]],
[[cumulus-sanitizer-and-rails-gem-facts]].
