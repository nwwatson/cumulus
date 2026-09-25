# Issue #102: @Model and @Embedded macros: default-aware Codable, KeyPath→BSON field paths, `id`→`_id`

## Understanding

Build the two attached **extension** macros ADR 0013 decided on, and the
`CumulusData` types they expand against:

- `@Model("collection")` on a struct with `var id: ObjectID` → an
  `extension T: CumulusData.Model` carrying `static var collection`,
  `CodingKeys` (`id = "_id"`), a default-aware `init(from:)`, `encode(to:)`,
  and a generated `static func fieldPath(_: PartialKeyPath<T>) -> FieldPath?`.
- `@Embedded` on a struct → the same minus `collection` and the `_id`
  rename, plus `static var fieldKeyPaths` so a parent can compose paths
  through it (`\.typography.headingFont` → `"typography.headingFont"`).
- `Model` gains the `fieldPath` requirement; a new `Embedded` protocol; a
  `FieldPath` type; `public typealias ObjectID = ObjectId`; two
  macro-support composition functions; `SafeHTML: Codable` (as a string).
- `Package.swift` gains `swift-syntax` **exact `602.0.0`** and the
  `CumulusDataMacros` `.macro` target; the fixture's `Note` becomes a real
  `@Model` with an `@Embedded` value; `cumulus new` ships an example model.

Everything below was verified with a scratch package on **Swift 6.4
(`swiftlang-6.4.0.34.1`, macOS)** and inside **`swift:6.2-noble` (Swift
6.2.4-RELEASE, aarch64)** on 2026-09-25. Four findings correct the issue's
acceptance criteria; the implementer should treat these as settled, not
re-derive them:

1. **Prebuilt swift-syntax.** `exact: "602.0.0"` resolves to SwiftPM's
   prebuilt `MacroSupport` bundle on both toolchains: macOS serves
   `swiftlang-6.4.0.34.1-macosx27.0-MacroSupport.zip` (already in
   `~/Library/Caches/org.swift.swiftpm/prebuilts/swift-syntax/602.0.0/`),
   Linux downloads
   `https://download.swift.org/prebuilts/swift-syntax/602.0.0/swift-6.2.4-RELEASE-MacroSupport-ubuntu_noble_aarch64.tar.gz`
   (2.9 s). A `-v` build log shows **zero** `SwiftSyntax*`/`SwiftParser`
   modules compiled from source on either platform; the probe package
   (macro + BSON + NIO) built in 189 s cold in the container, dominated by
   NIO. The prebuilt bundle's product list includes
   `SwiftSyntaxMacrosGenericTestSupport` and `SwiftSyntaxMacroExpansion`,
   so the test target is prebuilt too. This is the same version ADR 0013's
   spike measured. Do not pick 601.x or a 603/604 prerelease.
2. **The "optional property whose type is `@Embedded`" compile-time
   diagnostic cannot be produced.** A macro sees only the attached
   declaration's syntax; the parent macro sees `var t: Typography?` and has
   no way to learn that `Typography` is `@Embedded`. Every type-level trick
   was probed and none errors: an `@available(*, unavailable)` overload
   constrained to `KeyPath<R, V?> where V: Embedded` beside an available
   generic overload (Swift picks the available one, silently);
   the same with `@_disfavoredOverload` on the fallback; an
   `@available(*, unavailable) extension Optional: Embedded where Wrapped:
   Embedded` conformance (never selected). Swift's overload ranking never
   chooses an unavailable candidate while an available one exists, and a
   type-check error in the expansion would land in the expansion buffer,
   not "at the offending line", anyway. **Plan against this instead:** at
   runtime an optional-embedded property decodes fine (it is just an
   optional `Codable` value) and `fieldPath(\.t?.x)` returns `nil` (probed:
   the composition helper's `Embedded` overload is not selected for
   `Optional<Typography>`), which is exactly the "unresolvable KeyPath"
   case ADR 0013 §2 assigns to `preconditionFailure` in #104's query layer.
   The plan pins `nil` with a unit test, documents the rule on `Embedded`,
   and files one follow-up issue (Order of Operations step 12) so the gap
   is on the M1 ledger; the ADR is not edited (docs/adr/README.md).
3. **`DecodingError` is a JSONDecoder shape, not BSONDecoder's.** For a
   document missing a required key, BSON 8.2.2's `BSONDecoder` throws its
   own `BSONValueNotFound` whose description is
   `Couldn't find type String at path "["name"]"` — same string on both
   platforms. The generated `init(from:)` is decoder-agnostic, so the
   criterion "throws a `DecodingError` naming the key" is pinned with
   `JSONDecoder` (`DecodingError.keyNotFound`, `key.stringValue == "name"`)
   **and** the BSON behaviour is pinned as what apps will actually see
   (error description contains the key). Both are in Test Strategy.
