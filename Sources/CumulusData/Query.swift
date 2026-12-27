import MongoKitten

/// A read against one model's collection — filter, sort keys, skip and
/// limit — as a plain `Sendable` value with no connection. Build one from
/// the model (`Post.where(\.featured == true)`), refine it with `where`,
/// `text`, `sort`, `skip` and `limit`, and run it with a terminal that
/// takes the database (`all(on: req.db)`).
///
/// Rails analogue: `ActiveRecord::Relation`. A scope is a computed
/// `static var` returning a `Query` (`static var live: Query<Post> {
/// Post.where(...) }`) — never a `static let`, which would freeze `.now` at
/// first access (ADR 0013 §3). Every builder returns a new value, so a
/// scope can be refined without affecting other uses of it.
public struct Query<M: Model>: Sendable, CustomStringConvertible {
    /// Each `where` condition's fragment, in call order.
    package var conditions: [Document] = []
    /// Sort keys in priority order (`path: 1` or `path: -1`).
    package var sortDocument: Document = [:]
    /// Documents to skip, if any.
    package var skipCount: Int?
    /// Maximum documents to return, if any.
    package var limitCount: Int?
    /// The text search `text(_:)` set, if any.
    package var textSearch: TextSearch?
    /// The first thing about this query that cannot run, if any (ADR 0111,
    /// ADR 0112).
    package var problem: (any Error)?

    /// Every document in the collection. Rails analogue: `Post.all`.
    public init() {}

    /// Whether the query is known to match nothing — a blank text search
    /// (ADR 0016 §3). The terminals answer it without a server round trip.
    package var isKnownEmpty: Bool { textSearch == .blank }

    /// Throws ``UnqueryableField`` or ``InvalidQuery`` when this query cannot
    /// run. Every terminal calls it first, before the blank-search answer
    /// too, so the mistake shows on the first run whatever the search is
    /// (ADR 0111, ADR 0112).
    func checkRunnable() throws {
        if let problem { throw problem }
    }

    /// This query, carrying that `method` cannot honour its `skip` or `limit`
    /// if it has either (ADR 0046 §1, §3). An earlier problem stays.
    func refusingSkipOrLimit(for method: String) -> Query {
        guard skipCount != nil || limitCount != nil else { return self }
        return refusing(.skipOrLimit(method: method))
    }

    /// This query, unable to run for `reason` unless it already is.
    func refusing(_ reason: InvalidQuery<M>.Reason) -> Query {
        var copy = self
        copy.problem = copy.problem ?? InvalidQuery<M>(reason)
        return copy
    }

    /// The filter document sent to Mongo: `[:]` with no conditions, the one
    /// condition as is, otherwise every condition under `$and` — so two
    /// conditions on the same field never overwrite each other. A text
    /// search adds `$text: { $search: … }` as the last top-level key, beside
    /// them.
    package var filter: Document {
        var filter: Document
        switch conditions.count {
        case 0: filter = [:]
        case 1: filter = conditions[0]
        default:
            filter = ["$and": Condition<M>.array(conditions)]
        }
        if case .phrases(let search) = textSearch {
            filter["$text"] = ["$search": search] as Document
        }
        return filter
    }

    /// The filter, sort, skip and limit this query sends, for logs and for
    /// tests that need no database:
    /// `Query<Post>(filter: ["featured": true], sort: ["publishedAt": -1], skip: none, limit: 10)`.
    /// A blank text search shows as `filter: <blank text search>`, and a
    /// query that cannot run as `Query<Post>(<what is wrong>)`.
    public var description: String {
        if let problem { return "Query<\(M.self)>(<\(problem)>)" }
        let filter = isKnownEmpty ? "<blank text search>" : filter.debugDescription
        return "Query<\(M.self)>(filter: \(filter), sort: \(sortDocument.debugDescription), "
            + "skip: \(skipCount.map(String.init) ?? "none"), limit: \(limitCount.map(String.init) ?? "none"))"
    }

