---
name: cumulus-macro-and-bson-facts
description: Verified facts for planning any swift-syntax macro work or BSON Codable behaviour in cumulus — prebuilt swift-syntax 602.0.0 on both toolchains, the Swift Testing wrapper for assertMacroExpansion, macro-target manifest facts, what a macro cannot diagnose (optional @Embedded), overload/unavailable ranking, KeyPath composition spelling, BSONDecoder error/Date shapes
metadata:
  type: project
---

Verified 2026-09-25 with a scratch package on Swift 6.4 (`swiftlang-6.4.0.34.1`,
macOS 27) and inside `swift:6.2-noble` (6.2.4-RELEASE, aarch64) while
planning #102. Re-verify on a toolchain bump.

**swift-syntax / macro targets**
- `exact: "602.0.0"` is served **prebuilt** on both: macOS
  `~/Library/Caches/org.swift.swiftpm/prebuilts/swift-syntax/602.0.0/`
  (`swiftlang-6.4.0.34.1-macosx27.0-MacroSupport.zip`), Linux downloads
  `download.swift.org/prebuilts/swift-syntax/602.0.0/swift-6.2.4-RELEASE-MacroSupport-ubuntu_noble_aarch64.tar.gz`
  (~3 s). Zero `SwiftSyntax*` modules compile from source. The bundle
  includes `SwiftSyntaxMacrosGenericTestSupport` and
  `SwiftSyntaxMacroExpansion`. Prerelease tags (604/605) exist but are not
  prebuilt.
- `.macro(name:dependencies:swiftSettings:)` accepts `swiftSettings`
  (warnings-as-errors builds clean); the manifest needs
  `import CompilerPluginSupport`.
- Macro implementation types are internal → tests `@testable import` the
  macro module. `MacroSpec` is in `SwiftSyntaxMacroExpansion` — import it
  and list the product explicitly.
- Swift Testing wrapper (no XCTest): call
  `SwiftSyntaxMacrosGenericTestSupport.assertMacroExpansion(…, macroSpecs:,
  failureHandler: { Issue.record(Comment(rawValue: $0.message),
  sourceLocation: SourceLocation(fileID:filePath:line:column:)) },
  fileID:filePath:line:column:)` — those four are `StaticString`/`UInt`,
  so the wrapper takes `#fileID`-style defaults and forwards them.
  Failures land at the wrapper call with the tool's `-`/`+` diff.
- Expansion pins are BasicFormat-formatted: 4-space indent, blank line
  between members, `static var x: T {` / body / `}` on three lines — an
  ADR's one-line listing will not match byte-for-byte.
- A `public struct` needs the macro to **mirror `public`** onto every
  emitted member, or swiftc says "must be declared public because it
  matches a requirement in public protocol".
- Extension macros: use the `type` passed to `providingExtensionsOf` (gives
  `Outer.Inner` for nested decls), not the struct's name token.
  `context.diagnose` on a node in the original source reports at that
  line/column (specs `line:column:` pinned it).
- An `init` in an extension **may assign `let` stored properties** (same
  module) and the memberwise init survives.
- A model file that imports only the ODM module can use `ObjectID()` and
  `.hexString` through `public typealias ObjectID = ObjectId` (MongoKitten
  `@_exported import BSON`).

**What a macro cannot know / Swift ranking**
- A macro sees only the attached syntax; the parent of `var t: T?` cannot
  learn `T` is `@Embedded`. Type-level tricks do NOT error: an
  `@available(*, unavailable)` overload (constrained `KeyPath<R, V?> where
  V: P`) beside an available generic one → the available one is chosen
  silently; same with `@_disfavoredOverload` on the fallback; same with an
  `@available(*, unavailable) extension Optional: P where Wrapped: P`.
  Swift never selects an unavailable candidate while an available one
  exists. Do not plan compile-time diagnostics that need type info.
- Overload-by-specificity (`<V>` vs `<V: P>`) is the reliable way to make
  macro-generated code branch on a protocol at compile time.

**KeyPath composition**
- `KeyPath<Root, V>.appending(path: PartialKeyPath<V>)` does not type-check;
  use `(base as PartialKeyPath<Root>).appending(path: sub)` (returns
  `PartialKeyPath<Root>?`) and compare with `==`. Optional-chained key paths
  (`\.t?.x`) never equal a composed one → `nil`.
- Computed `static var` of `[PartialKeyPath<Self>]` is fine under strict
  concurrency; only stored statics are refused.

**BSON 8.2.2 Codable behaviour (same on both platforms)**
- Missing required key → `BSONValueNotFound`
  (`Couldn't find type String at path "["name"]"`), **not** `DecodingError`
  (JSONDecoder gives `DecodingError.keyNotFound`).
- `Date` is stored as BSON datetime: **millisecond** precision — round-trip
  fixtures need whole-second dates.
- `encodeIfPresent(nil)` omits the key; `decodeIfPresent` handles both
  missing and null.

**Why:** #102 planning spent ~45 minutes on these; #104/#106/#121/#122 and
M2's dirty-tracking macro sit on the same facts.

**How to apply:** cite for any `area:odm` macro or Codable plan, any test
that round-trips through BSON, and any plan proposing a compile-time
diagnostic from a macro. Related: [[cumulus-fixture-and-test-facts]],
[[probe-language-claims]], [[cumulus-swiftpm-consumer-facts]].
