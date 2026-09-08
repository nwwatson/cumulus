import CumulusCore
import MongoKitten

/// Cumulus speaks MongoKitten natively; no driver abstraction layer.
public typealias Database = MongoDatabase

/// A persistable document. The @Model macro (M1) will add field metadata,
/// dirty tracking, and KeyPath→BSON path mapping on top of this protocol;
/// validations, callbacks, and scopes hang off it per docs/PRD.md §4.1.
public protocol Model: Codable, Sendable {
    /// Collection name; defaults to the pluralized, lowercased type name.
    static var collection: String { get }
}

extension Model {
    public static var collection: String {
        Inflector.pluralize(String(describing: Self.self).lowercased())
    }
}