    /// This query narrowed to documents matching `search` in the model's
    /// text index — a filter, not an ordering: the query's own sort still
    /// applies, so `Post.byPublicationDate.text(q)` is newest-first. A
    /// later call replaces the search (Mongo allows one `$text`).
    ///
    /// ```swift
    /// var listing = Post.byPublicationDate
    /// if let q = req.query[String.self, at: "q"] { listing = listing.text(q) }
    /// ```
    ///
    /// Every whitespace-separated token is sent as a quoted phrase with its
    /// `"` removed (`swift vapor` → `"swift" "vapor"`), so every token must
    /// match and `-` is literal. Only Unicode whitespace splits: a
    /// zero-width space (U+200B) or a byte-order mark stays inside its
    /// token, as under Prose's `/\s+/`. A blank search — empty, whitespace,
    /// or only `"` — matches nothing and sends nothing: `all`/`first`/`count`/
    /// `exists` return `[]`/`nil`/`0`/`false`, and `find` throws
    /// `ModelNotFound` whose filter omits the search. `$text` cannot sit
    /// inside `Condition.or`; `text` is a `Query` method, so an `or`-nested
    /// search does not compile.
    ///
    /// Rails analogue: Prose's `scope :search` (`search(@query)`, `none` on
    /// a blank query) chained after `by_publication_date`. Divergences (ADR
    /// 0016 §4): no relevance ordering, no prefix match on the last token,
    /// and matching uses Mongo's English stemmer.
    ///
    /// When `M.indexes` declares no text index (`Index.text`), the query
    /// throws ``InvalidQuery`` when it runs, even for a blank search, and
    /// sends nothing (ADR 0112). The check evaluates `M.indexes` on each call.
    public func text(_ search: String) -> Query {
        let hasTextIndex = M.indexes.contains {
            if case .text = $0.kind { true } else { false }
        }
        var copy = hasTextIndex ? self : refusing(.noTextIndex)
        copy.textSearch = Self.searchString(search).map(TextSearch.phrases) ?? .blank
        return copy
    }

    /// The `$search` string for `input`: each whitespace-separated token,
    /// `"` removed, wrapped in `"`, joined by one space; `nil` when no token
    /// remains (Prose's `fts_query`, without its prefix `*`).
    package static func searchString(_ input: String) -> String? {
        let tokens = input.split(whereSeparator: \.isWhitespace)
            .map { $0.filter { $0 != "\"" } }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }
        return tokens.map { "\"\($0)\"" }.joined(separator: " ")
    }

    /// This query narrowed by every one of `conditions`; repeated calls AND
    /// together. Rails analogue: `where(...)` chained onto a relation.
    public func `where`(_ conditions: Condition<M>...) -> Query {
        var copy = self
        copy.conditions += conditions.map(\.document)
        copy.problem = copy.problem ?? conditions.firstProblem()
        return copy
    }

    /// This query ordered by `keyPath`, after any sort keys already given —
    /// the first `sort` call is the primary key; sorting a key already
    /// present moves it to the end. Rails analogue:
    /// `order(:position, :title)`, one call per key.
    ///
    /// Sorting by a property that is not stored compiles, and the query then
    /// throws ``UnqueryableField`` when it runs (ADR 0111).
    public func sort<V>(_ keyPath: KeyPath<M, V>, _ direction: SortDirection = .ascending) -> Query {
        var copy = self
        do {
            copy.sortDocument[try Condition<M>.queryPath(keyPath)] =
                direction == .ascending ? Int32(1) : Int32(-1)
        } catch {
            copy.problem = copy.problem ?? error
        }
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

/// A query's text search: the `$search` string, or blank (matches nothing).
package enum TextSearch: Hashable, Sendable {
    case phrases(String)
    case blank
}

/// The direction of one sort key. Rails analogue: `order(published_at:
/// :desc)`'s `:asc`/`:desc`.
///
/// Not named `SortOrder`: Foundation declares a top-level `SortOrder` (ADR 0023).
public enum SortDirection: Sendable {
    /// Smallest first (Rails `:asc`); `nil`/missing fields sort first.
    case ascending
    /// Largest first (Rails `:desc`); `nil`/missing fields sort last.
    case descending
}