4. **`Date` round-trips only at millisecond precision** through BSON
   (`Date()` came back `812032517.004` vs `.004279`). Round-trip fixtures
   use whole-second dates (`Date(timeIntervalSince1970: 1_700_000_000)`);
   the test documents why.

Two more verified facts that shape the design: (a) an initializer added in
an extension **may assign `let` stored properties** in the same module and
the memberwise initializer survives (`struct S { let k: String; var v = 0 }`
+ `extension S { init(from x: Int) {…} }` → `S(k:)`, `S(k:v:)`, `S(from:)`
all compile), so `let` fields are supported; (b) a model file that imports
only the ODM module can spell `ObjectID`, call `ObjectID()` and
`.hexString` through the typealias (MongoKitten `@_exported import BSON`s,
but the consumer never imports either).

Not ambiguous: "commented example model" for `cumulus new` is read as a
**live** `app/models/Note.swift` mirroring the fixture's `Note` with `///`
comments explaining each macro feature (the fixture README says the
generator cribs from the fixture; keep the two in step), so the
`CUMULUS_GENERATOR_BUILD=1` nested build proves a consumer app expands
`@Model` through a `.package(path:)` dependency with prebuilt swift-syntax.

## Milestone

**M1 — Public Prose, read-only** (docs/PRD.md §5). The Prose need: the six
public models of draft 21 (`Post`, `Category`, `Tag`, `Identity`, `Page`,
`SiteSetting`) are the first real `Model`s; every #104 query needs
`fieldPath`, the importer (#122) needs BSON encoding that applies
`site_settings`' ~30 defaulted columns on decode (`db/structure.sql:76`,
per ADR 0013 §1), and `SiteSetting`'s typography/theme groups are
`@Embedded` documents.

## ADR Coverage

**ADR 0013 (accepted 2026-09-25) covers every app-facing name here:**
`@Model(_:)`, `@Embedded`, the extension expansion (listed verbatim under
"What `@Model` expands to"), `fieldPath(_:) -> FieldPath?` as a generated
function comparing KeyPaths (§2), embedded composition and the
non-optional rule (§6), `ObjectID` as a `public typealias` (§12),
`SafeHTML` becoming `Codable` as a string (Consequences), and the
`swift-syntax` dependency justification (§1 — "This ADR is the dependency
justification CLAUDE.md requires"; CLAUDE.md's dependency line already
names it). `FieldPath`'s concrete shape (a small struct rather than a bare
`String`) and the two underscore-prefixed composition helpers are
implementation detail under the ADR's `fieldPath` decision, not new
surface; they are documented as macro support, not API. The
`fieldKeyPaths` requirement on `Embedded` is the mechanism behind §6's
"composes … through the embedded type's own `fieldPath`". No `/design-api`
needed.

## Files to Touch

- `Package.swift` — `import CompilerPluginSupport`; add
  `.package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "602.0.0")`;
  new `.macro(name: "CumulusDataMacros", dependencies: [SwiftSyntaxMacros, SwiftCompilerPlugin, SwiftDiagnostics], swiftSettings: strictWarnings)`
  (`.macro` accepts `swiftSettings`; probed under warnings-as-errors);
  `CumulusData` gains `"CumulusDataMacros"`; new
  `.testTarget(name: "CumulusDataMacrosTests", dependencies: ["CumulusDataMacros", SwiftSyntaxMacrosGenericTestSupport, SwiftSyntaxMacroExpansion], swiftSettings: strictWarnings)`
  declared **only under `#if !os(Linux)`** (Amendment 1: append it to the
  `targets:` array via a conditional block, with a comment naming the
  host-destination cause);
  `CumulusDataTests` gains `"CumulusView"` and `.product(name: "MongoKitten", package: "MongoKitten")`
  (for `SafeHTML` and `BSONEncoder`/`BSONDecoder`). Products unchanged —
  apps reach the macro through `CumulusData`.
