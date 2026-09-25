import MongoKitten

/// A document's `_id`. Rails analogue: the integer `id` primary key.
///
/// BSON's `ObjectId`, re-exported under this name so a model file needs only
/// `import CumulusData` (ADR 0013 §12).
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
/// `fieldPath(_:)`. The struct needs a stored `var id: ObjectID`, and every
/// stored property needs a type annotation or a string, integer, float or
/// Boolean literal initializer.
@attached(
    extension, conformances: Model,
    names: named(collection), named(CodingKeys), named(init(from:)), named(encode(to:)),
    named(fieldPath)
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
/// rename, plus `fieldKeyPaths`. Hold it non-optionally (see `Embedded`).
@attached(
    extension, conformances: Embedded,
    names: named(CodingKeys), named(init(from:)), named(encode(to:)), named(fieldPath),
    named(fieldKeyPaths)
)
public macro Embedded() = #externalMacro(module: "CumulusDataMacros", type: "EmbeddedMacro")
