import MongoKitten

/// A read against one model's collection — filter, sort keys, skip and
/// limit — as a plain `Sendable` value with no connection. Build one from
/// the model (`Post.where(\.featured == true)`), refine it with `where`,
/// `sort`, `skip` and `limit`, and run it with a terminal that takes the
/// database (`all(on: req.db)`).
///
/// Rails analogue: `ActiveRecord::Relation`. A scope is a computed
/// `static var` returning a `Query` (`static var live: Query<Post> {
/// Post.where(...) }`) — never a `static let`, which would freeze `.now` at
/// first access (ADR 0013 §3). Every builder returns a new value, so a
/// scope can be refined without affecting other uses of it.
public struct Query<M: Model>: Sendable, CustomStringConvertible {
    /// Each `where` predicate's fragment, in call order.
    package var predicates: [Document] = []
    /// Sort keys in priority order (`path: 1` or `path: -1`).
    package var sortDocument: Document = [:]
    /// Documents to skip, if any.
    package var skipCount: Int?
    /// Maximum documents to return, if any.
    package var limitCount: Int?

    /// Every document in the collection. Rails analogue: `Post.all`.
    public init() {}

    /// The filter document sent to Mongo: `[:]` with no predicates, the one
    /// predicate as is, otherwise every predicate under `$and` — so two
    /// predicates on the same field never overwrite each other.
    package var filter: Document {
        switch predicates.count {
        case 0: return [:]
        case 1: return predicates[0]
        default:
            return ["$and": Predicate<M>.bson(predicates, at: "$and")]
        }
    }

    /// The filter, sort, skip and limit this query sends, for logs and for
    /// tests that need no database:
    /// `Query<Post>(filter: ["featured": true], sort: ["publishedAt": -1], skip: none, limit: 10)`.
    public var description: String {
        "Query<\(M.self)>(filter: \(filter.debugDescription), sort: \(sortDocument.debugDescription), "
            + "skip: \(skipCount.map(String.init) ?? "none"), limit: \(limitCount.map(String.init) ?? "none"))"
    }

    /// This query narrowed by every one of `predicates`; repeated calls AND
    /// together. Rails analogue: `where(...)` chained onto a relation.
    public func `where`(_ predicates: Predicate<M>...) -> Query {
        var copy = self
        copy.predicates += predicates.map(\.document)
        return copy
    }

    /// This query ordered by `keyPath`, after any sort keys already given —
    /// the first `sort` call is the primary key; sorting a key already
    /// present moves it to the end. Rails analogue:
    /// `order(:position, :title)`, one call per key.
    public func sort<V>(_ keyPath: KeyPath<M, V>, _ order: SortOrder = .ascending) -> Query {
        var copy = self
        copy.sortDocument[Predicate<M>.path(keyPath)] = order == .ascending ? Int32(1) : Int32(-1)
        return copy
    }

    /// This query skipping its first `count` documents; a later call
    /// replaces the count. Rails analogue: `offset(count)`.
    public func skip(_ count: Int) -> Query {
        var copy = self
        copy.skipCount = count
        return copy
    }

    /// This query returning at most `count` documents; a later call
    /// replaces the count. Rails analogue: `limit(count)`.
    public func limit(_ count: Int) -> Query {
        var copy = self
        copy.limitCount = count
        return copy
    }
}

/// The direction of one sort key. Rails analogue: `order(published_at:
/// :desc)`'s `:asc`/`:desc`.
public enum SortOrder: Sendable {
    /// Smallest first (Rails `:asc`); `nil`/missing fields sort first.
    case ascending
    /// Largest first (Rails `:desc`); `nil`/missing fields sort last.
    case descending
}
