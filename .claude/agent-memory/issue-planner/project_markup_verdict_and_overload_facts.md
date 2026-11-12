---
name: markup-verdict-and-overload-facts
description: Verified facts about MarkupContext's fork model (no namespace knowledge, XML shares the scanner), unavailable-overload diagnostics on 6.4 + 6.2.4, and the scratch recipe that runs the whole CumulusTemplatesTests suite against a patched compiler copy
metadata:
  type: project
---

Learned planning the `<style>` escaping gap (ADR 0021, 2026-11-10). Verify
against `Sources/CumulusTemplates/MarkupContext.swift` before citing; the
implementer may have amended it.

**The scanner cannot tell HTML `<style>`/`<title>` from the inline-SVG one.**
`MarkupContext` has no tree builder: every text-element start tag forks into
a region path and a data path, and the set {region, element text} is the
same for HTML, for inline SVG, and for directive arms where only one arm
opened the element. An ADR sentence of the form "in HTML-namespace X do A,
in foreign content keep B" is therefore not implementable as written when
both readings sit in element text. Probe the simplest foreign shape
(`<svg><style>{ c }</style></svg>`) before accepting an ADR's "the ambiguous
cases are already refused"; on `master` at 82aadf0 that shape compiled.

**Why:** ADR 0021 assumed the distinction existed; the plan had to carry it
as an explicit "Risks / ADR conflicts" item instead of discovering it in
review.

**How to apply:** any plan that makes emission depend on *which* text
element a path is in must (1) state the verdict for every path-set shape in a
table, including nested regions (`<noscript><style>`, `<title><style>`) and
the data path in a quoted value (`<style>a<b x="`), and (2) say what happens
in `.xml`/`.rss`, which run the same scanner (`TemplateFormat.scansMarkup`)
over a buffer that lacks HTML-only methods. Do not thread per-format state
through `MarkupContext.init`: `static let unknown` replaces the context after
a non-neutral loop.

**Unavailable overloads as diagnostics (probed 6.4.2 and 6.2.4, identical
wording).** `@available(*, unavailable, message:)` overloads coexist with
available `some BinaryInteger` / `some BinaryFloatingPoint` overloads and an
unavailable `some CustomStringConvertible` catch-all without ambiguity; the
error is `'f' is unavailable: <message>` on the `#sourceLocation` line, with
a note pointing into the module. A concrete overload beats the generic one
even when the type conforms to the generic's protocol. `BinaryFloatingPoint`
does not refine `CustomStringConvertible` (no `.description`; use
`String(describing:)`). Optionals of an unavailable type do not reach the
unavailable overload: they get swiftc's `cannot convert value of type
'String?' …` or `no exact matches in call`.

**Running the real template test suite against a patched compiler.**
`cp -R Sources/CumulusTemplates` and `cp -R Tests/CumulusTemplatesTests` into
a scratch package (`.testTarget(… exclude: ["Goldens",
"GoldenHarnessFixtures"])`, `platforms: [.macOS(.v15)]`), splice the
candidate change with python, `swift test`. Cold build is a few seconds. It
lists exactly which existing pins a compiler change moves; the one expected
false failure is `PluginExtensionsTests` (reads `Plugins/…/Plugin.swift` by
path). Pair it with a patched copy of `Sources/CumulusView/*.swift` built by
`swiftc -emit-module -package-name cumulus` to typecheck the generated Swift.

**Where compile-failure proof lives.** Real-module negatives:
`Tests/CumulusDataTests/CompileFail/` (`view-` prefix for CumulusView, one
`// COMPILE-FAIL` line per fixture, built-in positive control). Template-line
proof: `SourceLocationTests`, whose stub `CumulusView` must be extended by
hand for any new buffer method. `Tests/CumulusViewTests/CompiledGoldens/` are
verbatim copies compiled as test-target sources, not plugin output.

Related: [[cumulus-codegen-contract]], [[swiftc-probe-method]],
[[cumulus-diagnostic-layering]], [[message-truth-conditions]].
