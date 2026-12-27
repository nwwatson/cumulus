import MongoKitten

// ADR 0086: re-export the one name, so a template header can write
// `@template(image: Attachment)`; a generated file imports CumulusData but not
// CumulusCore (ADR 0051), where `Attachment` is declared.
@_exported import struct CumulusCore.Attachment
// ADR 0060: re-export the one name, so `ObjectId`'s `Hashable` conformance
// (declared in BSON, which a plain import does not pass on) reaches files that
// import only CumulusData. Swift 6.4 warns about a stored `[ObjectID: …]`
// otherwise.
@_exported import struct MongoKitten.ObjectId

/// A document's `_id`. Rails analogue: the integer `id` primary key.
///
/// BSON's `ObjectId`, re-exported under this name so a model file needs only
/// `import CumulusData` (ADR 0013 §12). The conformances (`Hashable`,
/// `Comparable`) travel with that import too, and `ObjectId` is the same type
/// (ADR 0060); write `ObjectID`.
public typealias ObjectID = ObjectId

/// Makes a struct a persisted `Model` stored in `collection`.
///
/// ```swift
/// @Model("categories")
/// struct Category {
///     var id: ObjectID            // stored as "_id"
///     var name: String
///     var description: String?
///     var position: Int = 0       // applied when a document lacks the key
/// }
/// ```
///
/// Rails analogue: an `ActiveRecord::Base` subclass with `self.table_name`.
/// The divergence (ADR 0013 §1): Swift cannot read a schema or reflect on
/// properties at runtime, so the macro reads the declaration at compile time
/// and generates, in an extension (the memberwise initializer survives):
/// `collection`, `CodingKeys` with `id` → `"_id"`, an `init(from:)` that
/// applies declared defaults to missing keys, `encode(to:)`, and
/// `fieldPath(_:)` and `fieldDefaults`. The struct needs a stored `var id: ObjectID` (also
/// spelled `CumulusData.ObjectID`). `id` may carry a default
/// (`var id: ObjectID = ObjectID()`),
/// which only fills the memberwise initializer: decoding a document without
/// `_id` still throws. Every stored property needs a type annotation or a
/// string, integer, float or Boolean literal initializer, is declared one per
/// declaration (not `var a, b: Int`), and is a `var` when it has a default (a
/// `let` with an initializer cannot be decoded into).
///
/// A default is never copied into generated code: it runs as the property's
/// own initial value, and a missing key keeps it. So a default may name
/// anything the struct's own body can — a `static` declared in the body or in
/// an extension (`var x: Int = limit + 1`), or, when the struct is nested in
/// another type, that type's members (`var kind: Kind = .draft`). The
/// generated `init(from:)` does not spell property types either, so a nested
/// struct may name its enclosing type's members bare in annotations too.
///
/// Unless the struct body declares `readonlyFields`, the macro also emits
/// `static var readonlyFields: [PartialKeyPath<T>] { [] }`, so `Model` needs
/// no default for it to miss, and it always emits an unavailable instance
/// `var readonlyFields: Never` (ADR 0062). `readonlyFields` counts only when
/// declared in the struct body, as
/// `static var readonlyFields: [PartialKeyPath<T>]` (or
/// `[PartialKeyPath<Self>]`); any other spelling in the body is a `@Model`
/// error. In the model's own module, an extension that declares it, static
/// or instance, is a redeclaration error. Known limits: an extension in
/// another module, and a default in a protocol extension or a constrained
/// extension, compile and are silently unused.
///
/// When the struct declares `var createdAt: Date` or `var updatedAt: Date`
/// (either or both), the macro also emits `stampTimestamps(at:creating:)`,
/// which `create(on:)` and `save(on:)` call to set them; a `let` or a `Date?`
/// of either name is not stamped, and a struct with neither gets no method.
/// The macro reads `Date` by its spelling: when a nested struct's `Date` is
/// its enclosing type's own member, that property is not stamped either.
@attached(
    extension, conformances: Model,
    names: named(collection), named(CodingKeys), named(init(from:)), named(encode(to:)),
    named(fieldKeyPaths), named(fieldPath), named(fieldDefaults), named(init(_cumulusDefaults:)),
    named(readonlyFields), named(stampTimestamps)
)
public macro Model(_ collection: String) = #externalMacro(module: "CumulusDataMacros", type: "ModelMacro")

/// Makes a struct a sub-document a model stores inline — its fields query as
/// `\.typography.headingFont` from the parent.
///
/// ```swift
/// @Embedded
/// struct Typography {
///     var headingFont = "Playfair Display"
///     var headingFontSize = 2.25
/// }
/// ```
///
/// Rails analogue: Mongoid's `embeds_one`. Generates the same default-aware
/// Codable and `fieldPath(_:)` as `@Model`, minus the collection and the `_id`
/// rename, plus `fieldKeyPaths` and `fieldDefaults`. Hold it non-optionally (see `Embedded`).
/// Stored properties follow `@Model`'s rules: one per declaration, and a
/// default needs a `var`. As with `@Model`, the struct may be nested in
/// another type and name that type's members bare, in annotations and
/// defaults alike.
@attached(
    extension, conformances: Embedded,
    names: named(CodingKeys), named(init(from:)), named(encode(to:)), named(fieldPath),
    named(fieldKeyPaths), named(fieldDefaults), named(init(_cumulusDefaults:))
)
public macro Embedded() = #externalMacro(module: "CumulusDataMacros", type: "EmbeddedMacro")