- `Package.resolved` — gains the `swift-syntax` pin (commit it).
- `Sources/CumulusDataMacros/CumulusDataMacros.swift` — `@main struct CumulusDataMacros: CompilerPlugin` listing `ModelMacro` and `EmbeddedMacro`.
- `Sources/CumulusDataMacros/StoredProperties.swift` — the shared scan of a struct's stored properties into a `[StoredProperty]` (name, type text, optional?, default text) and the shared emitters for `CodingKeys`, `init(from:)`, `encode(to:)`, `fieldPath`, `fieldKeyPaths`; access-level mirroring.
- `Sources/CumulusDataMacros/ModelMacro.swift` — `ExtensionMacro`: collection-name argument, `id` check, the `_id` rename, the extension.
- `Sources/CumulusDataMacros/EmbeddedMacro.swift` — `ExtensionMacro`: the extension without collection/`_id`, plus `fieldKeyPaths`.
- `Sources/CumulusDataMacros/MacroDiagnostic.swift` — one `DiagnosticMessage` struct (`domain: "CumulusData"`), severity `.error`, the fixed message strings.
- `Sources/CumulusData/Model.swift` — `Model` gains `static func fieldPath(_ keyPath: PartialKeyPath<Self>) -> FieldPath?`; doc comment rewritten (drop "dirty tracking", which §11 defers to M2); the M0 `collection` default and `Inflector` use stay.
- `Sources/CumulusData/Embedded.swift` — `public protocol Embedded: Codable, Sendable` (`fieldKeyPaths`, `fieldPath`) and the two composition helpers `_cumulusEmbeddedFieldPath` / `_cumulusEmbeddedKeyPaths` (each a generic pair: unconstrained fallback + `V: Embedded` overload).
- `Sources/CumulusData/FieldPath.swift` — `public struct FieldPath: Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible` (`string`, `init(_:)`, `appending(_:)` joining with `.`).
- `Sources/CumulusData/Macros.swift` — `public typealias ObjectID = ObjectId` and the two `@attached(extension, …)` macro declarations pointing at `CumulusDataMacros`.
- `Sources/CumulusView/SafeHTML.swift` — `Codable` via a single-value container: encodes `value`, decodes with `init(trusted:)`; doc comment says why re-trusting on decode is the policy (the store only ever holds what the app or the Rails-side sanitizer wrote; ADR 0013 Consequences).
- `Sources/CumulusFixtures/Models/Note.swift` — `@Embedded struct Author { var name: String; var handle: String? }` and `@Model("notes") struct Note: Equatable { var id: ObjectID; var title: String; var body: String; var pinned: Bool = false; var author: Author }`; `import CumulusData` only; doc comment names the subsystem and #102 (README growth rule).
- `Sources/CumulusFixtures/Controllers/PagesController.swift` — `static let note` built with the grown memberwise initializer (`id: ObjectID()`, `author: Author(name: "Ada Lovelace")`).
- `Sources/CumulusFixtures/README.md` — inventory bullet for `Note` (now `@Model` + `@Embedded Author`, "the only place the macro is integration-tested against Mongo").
- `Sources/cumulus/AppTemplate/app/models/.keep` — deleted.
- `Sources/cumulus/AppTemplate/app/models/Note.swift` — the live, `///`-commented example model (same shape as the fixture's; `import CumulusData` only; must pass `swift format lint`, which lints template `.swift` files).
- `Tests/CumulusCLITests/NewCommandTests.swift` — `generatedTree`: replace `"app/models/.keep"` with `"app/models/Note.swift"`.
- `Tests/CumulusDataMacrosTests/MacroTesting.swift` — the Swift Testing wrapper around `SwiftSyntaxMacrosGenericTestSupport.assertMacroExpansion` (see Test Strategy).
- `Tests/CumulusDataMacrosTests/ModelMacroTests.swift` — expansion and diagnostic pins for `@Model`.
- `Tests/CumulusDataMacrosTests/EmbeddedMacroTests.swift` — the same for `@Embedded`.
- `Tests/CumulusDataTests/ModelTests.swift` — the two hand-written `struct Post: Model {}` conformances no longer compile (`fieldPath` has no default); rewrite the pluralized-default test with a minimal manual conformance (`static func fieldPath(_:) -> FieldPath? { nil }`) so the M0 default stays pinned.
- `Tests/CumulusDataTests/ModelMacroTests.swift` — the runtime suite: memberwise init, `fieldPath` table, BSON round trip, default/optional/missing-key decoding, JSON `DecodingError`.
- `Tests/CumulusViewTests/SafeHTMLTests.swift` — JSON round trip of `SafeHTML` as a bare string.
- `Tests/CumulusFixturesTests/FixtureTemplateTests.swift` — two `Note(title:body:)` constructions grow `id:`/`author:`.
- `Tests/CumulusFixturesTests/FixtureModelTests.swift` — round trip by `_id`; hand-inserted document missing `pinned` and `author.handle`.
- `docs/issues/m1/README.md` — tick line 95 (`#102 — model-macro`); add the follow-up's box under "Follow-ups filed during M1" (line 121) once step 12 files it.

## Order of Operations

1. **Manifest.** Edit `Package.swift` as listed; `swift package resolve`
   must add exactly one pin (`swift-syntax`, `602.0.0`) to
   `Package.resolved`. Before writing any macro code, `swift build -v
   --target CumulusDataMacros 2>&1 | grep -c 'module-name SwiftSyntax '`
   must print `0` and
   `ls ~/Library/Caches/org.swift.swiftpm/prebuilts/swift-syntax/` must
   show `602.0.0` — that is the "prebuilt for the toolchain in use"
   criterion on macOS. (An empty `.macro` target with the `@main` plugin
   is enough to build at this step.) Declare `CumulusDataMacrosTests`
   inside `#if !os(Linux)` (the manifest is Swift; `import Foundation` is
   not needed for `os()`), e.g. `#if !os(Linux) package.targets.append(
   .testTarget(…)) #endif` after the `Package(...)` literal, with this
   comment: a test target that depends directly on a `.macro` target moves
   Linux's single test product to the host ("tool") destination
   (`cumulusPackageTests-tool.build`), and that destination emits no
   `cumulus_cli.swiftmodule`, so `CumulusCLITests`' `@testable import
   cumulus_cli` fails with `no such module 'cumulus_cli'`; macOS is
   unaffected. The expansion pins are platform-independent text, and Linux
   still exercises the compiled expansion through `CumulusDataTests` and
   the fixture.
2. **CumulusData types** (`FieldPath.swift`, `Embedded.swift`,
   `Macros.swift`, `Model.swift`). The composition helpers, exactly:

   ```swift
   /// Macro support, not API: the `V: Embedded` overload wins by
   /// specificity when the property's type is an `@Embedded` struct.
   public func _cumulusEmbeddedFieldPath<Root, V>(
       _ keyPath: PartialKeyPath<Root>, through base: KeyPath<Root, V>, prefix: FieldPath
   ) -> FieldPath? { nil }

   public func _cumulusEmbeddedFieldPath<Root, V: Embedded>(
       _ keyPath: PartialKeyPath<Root>, through base: KeyPath<Root, V>, prefix: FieldPath
   ) -> FieldPath? {
       for sub in V.fieldKeyPaths where (base as PartialKeyPath<Root>).appending(path: sub) == keyPath {
           return V.fieldPath(sub).map(prefix.appending)
       }
       return nil
   }
   ```

   plus the `_cumulusEmbeddedKeyPaths(through:) -> [PartialKeyPath<Root>]`
   pair (`compactMap` over `(base as PartialKeyPath<Root>).appending(path:)`).
   Note the cast: `KeyPath<Root, V>.appending(path: PartialKeyPath<V>)`
   does not type-check (no such overload); the `PartialKeyPath` form
   returns an optional and is the one that infers. Computed statics of
   `PartialKeyPath` arrays are fine under strict concurrency — only a
   *stored* static is refused (§2). `Model` gets no default for
   `fieldPath`; `Embedded` gets none for either requirement.
3. **Macro target.** Scan rules (both macros, shared code): skip `static`
   members and computed properties (any accessor block containing a getter;
   `willSet`/`didSet`-only observers count as stored); accept `var` and
   `let`; one binding per `var` (multiple patterns → the unreadable
   diagnostic). Type: from the annotation (`T?` and `Optional<T>` are
   optional; `T!` is unreadable), else inferred from a literal initializer
   only — string → `String`, integer → `Int`, float → `Double`, `true`/
   `false` → `Bool`; anything else without an annotation (including `-1`,
   `.draft`, `[]`) is the unreadable diagnostic. Default = the initializer
   expression text verbatim when present (`= .draft`, `= []`, `= Nested()`
   all work with an annotation). `@Model` additionally requires a property
   named `id` whose annotation is spelled exactly `ObjectID`, non-optional,
   no initializer. Emit member order and shapes exactly as ADR 0013's
   listing: `collection`, `CodingKeys` (`case id = "_id", …` for `@Model`;
   plain names for `@Embedded`, including a property called `id`),
   `init(from:)` with `decode` / `decodeIfPresent` / `decodeIfPresent … ??
   <default>` (an optional *with* a default also gets `?? default`),
   `encode(to:)` with `encode` for non-optionals and `encodeIfPresent` for
   optionals (matches synthesized Codable: `nil` → key absent; document the
   choice on `Model`), `fieldPath` as an `if keyPath == \T.x { return "x" }`
   chain over every stored property followed by one
   `if let path = CumulusData._cumulusEmbeddedFieldPath(keyPath, through: \T.x, prefix: "x") { return path }`
   per non-`id`, non-optional, non-array (`[…]`/`Array<…>` spelling)
   property, then `return nil`; `@Embedded` also emits
   `static var fieldKeyPaths: [PartialKeyPath<T>]` = the direct paths
   array followed by `paths += CumulusData._cumulusEmbeddedKeyPaths(through: \T.x)`
   per composable property. Spell `CumulusData.Model`, `CumulusData.Embedded`,
   `CumulusData.FieldPath` and the helpers module-qualified in generated
   code. Use the `type` the compiler hands `providingExtensionsOf` (not
   `structDecl.name`) for the extension head and every `\T.x` so nested
   declarations get `Outer.Inner` for free. **Mirror the struct's access
   level** (`public`/`package`) onto every emitted member — a `public
   struct` otherwise fails with "must be declared public because it
   matches a requirement in public protocol" (probed). Diagnostics via
   `context.diagnose(Diagnostic(node:message:))`, then return `[]` (no
   extension), anchored so the line is the offending one:
   - `@Model`/`@Embedded` on a non-struct → node: the attribute;
     `'@Model' can only be applied to a struct` (resp. `'@Embedded'`).
   - `@Model` argument not a string literal → node: the attribute;
     `'@Model' needs its collection name as a string literal`.
   - no usable `id` → node: the struct's name token;
     `'@Model' struct 'Thing' needs a stored property 'id: ObjectID'`.
   - unreadable property → node: the binding;
     `stored property 'x' needs a type annotation or a literal initializer '@Model' can read`
     (name the macro in use). Report every unreadable property, then emit nothing.
4. **`SafeHTML: Codable`** in CumulusView (stdlib only — the target stays
   dependency-free).
5. **Macro tests** (`CumulusDataMacrosTests`). Build the wrapper first
   (Test Strategy), pin the `Category` expansion from ADR 0013 and the
   `Typography` one, then the diagnostics. Run the suite before touching
   the fixture — the expansion text is reviewed against the ADR listing by
   eye once and then pinned from the tool's own output.
6. **Runtime tests** (`CumulusDataTests/ModelMacroTests.swift`,
   `CumulusViewTests/SafeHTMLTests.swift`, rewritten `ModelTests`).
7. **Fixture.** `Note.swift`, `PagesController.swift`, README, the two
   fixture test files. `swift test --filter CumulusFixturesTests` with a
   local Mongo running (`docker compose up -d`) — the round trip must run,
   not skip, at least once and the PR body says so.
8. **Generator.** Delete `.keep`, add `app/models/Note.swift`, update
   `generatedTree`; `swift format lint --strict --recursive Sources Tests
   Plugins`; then `CUMULUS_GENERATOR_BUILD=1 swift test --filter
   CumulusCLITests` (≈3 min; CLAUDE.md requires it when the generator
   changes) — this is also the consumer-side prebuilt-swift-syntax proof.
9. **Linux.** `bin/check` has no container step, so the criterion's
   `swift:6.2-noble` build is manual; from the worktree, after `git add -A`
   (`write-tree` archives the index, not the working copy):
   `git archive "$(git write-tree)" | docker run -i --rm -v cumulus-linux-build:/w -w /w swift:6.2-noble bash -c 'tar -x && swift build --build-tests -v 2>&1 | tee build.log | tail -3; grep -c "Downloaded https://download.swift.org/prebuilts/swift-syntax/602.0.0" build.log; grep -c "module-name SwiftSyntax " build.log; swift test --skip-build --skip CumulusCLITests'`
   — expect `1` (or `0` on a warm volume) for the download line and `0`
   for source compiles; `swift build --build-tests` must succeed (the
   `cumulus_cli` module error is the signal that `CumulusDataMacrosTests`
   leaked into the Linux graph) and `swift test --skip-build` must report
   every suite except `CumulusDataMacrosTests` (reference: 420 tests / 47
   suites at the time of Amendment 1, Mongo tests skipped). Paste both
   counts and the test summary in the PR body. Mongo tests skip there;
   that is fine.
10. **`bin/check`**, then the ledger tick (line 95).
11. PR body: `bin/check` result, generator-build result, the Linux
    transcript, and the four criterion corrections from Understanding
    (optional-embedded diagnostic, `BSONValueNotFound`, millisecond dates,
    reformatted expansion pin) stated plainly.
12. File the follow-up issue **"Optional `@Embedded` property: no
    compile-time diagnostic is possible without a marker"** (area:odm,
    kind:gap, complexity:low) quoting Understanding item 2's probe list
    and naming the runtime behaviour pinned here; add its box under
    "Follow-ups filed during M1" in `docs/issues/m1/README.md` in the same
    PR.

## Test Strategy

**Macro-expansion tests run on macOS only** (Amendment 1): the
`CumulusDataMacrosTests` target is declared under `#if !os(Linux)` because
its direct dependency on the `.macro` target relocates Linux's whole test
product to the host destination and breaks `CumulusCLITests`' `@testable
import cumulus_cli`. This loses nothing platform-specific: the pins are
text produced by swift-syntax's parser and BasicFormat (identical on both
toolchains — the probe's expansion diffs were byte-for-byte the same in the
container), and Linux still compiles and runs the *expanded* code through
`CumulusDataTests` (`Kitchen`), `CumulusFixturesTests` (`Note`) and the
generated app. `bin/check` runs on macOS, so the gate still executes them.

**Swift Testing everywhere — no XCTest.** `SwiftSyntaxMacrosTestSupport`'s
`assertMacroExpansion` calls `XCTFail` and is not used. The wrapper in
`Tests/CumulusDataMacrosTests/MacroTesting.swift` is the probed shape:

```swift
import SwiftSyntaxMacroExpansion   // MacroSpec lives here — import it explicitly
import SwiftSyntaxMacrosGenericTestSupport
import Testing
@testable import CumulusDataMacros // ModelMacro/EmbeddedMacro are internal

func expandsTo(
    _ source: String, _ expected: String, diagnostics: [DiagnosticSpec] = [],
    fileID: StaticString = #fileID, filePath: StaticString = #filePath,
    line: UInt = #line, column: UInt = #column
) {
    assertMacroExpansion(
        source, expandedSource: expected, diagnostics: diagnostics,
        macroSpecs: ["Model": MacroSpec(type: ModelMacro.self), "Embedded": MacroSpec(type: EmbeddedMacro.self)],
        indentationWidth: .spaces(4),
        failureHandler: { spec in
            Issue.record(
                Comment(rawValue: spec.message),
                sourceLocation: SourceLocation(
                    fileID: spec.location.fileID, filePath: spec.location.filePath,
                    line: spec.location.line, column: spec.location.column))
        },
        fileID: fileID, filePath: filePath, line: line, column: column)
}
```

`assertMacroExpansion`'s location parameters are `StaticString`/`UInt`, so
the wrapper forwards its own defaults rather than a Swift Testing
`SourceLocation`; failures are reported at the `expandsTo` call line with
the tool's diff (verified: a wrong pin produced `✘ … Issue recorded ↳ Macro
expansion did not produce the expected expanded source` with `-`/`+` lines).
Pins are the tool's **formatted** text: 4-space indent, a blank line
between members, and `static var collection: String {` / `"categories"` /
`}` on three lines — cosmetically unlike ADR 0013's one-line listing, same
declarations. Suites and cases:

- `@Suite("@Model expansion")` — `categoryExpandsAsInADR0013` (the ADR's
  `Category`, all five members, `\Category.x` comparisons, one
  `_cumulusEmbeddedFieldPath` line per non-id non-optional property);
  `publicStructGetsPublicMembers`; `letPropertiesAreStored`;
  `optionalWithDefaultDecodesIfPresentThenDefaults`; `computedAndStaticAreSkipped`.
- `@Suite("@Model diagnostics")` — `refusesAMissingID` (`Thing`, node =
  name token: line 2, column 8 for the issue's layout), `refusesAnOptionalID`,
  `refusesAClass` (line 1, column 1), `refusesANonLiteralCollectionName`,
  `refusesAnUnreadableProperty` (`var x = Status.draft` → line of the
  binding; and `var y = -1`). Each asserts the expansion is the unchanged
  source (no extension emitted).
- `@Suite("@Embedded expansion")` — `typographyExpandsWithFieldKeyPaths`
  (literal-inferred `String`/`Double` types, the `paths +=` composition
  lines); `idIsNotRenamed`; `@Suite("@Embedded diagnostics")` —
  `refusesAnEnum`, `refusesAnUnreadableProperty`.

**`CumulusDataTests` / `@Suite("@Model at runtime")`** with a private
`Kitchen` model covering `String`, `String?`, `Int`, `Double`, `Bool`,
`Date`, `ObjectID`, `[ObjectID]`, a `String`-raw enum, `@Embedded
Typography` (with a nested `@Embedded Nested`), and `SafeHTML`:
`memberwiseInitializerSurvives`; `fieldPathTable` (parameterised: every
stored property, `\.id` → `"_id"`, `\.typography.headingFont`,
`\.typography.nested.depth`, `\.tagIDs.count` → `nil`, and
`\.optionalTypography?.headingFont` → `nil` — the pinned runtime half of
Understanding item 2); `roundTripsThroughBSON` (whole-second `Date`;
also `doc["_id"] is ObjectId`, `doc["id"] == nil`, `nil` optional → key
absent, `SafeHTML` stored as `String`); `appliesDefaultsToMissingKeys`
(top-level and inside the embedded document); `missingOptionalIsNil`;
`missingRequiredKeyNamesTheKey` — BSONDecoder: `#expect(throws:
(any Error).self)` plus `String(describing:).contains("\"name\"")`;
JSONDecoder: `DecodingError.keyNotFound` with `key.stringValue == "name"`.
Rewritten `ModelTests`: `defaultCollectionNamesArePluralized` keeps its
assertions via a manual conformance — not a regression, the protocol grew a
requirement the ADR specifies.

**`CumulusViewTests` / `SafeHTMLTests`** — `encodesAsABareString` (JSON
`"<em>x</em>"`) and `decodesAsTrusted` (round trip equals
`SafeHTML(trusted:)`).

**`CumulusFixturesTests` / `FixtureModelTests`** (real Mongo, skipping via
`TestDatabase.isReachable()` exactly as today): `collectionNameIsDeclared`
(`"notes"`); `roundTripsThroughItsCollection` — `insertEncoded`, then
`findOne(["_id": note.id], as: Note.self) == note`;
`decodesAHandInsertedDocumentMissingDefaultedFields` — insert a raw
`Document` without `pinned` and without `author.handle`, decode, expect
`false`/`nil`. Existing template/app fixture tests change only in `Note`'s
initializer arguments; rendered HTML is unchanged.

**`CumulusCLITests`** — `generatesTheTree` (tree entry) and the
`CUMULUS_GENERATOR_BUILD=1` nested build (unchanged test, now exercising
the macro in the generated app).

No golden files change: `CumulusTemplates` and the compiler are untouched,
and `CumulusViewTests/CompiledGoldens/Models.swift` keeps its own `Post`.

## Non-Goals

- **No query builder, predicates, `Query<M>`, terminals, `insert`,
  `byID()`, `Index`, `req.db`, `Database` wrapper** — #103/#104/#106.
  `public typealias Database = MongoDatabase` stays as is.
- **No dirty-tracking storage, `_changes`, snapshots** (ADR 0013 §11) and
  no stored properties of any kind from the macro (it is extension-only).
- **No `@ID`, `@References`, `@Timestamps`, `@Field` markers** (§5, §7);
  no per-property attributes at all.
- **No paths into array elements or through optional chaining**; do not
  try to "fix" `fieldPath(\.t?.x) == nil` — it is the pinned behaviour.
- **No member macro, no peer macro, no `#externalMacro` for anything but
  the two extension macros.** No `swift-macro-testing` or any other new
  dependency for tests; no `SwiftSyntaxMacrosTestSupport` (XCTest).
