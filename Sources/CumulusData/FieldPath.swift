/// A dotted BSON field path (`"_id"`, `"typography.headingFont"`) — what a
/// model's generated `fieldPath(_:)` resolves a KeyPath to.
///
/// Rails analogue: the column name ActiveRecord reads off the schema. Here
/// the path comes from the `@Model`/`@Embedded` declaration at compile time
/// (ADR 0013 §2), so a renamed property can never leave a stale string
/// behind.
///
/// MongoKitten also declares a `FieldPath`: a file that imports both must write
/// `CumulusData.FieldPath` (ADR 0024).
public struct FieldPath: Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    /// The path as Mongo spells it, segments joined with `.`.
    public let string: String

    /// Wraps an already-dotted path.
    public init(_ string: String) {
        self.string = string
    }

    /// The generated `fieldPath(_:)` returns its paths as literals.
    public init(stringLiteral value: String) {
        self.init(value)
    }

    /// This path followed by `other` — `"typography"` appending
    /// `"headingFont"` is `"typography.headingFont"`.
    public func appending(_ other: FieldPath) -> FieldPath {
        FieldPath(string + "." + other.string)
    }

    public var description: String { string }
}
