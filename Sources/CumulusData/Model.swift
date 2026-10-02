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

    /// The indexes this model's collection should have, as an array
    /// literal of its own KeyPaths; defaults to none.
    ///
    /// ```swift
    /// static var indexes: [Index<Post>] {
    ///     [Index(\.slug, unique: true), Index(\.status, \.publishedAt)]
    /// }
    /// ```
    ///
    /// Rails analogue: `add_index :posts, :slug, unique: true` in a
    /// migration. The divergence (ADR 0013 §8): the declaration lives on
    /// the model and `cumulus db prepare` diffs it against the live
    /// collection by index name, creating what is missing — there is no
    /// ordered migration file. Declaring an index creates nothing at boot;
    /// register the model in `app.cumulus.models` and run `db prepare`.
    static var indexes: [Index<Self>] { get }
}

extension Model {
    public static var collection: String {
        Inflector.pluralize(String(describing: Self.self).lowercased())
    }

    public static var indexes: [Index<Self>] { [] }
}
