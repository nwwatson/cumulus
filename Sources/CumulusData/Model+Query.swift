import MongoKitten

extension Model {
    /// Documents matching every one of `conditions`. Rails analogue:
    /// `Post.where(featured: true)`. Inside a scope body write
    /// `Post.where(...)` — a bare `where` needs backticks.
    public static func `where`(_ conditions: Condition<Self>...) -> Query<Self> {
        var query = Query<Self>()
        query.conditions = conditions.map(\.document)
        query.problem = conditions.firstProblem()
        return query
    }

    /// Every document ordered by `keyPath`. Rails analogue:
    /// `Page.order(:position)`.
    public static func sort<V>(
        _ keyPath: KeyPath<Self, V>, _ direction: SortDirection = .ascending
    ) -> Query<Self> {
        Query<Self>().sort(keyPath, direction)
    }

    /// Every document in the collection. Rails analogue: `Post.all.to_a`.
    public static func all(on db: Database) async throws -> [Self] {
        try await Query<Self>().all(on: db)
    }

    /// Some document in the collection, or `nil` when it is empty. Rails
    /// analogue: `Post.first` (without an order, Mongo's natural order).
    public static func first(on db: Database) async throws -> Self? {
        try await Query<Self>().first(on: db)
    }

    /// The document whose `keyPath` equals `value`, or ``ModelNotFound``.
    /// Rails analogue: `Post.find_by!(slug: slug)`; `find(\.id, id, on:)` is
    /// `Post.find(id)`.
    public static func find<V: Encodable>(_ keyPath: KeyPath<Self, V>, _ value: V, on db: Database)
        async throws
        -> Self
    {
        try await Query<Self>().find(keyPath, value, on: db)
    }

    /// `find` on an optional field.
    public static func find<V: Encodable>(_ keyPath: KeyPath<Self, V?>, _ value: V, on db: Database)
        async throws
        -> Self
    {
        try await Query<Self>().find(keyPath, value, on: db)
    }

    /// How many documents the collection holds. Rails analogue: `Post.count`.
    public static func count(on db: Database) async throws -> Int {
        try await Query<Self>().count(on: db)
    }
}

extension Array where Element: Model {
    /// These models keyed by `id`, for a hand-batched reference: load the
    /// referenced documents with one `where(.in(\.id, ids))` query, then
    /// look each up by id (ADR 0013 §5). A duplicate id keeps the first
    /// model. Rails analogue: what `includes(:author)` does behind the
    /// scenes — `index_by(&:id)`.
    public func byID() -> [ObjectID: Element] {
        Dictionary(map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
