/// One index a model declares in `static var indexes` — ascending keys in
/// declaration order, optionally unique and/or sparse, or a text index over
/// string fields (`.text(_:weights:)`, ADR 0016).
///
/// ```swift
/// @Model("posts")
/// struct Post {
///     …
///     static var indexes: [Index<Post>] {
///         [
///             Index(\.slug, unique: true), Index(\.status, \.publishedAt),
///             .text(\.title, \.subtitle, \.bodyPlain, weights: [\.title: 10, \.subtitle: 5]),
///         ]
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
    /// Whether string keys compare ignoring case — the collation
    /// `{locale: "en", strength: 2}` (ADR 0056 §1).
    public let caseInsensitive: Bool

    /// Ascending, or text with the declared weights.
    package let kind: IndexKind

    /// The TTL, in seconds after the indexed date, after which the server
    /// removes a document; `nil` for an index that removes nothing. Only
    /// the framework declares one (``expiring(_:afterSeconds:)``).
    package private(set) var expireAfterSeconds: Int? = nil

    /// An index over `keys`, ascending, in the order given — the order
    /// matters for a compound index, as in Mongo.
    ///
    /// Each KeyPath is resolved when the index is built. A KeyPath that is
    /// not a stored field (a computed property, a path into an array
    /// element or through an optional — a KeyPath *to* an optional field,
    /// like the `\.publishedAt` above, is fine) traps (ADR 0013 §2), and so
    /// do an empty key list and a field named twice — all three are
    /// programmer errors in a declaration. A debug build prints a message
    /// naming the model first; a release build stops without one (ADR 0021).
    ///
    /// `caseInsensitive: true` creates the index with the collation
    /// `{locale: "en", strength: 2}`, which compares strings ignoring case
    /// but not accents: with `unique`, "VIP" and "vip" collide while each
    /// keeps the case it was stored in. Pair it with
    /// `.unique(\.name, caseSensitive: false)`. Rails analogue: the index
    /// behind `uniqueness: { case_sensitive: false }` (ADR 0056 §1).
    public init(
        _ keys: PartialKeyPath<M>..., unique: Bool = false, sparse: Bool = false,
        caseInsensitive: Bool = false
    ) {
        guard !keys.isEmpty else {
            preconditionFailure("\(M.self).indexes: an Index needs at least one key")
        }
        let fields = keys.map { FieldPath(Condition<M>.path($0)) }
        guard Set(fields).count == fields.count else {
            preconditionFailure(
                "\(M.self).indexes: an Index names a field twice (\(fields.map(\.string).joined(separator: ", ")))"
            )
        }
        self.fields = fields
        self.unique = unique
        self.sparse = sparse
        self.caseInsensitive = caseInsensitive
        self.kind = .ascending
    }

    /// A text index; never unique or sparse.
    private init(fields: [FieldPath], kind: IndexKind) {
        self.fields = fields
        self.unique = false
        self.sparse = false
        self.caseInsensitive = false
        self.kind = kind
    }

    /// A text index over `fields` — what `Query.text(_:)` searches. Each
    /// field weighs 1 unless `weights` says otherwise; a match in a field
    /// of weight 10 counts ten times one of weight 1. It is created with
    /// `default_language: "english"` (Mongo's English stemmer) and named as
    /// Mongo would name it: `title_text_subtitle_text_bodyPlain_text`.
    ///
    /// ```swift
    /// .text(\.title, \.subtitle, \.bodyPlain, weights: [\.title: 10, \.subtitle: 5])
    /// ```
    ///
    /// Rails analogue: an FTS5 virtual table (`posts_fts`) or `pg_search`'s
    /// `pg_search_scope :search, against: { title: "A", body: "B" }`. The
    /// divergence (ADR 0016): it is declared beside the model's other
    /// indexes and created only by `cumulus db prepare`; Mongo allows one
    /// text index per collection, so a second text declaration on the same
    /// collection — on this model or another sharing it — is a declaration
    /// conflict `db prepare` refuses before writing anything.
    ///
    /// Fields resolve as `Index.init`'s keys do (ADR 0013 §2). An empty
    /// field list, a field named twice, a weight on a field not listed, and
    /// a weight below 1 each trap — programmer errors in a declaration. A
    /// debug build prints a message naming the model first; a release build
    /// stops without one (ADR 0021). Mongo accepts weights below 100,000; a
    /// larger one is refused at create time and reported by `db prepare` as
    /// an `error` line.
    public static func text(
        _ fields: PartialKeyPath<M>..., weights: [PartialKeyPath<M>: Int] = [:]
    ) -> Index<M> {
        guard !fields.isEmpty else {
            preconditionFailure("\(M.self).indexes: a text index needs at least one field")
        }
        let paths = fields.map { FieldPath(Condition<M>.path($0)) }
        guard Set(paths).count == paths.count else {
            preconditionFailure(
                "\(M.self).indexes: a text index names a field twice (\(paths.map(\.string).joined(separator: ", ")))"
            )
        }
        var resolved: [FieldPath: Int] = [:]
        for (keyPath, weight) in weights {
            let path = FieldPath(Condition<M>.path(keyPath))
            guard paths.contains(path) else {
                preconditionFailure(
                    "\(M.self).indexes: a text index weights a field it does not index (\(path.string))")
            }
            guard weight >= 1 else {
                preconditionFailure(
                    "\(M.self).indexes: a text weight must be at least 1 (\(path.string): \(weight))")
            }
            resolved[path] = weight
        }
        return Index(fields: paths, kind: .text(weights: resolved))
    }

    /// An ascending index on one date field with a TTL: the server removes a
    /// document `seconds` after the date it holds (`0`: at that date). Mongo
    /// names it as it names `Index(key)`. `package`, not public (ADR 0070
    /// decision 6): its one user is `RateLimit`'s `cumulus_rate_limits`.
    ///
    /// Rails analogue: none in Active Record; Solid Cache expires its rows
    /// with a background job instead.
    package static func expiring(_ key: PartialKeyPath<M>, afterSeconds seconds: Int) -> Index<M> {
        var index = Index(key)
        index.expireAfterSeconds = seconds
        return index
    }

    /// The name Mongo gives an index over these keys by default: each path
    /// followed by `_1`, joined by `_` (`slug_1`,
    /// `status_1_publishedAt_1`) — or, for a text index, by `_text`
    /// (`title_text_bodyPlain_text`). A hand-run `createIndex({slug: 1})` and
    /// `db prepare` therefore agree on it.
    public var name: String {
        switch kind {
        case .ascending: fields.map { "\($0.string)_1" }.joined(separator: "_")
        case .text: fields.map { "\($0.string)_text" }.joined(separator: "_")
        }
    }

    /// The key document and options as `db prepare` reports them:
    /// `{ slug: 1 } unique`, or `text { body: 1, title: 10 } in english`.
    public var description: String {
        specification.definition
    }

    /// The model-independent form the planner compares with the live index.
    package var specification: IndexSpecification {
        switch kind {
        case .ascending:
            return IndexSpecification(
                collection: M.collection, name: name,
                keys: fields.map { IndexKey(path: $0.string, order: 1) },
                unique: unique, sparse: sparse, caseInsensitive: caseInsensitive,
                expireAfterSeconds: expireAfterSeconds)
        case .text(let weights):
            var all: [String: Int] = [:]
            for field in fields { all[field.string] = weights[field] ?? 1 }
            return IndexSpecification(
                collection: M.collection, name: name, keys: TextIndexSettings.keys, unique: false,
                sparse: false,
                text: TextIndexSettings(
                    fields: fields.map(\.string), weights: all, defaultLanguage: "english",
                    languageOverride: "language"))
        }
    }
}

/// What kind of index a declaration is. Unweighted text fields are absent
/// from `weights` (they weigh 1).
package enum IndexKind: Hashable, Sendable {
    case ascending
    case text(weights: [FieldPath: Int])
}
