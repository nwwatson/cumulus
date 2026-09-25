---
title: "@Model and @Embedded macros: default-aware Codable, KeyPath→BSON field paths, `id`→`_id`"
labels: [complexity:high, area:odm, kind:feature]
depends_on: [01-design-odm-surface]
---
## Milestone & why now
M1. The port's six models (Post, Category, Tag, Identity, Page,
SiteSetting — draft 21) are the first real `Model`s; today `Model` is
`Codable & Sendable` plus a collection name. Every query in 04 needs a
KeyPath→BSON-path lookup, the importer (22) needs BSON encoding, and
SiteSetting's typography/theme groups need embedded documents. ADR 0013
(decisions 1, 2, 6) chose a macro; this issue builds it.

## App-developer API
Per ADR 0013:

```swift
@Model("categories")
struct Category {
  var id: ObjectID                 // → "_id" by convention; no @ID marker
  var name: String
  var slug: String
  var description: String?
  var position: Int = 0            // applied when a stored document lacks "position"
}

@Embedded
struct Typography { var headingFont = "Playfair Display"; var headingFontSize = 2.25 }

@Model("site_settings")
struct SiteSetting { var id: ObjectID; var name: String; var typography: Typography }

Category.fieldPath(\.slug)                  // "slug"
SiteSetting.fieldPath(\.typography.headingFont)   // "typography.headingFont"
```

The expansion for `Category` is written out in ADR 0013 ("What `@Model`
expands to"): an **extension** carrying the `Model` conformance, `static
collection`, `CodingKeys` (`id = "_id"`), `init(from:)` using
`decodeIfPresent … ?? <declared default>`, `encode(to:)`, and a
`static func fieldPath(_:)` that compares KeyPaths with `==`.

## Rails analogue / deliberate divergence
`ActiveRecord::Base` inferring columns from the schema at boot, and column
defaults. Divergence: the field set is emitted at compile time from the
struct's own declaration — no schema, no runtime reflection; declared
defaults are applied at decode time, so adding a defaulted field needs no
backfill (Rails needs a migration with `default:`).

## Acceptance Criteria
- [ ] `Package.swift` adds `swift-syntax` pinned to an exact release that
      SwiftPM serves prebuilt for the toolchain in use, and a
      `CumulusDataMacros` `.macro` target; `CumulusData` depends on it and
      stays the only target apps import. `swift build` passes on macOS and
      in a `swift:6.2-noble` container.
- [ ] `@Model("name")` expands entirely inside an extension, so the
      struct's memberwise initializer survives (a test constructs a model
      with it).
- [ ] `fieldPath(_:)` is a generated function (not a stored table — a
      `[PartialKeyPath: String]` static fails Swift 6 strict concurrency);
      it resolves every stored property, `id` → `"_id"`, and paths through
      `@Embedded` values (`\.typography.headingFont` →
      `"typography.headingFont"`) by composing with the embedded type's own
      `fieldPath`.
- [ ] Decoding a document that omits a defaulted field yields the
      declared default; omitting an optional yields `nil`; omitting a
      non-optional, non-defaulted field throws a `DecodingError` naming the
      key.
- [ ] Round trip: encode → BSON `Document` → decode yields an equal value
      for a struct exercising `String`, `String?`, `Int`, `Double`, `Bool`,
      `Date`, `ObjectID`, `[ObjectID]`, a `String`-raw-value enum, an
      `@Embedded` struct, and `SafeHTML` (as a string — CumulusView's
      `SafeHTML` gains `Codable`; its raw-ness is not persisted).
- [ ] `ObjectID` is a `public typealias` in CumulusData, so a model file
      needs only `import CumulusData`.
- [ ] Compile-time diagnostics at the offending line: a `@Model` with no
      `id: ObjectID`; `@Model` on a non-struct; an optional property whose
      type is `@Embedded` (ADR 0013 §6); a stored property without a type
      annotation or literal initializer the macro can read.
- [ ] Macro expansion tests (`assertMacroExpansion`, in a
      `CumulusDataMacrosTests` target) pin the `Category` expansion above.
- [ ] The fixture's `Note` becomes a `@Model` with `id`, one defaulted
      field and one `@Embedded` value (README growth rule: the only place
      the macro is integration-tested), and `cumulus new`'s
      `app/models/.keep` is replaced by a commented example model
      (generator test asserts it builds).

## Tests
Unit (`CumulusDataTests`): `fieldPath` table incl. embedded paths,
round-trip encoding, default/optional/missing-key decoding. Macro
expansion and diagnostic tests (`CumulusDataMacrosTests`). Mongo
integration (`CumulusFixturesTests`, skips without Mongo): insert `Note`,
read it back through MongoKitten, equal; read a hand-inserted document
missing the defaulted field.

## Out of scope
Query builder (04). Dirty-tracking storage — ADR 0013 §11 defers it to M2;
the macro emits none. Validations, callbacks, `save()` (M2). Paths into
array elements. `@References`/`@Timestamps` — dropped by ADR 0013 §5, §7.
