---
title: "@Model: Codable conformance, field metadata, KeyPath→BSON path mapping, dirty-tracking storage"
labels: [complexity:high, area:odm, kind:feature, needs-adr]
depends_on: [01-design-odm-surface]
---
## Milestone & why now
M1. The port's six models (Post, Category, Tag, Identity, Page,
SiteSetting — draft 21) are the first real `Model`s; today `Model` is
`Codable & Sendable` plus a collection name. Every query in 04 needs a
KeyPath→BSON-path table, the importer (22) needs BSON encoding, and M2's
`save()` needs somewhere to record what changed. This issue is whatever
ADR 0009 (01) decided `@Model` expands to — macro or registry — for the
fields, `@ID`, and the storage; relations and timestamps are 05.

## App-developer API
Per ADR 0009. As sketched in 01:

```swift
@Model("categories")
struct Category {
  @ID var id: ObjectID
  var name: String
  var slug: String
  var description: String?
  var position: Int = 0
}

let path = Category.path(\.slug)          // "slug" — what the query builder uses
let doc  = try BSONEncoder().encode(category)
```

If ADR 0009 chose the registry, the same file has a `static let fields`
block and the criteria below read "generated" as "declared".

## Rails analogue / deliberate divergence
`ActiveRecord::Base` inferring columns from the schema at boot. Divergence:
the field table is emitted at compile time from the struct's own
declaration — there is no schema to read and no runtime reflection; a field
the struct doesn't declare cannot be queried, and the BSON document written
is exactly the struct.

## Acceptance Criteria
- [ ] A `@Model("name")` struct (or ADR 0009's form) compiles to a
      `Model` conformance with `Codable`, `Sendable`, `static collection`,
      and a KeyPath→path lookup for every stored property, including
      optionals and nested `@Embedded` paths (`\.seo.title` → `"seo.title"`).
- [ ] `@ID var id: ObjectID` maps to `_id`; a model without `@ID` is a
      compile-time diagnostic naming the struct, not a runtime failure.
- [ ] Round trip: encode → BSON `Document` → decode yields an equal value
      for a struct exercising `String`, `String?`, `Int`, `Bool`, `Date`,
      `ObjectID`, `[ObjectID]`, a `String`-raw-value enum, and `SafeHTML`
      (as a string; the type's raw-ness is not persisted).
- [ ] The dirty-tracking storage ADR 0009 reserved exists on the generated
      type, is not part of the encoded document, and has a test asserting
      it is omitted from BSON. Its *behaviour* is not implemented here.
- [ ] Default values (`var position: Int = 0`) survive decoding a document
      that omits the field.
- [ ] A property whose type is not BSON-encodable is a compile-time
      diagnostic at the property's line (macro) or an unfulfillable
      generic requirement at the registry line.
- [ ] If a macro: the macro target is a separate `CumulusDataMacros`
      target; `CumulusData` remains the only target apps import; the
      fixture's `Note` uses it and `swift build` passes on macOS and in a
      `swift:6.2-noble` container.
- [ ] `cumulus new`'s `app/models/.keep` is replaced by a commented example
      model in the chosen form (generator test asserts it builds).

## Tests
Unit (`CumulusDataTests`): path-mapping table, round-trip encoding,
default-value decoding, dirty storage excluded from BSON. Macro expansion
tests via `assertMacroExpansion` if a macro. Mongo integration
(`CumulusFixturesTests`, skips without Mongo): insert `Note`, read it back
through MongoKitten, equal.

## Out of scope
`@References`, `@Timestamps`, `@Embedded` loading semantics (05 — but the
path mapping must already handle nested paths). Query builder (04).
Validations, callbacks, `save()` (M2).
