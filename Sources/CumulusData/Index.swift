/// One index a model declares in `static var indexes` — ascending keys in
/// declaration order, optionally unique and/or sparse.
///
/// ```swift
/// @Model("posts")
/// struct Post {
///     …
///     static var indexes: [Index<Post>] {
///         [Index(\.slug, unique: true), Index(\.status, \.publishedAt)]
///     }
/// }
/// ```
///
/// Rails analogue: `add_index :posts, :slug, unique: true` and
/// `add_index :posts, [:status, :published_at]`. The divergence (ADR 0013
/// §8): keys are KeyPaths rooted at the declaring model, resolved through
/// its generated `fieldPath(_:)`, so a misspelt or foreign field does not
/// compile; the index is identified by the name Mongo itself would give it
/// (`slug_1`, `status_1_publishedAt_1`), which is what `cumulus db prepare`
/// compares against the live collection. Only `db prepare` creates indexes.
public struct Index<M: Model>: Sendable, Equatable, CustomStringConvertible {
    /// The indexed fields' BSON paths, in declaration order.
    public let fields: [FieldPath]

    /// Whether the index rejects a second document with the same key.
    public let unique: Bool

    /// Whether documents lacking the indexed fields are left out of it.
    public let sparse: Bool

    /// An index over `keys`, ascending, in the order given — the order
    /// matters for a compound index, as in Mongo.
    ///
    /// Each KeyPath is resolved when the index is built. A KeyPath that is
    /// not a stored field (a computed property, a path into an array
    /// element or through an optional — a KeyPath *to* an optional field,
    /// like the `\.publishedAt` above, is fine) traps naming the model
    /// (ADR 0013 §2), and so do an empty key list and a field named twice —
    /// all three are programmer errors in a declaration.
    public init(_ keys: PartialKeyPath<M>..., unique: Bool = false, sparse: Bool = false) {
        guard !keys.isEmpty else {
            preconditionFailure("\(M.self).indexes: an Index needs at least one key")
        }
        let fields = keys.map { FieldPath(Predicate<M>.path($0)) }
        guard Set(fields).count == fields.count else {
            preconditionFailure(
                "\(M.self).indexes: an Index names a field twice (\(fields.map(\.string).joined(separator: ", ")))"
            )
        }
        self.fields = fields
        self.unique = unique
        self.sparse = sparse
    }

    /// The name Mongo gives an index over these keys by default: each path
    /// followed by `_1`, joined by `_` (`slug_1`,
    /// `status_1_publishedAt_1`). A hand-run `createIndex({slug: 1})` and
    /// `db prepare` therefore agree on it.
    public var name: String {
        fields.map { "\($0.string)_1" }.joined(separator: "_")
    }

    /// The key document and options as `db prepare` reports them:
    /// `{ slug: 1 } unique`.
    public var description: String {
        specification.definition
    }

    /// The model-independent form the planner compares with the live index.
    package var specification: IndexSpecification {
        IndexSpecification(
            collection: M.collection, name: name,
            keys: fields.map { IndexKey(path: $0.string, order: 1) },
            unique: unique, sparse: sparse)
    }
}
