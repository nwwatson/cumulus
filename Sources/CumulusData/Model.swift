import CumulusCore
import MongoKitten

/// A persistable document — what `@Model("collection")` conforms a struct
/// to. Rails analogue: `ActiveRecord::Base` (ADR 0013).
///
/// Write `@Model` rather than conforming by hand: it generates the Codable
/// (declared defaults apply to keys a stored document lacks; a `nil`
/// optional is encoded as an absent key, as synthesized Codable does), the
/// `id` → `"_id"` rename and `fieldPath(_:)`.
public protocol Model: Codable, Sendable {
    /// Collection name; defaults to the pluralized, lowercased type name.
    static var collection: String { get }

    /// The document's `_id`. `@Model` satisfies this with the struct's own
    /// `var id: ObjectID` (it refuses a struct without one), so the
    /// requirement only names the convention ADR 0013 already states; it is
    /// what `Array<M>.byID()` keys on.
    var id: ObjectID { get }

    /// The BSON path of a stored property (`\.id` → `"_id"`,
    /// `\.typography.headingFont` → `"typography.headingFont"`), or `nil`
    /// when `keyPath` is not one — a computed property, an array element, or
    /// a path through an optional (ADR 0013 §2).
    static func fieldPath(_ keyPath: PartialKeyPath<Self>) -> FieldPath?
}

extension Model {
    public static var collection: String {
        Inflector.pluralize(String(describing: Self.self).lowercased())
    }
}