- **Do not remove the M0 `collection` default or `Inflector`** — dead-ish
  under the macro but out of scope; a maintainer may file its removal.
- **Do not wire the generated app's `Note` into a page or route**, and do
  not add `app.cumulus.models` registration (#106).
- **Do not edit ADR 0013** for the optional-embedded finding (accepted
  records are never edited; the follow-up issue carries it), and do not
  edit `docs/PRD.md`'s dependency sentence — the ADR chose CLAUDE.md as
  the place that line lives.
- **Do not pin `from:`/`upToNextMajor` or a prerelease** of swift-syntax;
  do not add `--disable-experimental-prebuilts` anywhere.
- **Do not support `class`/`enum`/`actor` models**, generic structs,
  property wrappers, or `Optional<T>` embedded values; do not infer types
  from non-literal initializers (`Foo()`, `.case`, `-1`) — annotate.
- **No bench work** — #110 measures this macro against #26's baseline.
- **Do not extract `TestDatabase` into shared test support** (only one
  Mongo-touching test target still).
- **Do not restructure the package to make `CumulusDataMacrosTests` build
  on Linux** (no test-only intermediate library, no splitting the CLI
  tests, no `--build-system` flags in `bin/check`): the `#if !os(Linux)`
  guard is the decided fix; a live Linux lane for the expansion tests is a
  follow-up. Do not re-enable CI.

## Risks

- **Prebuilt availability is toolchain-specific.** 602.0.0 is served for
  `swiftlang-6.4.0.34.1` (macOS 27) and `swift-6.2.4-RELEASE` (noble,
  aarch64) today; an x86_64 runner or a toolchain bump (6.4.x point
  release, Xcode update) may fall back to compiling swift-syntax from
  source (ADR 0013 measured ≈ +16 s clean, macOS) — a slowdown, not a
  break. Step 9's counts make it visible. The macOS prebuilt is
  code-signed by Apple's package-collection certificate; nothing to do.
- **Consumer graph and CumulusView.** `CumulusData` already reaches
  `CumulusView` through `CumulusCore`; `SafeHTML: Codable` adds no edge and
  `CumulusView` stays dependency-free (Codable is stdlib). The only new
  edge is `CumulusData → CumulusDataMacros`, and macro targets are
  host-only — `Cumulus` product membership and the plugin are untouched.
  `CumulusQueue` (depends on CumulusData) is unaffected.
- **`-warnings-as-errors` on a `.macro` target.** Probed clean on both
  toolchains for the probe implementation; swift-syntax's own prebuilt
  modules are not recompiled so their warnings cannot surface. If the
  implementer's macro code trips a warning group that cannot be fixed,
  CLAUDE.md's `treatWarning(_:as:)` rule applies — not `-suppress-warnings`.
- **Model protocol change breaks hand conformances.** Only
  `Tests/CumulusDataTests/ModelTests.swift` and the fixture's `Note` conform
  today (grepped); both are in Files to Touch. The port's models (#121)
  will use the macro.
- **Expansion-buffer errors.** A user type error inside generated code
  (e.g. a non-`Codable` property type) reports as `macro expansion
  @Model:N:M` with a note at the attribute — accurate but indirect. The
  ADR listed "a stored property that isn't `Codable`" among diagnostics;
  the macro cannot check conformance and the issue's criteria do not ask
  for it. Mention in the PR body; no work.
- **BSONDecoder vs JSONDecoder error shapes** differ (Understanding item
  3); #104's `ModelNotFound`/error mapping should not assume
  `DecodingError`.
- **Generator nested build time** grows by the prebuilt download on a cold
  cache (~200 s first run in the ADR spike) — inside the existing
  30-minute `timeLimit`.
- **`CumulusDataMacrosTests` has no Linux lane.** Under the guard, a
  Linux-only regression in the macro implementation (e.g. a Glibc/Darwin
  difference in string handling) would surface only through the runtime
  suites, not the pins. When the package can afford it (a separate
  host-destination test product, or SwiftPM fixing the `-tool` product's
  missing modules), the guard comes off — track it with the follow-up in
  step 12 or its own chore. The disabled `.github/workflows/ci.yml` needs
  no change: its steps are plain `swift build --build-tests` /
  `swift test --skip-build` (plus `--filter CumulusCLITests` for the
  generator jobs) with no per-target list, so the guarded target simply
  does not exist on the Linux job.
- **`Package.resolved` churn in the port**: #120's generated app resolves
  cumulus by path, so it inherits the pin; nothing to do, but the PR body
  should say the port needs no manifest change.

## Complexity Assessment

**high** — the label holds: a new build-time target with a third-party
prebuilt dependency verified on two platforms, two macros whose generated
Codable/`fieldPath` must match an ADR listing byte-for-byte under
warnings-as-errors and strict concurrency, an expansion-test harness bridged
into Swift Testing, protocol changes that ripple through the fixture and
generator, and one acceptance criterion that had to be re-scoped after
proving it impossible.

## Amendment 1 (2026-09-25) — `CumulusDataMacrosTests` is macOS-only

At step 9 the implementer found that `swift build --build-tests` in
`swift:6.2-noble` fails with
`Tests/CumulusCLITests/ChildProcessTests.swift:5:18: error: no such module 'cumulus_cli'`.
Cause: a test target depending directly on a `.macro` target moves Linux's
single test product to the host ("tool") destination
(`cumulusPackageTests-tool.build`), which emits no `cumulus_cli.swiftmodule`
for the CLI tests' `@testable import`. macOS is unaffected; master builds;
dropping only `CumulusDataMacrosTests` makes Linux pass (420 tests / 47
suites, Mongo skipped). The user chose option A: declare the target only
under `#if !os(Linux)` with an explanatory comment. The Files to Touch
entry, steps 1 and 9, Test Strategy, Non-Goals and Risks above were
updated in place; the old CI workflow was checked and needs no edit.
