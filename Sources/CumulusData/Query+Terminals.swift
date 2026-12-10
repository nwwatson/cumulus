import MongoKitten

extension Query {
    /// Every matching document, in sort order, after `skip` and within
    /// `limit`. Rails analogue: `relation.to_a` (`Post.live.limit(10)`).
    public func all(on db: Database) async throws -> [M] {
        // A blank text search is known-empty (ADR 0016 §3); no command is
        // sent — `TextSearchIntegrationTests` proves it with a closed handle.
        guard !isKnownEmpty else { return [] }
        return try await cursor(in: db).decode(M.self).drain()
    }

    /// The first matching document in sort order, or `nil` when none
    /// matches — always `nil` for a blank text search. Any `limit` is
    /// replaced by 1. Rails analogue: `relation.first`.
    public func first(on db: Database) async throws -> M? {
        guard !isKnownEmpty else { return nil }
        return try await limit(1).cursor(in: db).decode(M.self).firstResult()
    }

    /// The first document whose `keyPath` equals `value` among this query's
    /// matches, or ``ModelNotFound`` naming the model and the whole filter
    /// (always, for a blank text search). Rails analogue:
    /// `find_by!(slug: value)` — a `find_by` without the bang is
    /// `where(\.slug == value).first(on:)`.
    public func find<V: Encodable>(_ keyPath: KeyPath<M, V>, _ value: V, on db: Database) async throws -> M {
        let narrowed = self.where(keyPath == value)
        guard let found = try await narrowed.first(on: db) else {
            throw ModelNotFound(query: narrowed)
        }
        return found
    }

    /// `find` on an optional field, matching documents that hold `value`.
    public func find<V: Encodable>(_ keyPath: KeyPath<M, V?>, _ value: V, on db: Database) async throws -> M {
        let narrowed = self.where(keyPath == value)
        guard let found = try await narrowed.first(on: db) else {
            throw ModelNotFound(query: narrowed)
        }
        return found
    }

    /// How many documents match the filter. `sort`, `skip` and `limit` are
    /// ignored, as Rails' `count` on an offset relation is used for totals.
    /// Rails analogue: `relation.count`.
    public func count(on db: Database) async throws -> Int {
        guard !isKnownEmpty else { return 0 }
        return try await db.mongo[M.collection].count(filter)
    }

    /// Whether any document matches, honouring `skip` (so
    /// `skip(offset + 10).exists(on:)` asks "is there a next page?"). Reads
    /// at most one `_id` — never a count. Rails analogue: `exists?`. A sort
    /// is sent too; on an unindexed field that makes Mongo sort the matches.
    public func exists(on db: Database) async throws -> Bool {
        guard !isKnownEmpty else { return false }
        return try await cursor(in: db).limit(1).project(["_id": 1]).firstResult() != nil
    }

    /// How many matching documents hold each value of `keyPath`, in one
    /// `$match`/`$group`/`$sum` aggregation. Only the filter applies —
    /// `sort`, `skip` and `limit` are ignored. Rails analogue:
    /// `relation.group(:author_id).count`.
    ///
    /// Group on an optional field with an optional `V` (`\.categoryID`
    /// yields a `nil` key for documents without one). Under a non-optional
    /// `V`, a document lacking the field makes decoding throw — as it would
    /// when decoding the model itself.
    public func count<V: Hashable & Decodable>(groupedBy keyPath: KeyPath<M, V>, on db: Database) async throws
        -> [V: Int]
    {
        guard !isKnownEmpty else { return [:] }
        let group = groupStage(for: keyPath)
        let rows = try await db.mongo[M.collection].buildAggregate {
            Match(where: filter)
            Group(group)
        }.decode(GroupRow<V>.self).drain()
        return Dictionary(rows.map { ($0._id, $0.count) }, uniquingKeysWith: +)
    }

    /// How many matching documents hold each element of the array field
    /// `keyPath`, in one `$match`/`$unwind`/`$group` aggregation. Only the
    /// filter applies — `sort`, `skip` and `limit` are ignored; a blank text
    /// search returns `[:]` and sends nothing. Rails analogue:
    /// `SubscriberLabeling.group(:subscriber_label_id).count` — the join
    /// table's grouped count, where the join is an id array here (ADR 0054
    /// §3).
    ///
    /// ```swift
    /// let counts = try await Subscriber.where().count(groupedByElementOf: \.labelIDs, on: db)
    /// ```
    ///
    /// A document whose array is empty or missing contributes nothing, and an
    /// element no document holds has no key, as a label without labelings
    /// has none in Rails. An element repeated inside one array counts each
    /// time it appears; `FieldUpdate.addToSet` keeps that from happening.
    public func count<E: Hashable & Decodable>(
        groupedByElementOf keyPath: KeyPath<M, [E]>, on db: Database
    ) async throws -> [E: Int] {
        guard !isKnownEmpty else { return [:] }
        let path = Condition<M>.path(keyPath)
        let rows = try await db.mongo[M.collection].buildAggregate {
            Match(where: filter)
            Unwind(fieldPath: MongoKitten.FieldPath(components: path.components(separatedBy: ".")))
            Group(["_id": "$" + path, "count": ["$sum": Int32(1)] as Document])
        }.decode(GroupRow<E>.self).drain()
        return Dictionary(rows.map { ($0._id, $0.count) }, uniquingKeysWith: +)
    }

    /// The pipeline `count(groupedBy:on:)` sends: `[{$match: filter},
    /// {$group: {_id: "$path", count: {$sum: 1}}}]`.
    package func groupPipeline<V>(for keyPath: KeyPath<M, V>) -> [Document] {
        [["$match": filter], ["$group": groupStage(for: keyPath)]]
    }

    /// The `$group` stage's body, shared by the pipeline the terminal sends
    /// and the one `groupPipeline(for:)` shows.
    private func groupStage<V>(for keyPath: KeyPath<M, V>) -> Document {
        ["_id": "$" + Condition<M>.path(keyPath), "count": ["$sum": Int32(1)] as Document]
    }

    /// Every read goes through here, so `all`, `first` and `exists` apply
    /// filter, sort, skip and limit identically.
    private func cursor(in db: Database) -> FindQueryBuilder {
        var cursor = db.mongo[M.collection].find(filter)
        if !sortDocument.isEmpty { cursor = cursor.sort(sortDocument) }
        if let skipCount { cursor = cursor.skip(skipCount) }
        if let limitCount { cursor = cursor.limit(limitCount) }
        return cursor
    }
}

/// One `$group` result row.
private struct GroupRow<V: Decodable>: Decodable {
    let _id: V
    let count: Int
}
