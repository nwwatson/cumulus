import Foundation
import MongoKitten

extension Query {
    /// Every matching document, in sort order, after `skip` and within
    /// `limit`. Rails analogue: `relation.to_a` (`Post.live.limit(10)`).
    public func all(on db: Database) async throws -> [M] {
        try checkRunnable()
        // A blank text search is known-empty (ADR 0016 §3); no command is
        // sent — `TextSearchIntegrationTests` proves it with a closed handle.
        guard !isKnownEmpty else { return [] }
        return try await db.run { try await cursor(in: $0).decodeRecords(M.self).drain() }
    }

    /// The first matching document in sort order, or `nil` when none
    /// matches — always `nil` for a blank text search. Any `limit` is
    /// replaced by 1. Rails analogue: `relation.first`.
    public func first(on db: Database) async throws -> M? {
        try checkRunnable()
        guard !isKnownEmpty else { return nil }
        return try await db.run { try await limit(1).cursor(in: $0).decodeRecords(M.self).firstResult() }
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
        try checkRunnable()
        guard !isKnownEmpty else { return 0 }
        return try await db.run { try await $0[M.collection].count(filter) }
    }

    /// Whether any document matches, honouring `skip` (so
    /// `skip(offset + 10).exists(on:)` asks "is there a next page?"). Reads
    /// at most one `_id` — never a count. Rails analogue: `exists?`. A sort
    /// is sent too; on an unindexed field that makes Mongo sort the matches.
    public func exists(on db: Database) async throws -> Bool {
        try checkRunnable()
        guard !isKnownEmpty else { return false }
        return try await db.run {
            try await cursor(in: $0).limit(1).project(["_id": 1]).firstResult() != nil
        }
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
        try checkRunnable()
        let group = try groupStage(for: keyPath)
        guard !isKnownEmpty else { return [:] }
        let rows = try await db.run {
            try await $0[M.collection].buildAggregate {
                Match(where: filter)
                Group(group)
            }.decode(GroupRow<V>.self).drain()
        }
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
        try checkRunnable()
        let path = try Condition<M>.queryPath(keyPath)
        guard !isKnownEmpty else { return [:] }
        let rows = try await db.run {
            try await $0[M.collection].buildAggregate {
                Match(where: filter)
                Unwind(fieldPath: MongoKitten.FieldPath(components: path.components(separatedBy: ".")))
                Group(["_id": "$" + path, "count": ["$sum": Int32(1)] as Document])
            }.decode(GroupRow<E>.self).drain()
        }
        return Dictionary(rows.map { ($0._id, $0.count) }, uniquingKeysWith: +)
    }

    /// How many matching documents fall in each UTC day or month of the date
    /// field `keyPath`, oldest first, in one `$match`/`$group`/`$sort`
    /// aggregation (ADR 0076 §1–5). Rails analogue:
    /// `relation.group("DATE(created_at)").order(...).count` (`.day`) and
    /// `group("strftime('%Y-%m', created_at)").order(...).count` (`.month`).
    ///
    /// ```swift
    /// let byDay = try await PostView.where(\.createdAt >= since)
    ///     .count(groupedBy: \.createdAt, per: .day, on: db)
    ///     .filled(from: since, through: now)
    /// ```
    ///
    /// Only the filter applies — `sort`, `skip` and `limit` are ignored — and
    /// it is the pipeline's first `$match`, so it uses the model's indexes. A
    /// blank text search returns an empty result and sends nothing. Buckets
    /// are UTC (`$dateTrunc` with `timezone: "UTC"`); a day or month no
    /// document fell in is absent until ``DateBucketCounts/filled(from:through:)``
    /// adds it. A document whose date is missing is in no bucket. The
    /// pipeline is `[{$match: filter}, {$group: {_id: {$dateTrunc: {date:
    /// "$path", unit, timezone: "UTC"}}, count: {$sum: 1}}}, {$match: {_id:
    /// {$ne: null}}}, {$sort: {_id: 1}}]`.
    ///
    /// `$dateTrunc` needs MongoDB 5.0 or later. If a document stores something
    /// other than a date in the field, the server fails the query and the
    /// driver's error is thrown.
    public func count(groupedBy keyPath: KeyPath<M, Date>, per unit: DateBucketUnit, on db: Database)
        async throws -> DateBucketCounts
    {
        try await count(groupedByDateAt: try Condition<M>.queryPath(keyPath), per: unit, on: db)
    }

    /// `count(groupedBy:per:on:)` on an optional date field: a document whose
    /// date is `nil` or missing is in no bucket — there is never a `nil`
    /// bucket. Everything else is as for a `Date` field, pipeline included.
    /// Rails analogue: `group("DATE(confirmed_at)").count`, minus the `nil`
    /// group Rails would return.
    ///
    /// ```swift
    /// let growth = try await Subscriber.confirmed
    ///     .count(groupedBy: \.confirmedAt, per: .month, on: db)
    /// ```
    ///
    /// `$dateTrunc` needs MongoDB 5.0 or later. If a document stores something
    /// other than a date in the field, the server fails the query and the
    /// driver's error is thrown.
    public func count(groupedBy keyPath: KeyPath<M, Date?>, per unit: DateBucketUnit, on db: Database)
        async throws -> DateBucketCounts
    {
        try await count(groupedByDateAt: try Condition<M>.queryPath(keyPath), per: unit, on: db)
    }

    /// How many distinct values of `keyPath` the matching documents hold, in
    /// one `$match`/`$group`/`$count` aggregation (ADR 0076 §6). `nil`, an
    /// explicit `null` and a missing field are not values. Only the filter
    /// applies — `sort`, `skip` and `limit` are ignored; a blank text search
    /// returns 0 and sends nothing. Rails analogue:
    /// `relation.distinct.count(:ip_hash)`.
    ///
    /// ```swift
    /// let uniqueViewers = try await PostView.where(\.createdAt >= since).countDistinct(\.ipHash, on: db)
    /// ```
    ///
    /// The pipeline is `[{$match: filter}, {$group: {_id: "$path"}},
    /// {$match: {_id: {$ne: null}}}, {$count: "count"}]`.
    public func countDistinct<V>(_ keyPath: KeyPath<M, V>, on db: Database) async throws -> Int {
        try checkRunnable()
        let path = try Condition<M>.queryPath(keyPath)
        guard !isKnownEmpty else { return 0 }
        let rows = try await db.run {
            try await $0[M.collection].buildAggregate {
                Match(where: filter)
                Group(distinctGroupStage(path))
                Match(where: nonNullIDStage())
                Count(to: "count")
            }.decode(CountRow.self).drain()
        }
        // `$count` emits no row at all when nothing reaches it.
        return rows.first?.count ?? 0
    }

    /// How many distinct values of `keyPath` the matching documents hold per
    /// value of `groupKey` (ADR 0076 §6). A value repeated within one group
    /// counts once; the same value in two groups counts in each. `nil`, an
    /// explicit `null` and a missing field are not values, so a group whose
    /// documents hold none has no key. Only the filter applies — `sort`,
    /// `skip` and `limit` are ignored; a blank text search returns `[:]` and
    /// sends nothing. Rails analogue:
    /// `relation.group(:post_id).distinct.count(:ip_hash)`.
    ///
    /// Group on an optional field with an optional `K`: documents whose group
    /// key is `nil` or missing are counted under a `nil` key. Under a
    /// non-optional `K`, such a document makes decoding throw, as in
    /// `count(groupedBy:on:)`, if it holds a value to count.
    ///
    /// ```swift
    /// let viewers = try await PostView.where(\.createdAt >= since)
    ///     .countDistinct(\.ipHash, groupedBy: \.postID, on: db)  // [ObjectID: Int]
    /// ```
    ///
    /// The pipeline is `[{$match: filter}, {$group: {_id: {k: {$ifNull:
    /// ["$groupPath", null]}, v: "$path"}}}, {$match: {"_id.v": {$ne:
    /// null}}}, {$group: {_id: "$_id.k", count: {$sum: 1}}}]`.
    public func countDistinct<V, K: Hashable & Decodable>(
        _ keyPath: KeyPath<M, V>, groupedBy groupKey: KeyPath<M, K>, on db: Database
    ) async throws -> [K: Int] {
        try checkRunnable()
        let path = try Condition<M>.queryPath(keyPath)
        let groupPath = try Condition<M>.queryPath(groupKey)
        guard !isKnownEmpty else { return [:] }
        let rows = try await db.run {
            try await $0[M.collection].buildAggregate {
                Match(where: filter)
                Group(distinctPairGroupStage(path, groupedBy: groupPath))
                Match(where: nonNullPairValueStage())
                Group(pairCountGroupStage())
            }.decode(GroupRow<K>.self).drain()
        }
        return Dictionary(rows.map { ($0._id, $0.count) }, uniquingKeysWith: +)
    }

    /// The pipeline `count(groupedBy:per:on:)` sends:
    /// `[{$match: filter}, {$group: {_id: {$dateTrunc: {date: "$path", unit:
    /// "day"|"month", timezone: "UTC"}}, count: {$sum: 1}}}, {$match: {_id:
    /// {$ne: null}}}, {$sort: {_id: 1}}]`.
    package func dateBucketPipeline<V>(for keyPath: KeyPath<M, V>, per unit: DateBucketUnit) throws
        -> [Document]
    {
        [
            ["$match": filter],
            ["$group": dateBucketGroupStage(try Condition<M>.queryPath(keyPath), per: unit)],
            ["$match": nonNullIDStage()],
            ["$sort": ["_id": Int32(1)] as Document],
        ]
    }

    /// The pipeline `countDistinct(_:on:)` sends: `[{$match: filter},
    /// {$group: {_id: "$path"}}, {$match: {_id: {$ne: null}}}, {$count:
    /// "count"}]`.
    package func distinctCountPipeline<V>(_ keyPath: KeyPath<M, V>) throws -> [Document] {
        [
            ["$match": filter],
            ["$group": distinctGroupStage(try Condition<M>.queryPath(keyPath))],
            ["$match": nonNullIDStage()],
            ["$count": "count"],
        ]
    }

    /// The pipeline `countDistinct(_:groupedBy:on:)` sends: `[{$match:
    /// filter}, {$group: {_id: {k: {$ifNull: ["$groupPath", null]}, v:
    /// "$path"}}}, {$match: {"_id.v": {$ne: null}}}, {$group: {_id:
    /// "$_id.k", count: {$sum: 1}}}]`.
    package func distinctCountPipeline<V, K>(_ keyPath: KeyPath<M, V>, groupedBy groupKey: KeyPath<M, K>)
        throws -> [Document]
    {
        [
            ["$match": filter],
            [
                "$group": distinctPairGroupStage(
                    try Condition<M>.queryPath(keyPath), groupedBy: try Condition<M>.queryPath(groupKey))
            ],
            ["$match": nonNullPairValueStage()],
            ["$group": pairCountGroupStage()],
        ]
    }

    /// Both date overloads: the pipeline `dateBucketPipeline(for:per:)` shows,
    /// rows in the server's order.
    private func count(groupedByDateAt path: String, per unit: DateBucketUnit, on db: Database)
        async throws -> DateBucketCounts
    {
        try checkRunnable()
        guard !isKnownEmpty else { return DateBucketCounts(unit: unit, counts: []) }
        let rows = try await db.run {
            try await $0[M.collection].buildAggregate {
                Match(where: filter)
                Group(dateBucketGroupStage(path, per: unit))
                Match(where: nonNullIDStage())
                Sort(by: "_id", direction: .ascending)
            }.decode(DateBucketRow.self).drain()
        }
        return DateBucketCounts(unit: unit, counts: rows.map { (start: $0._id, count: $0.count) })
    }

    /// `{_id: {$dateTrunc: {date: "$path", unit, timezone: "UTC"}}, count:
    /// {$sum: 1}}`, shared by the terminal and `dateBucketPipeline(for:per:)`.
    private func dateBucketGroupStage(_ path: String, per unit: DateBucketUnit) -> Document {
        let truncate: Document = [
            "date": "$" + path, "unit": DateBucketCounts.pipelineUnit(unit), "timezone": "UTC",
        ]
        return ["_id": ["$dateTrunc": truncate] as Document, "count": ["$sum": Int32(1)] as Document]
    }

    /// `{_id: "$path"}`: one row per distinct value.
    private func distinctGroupStage(_ path: String) -> Document {
        ["_id": "$" + path]
    }

    /// `{_id: {k: {$ifNull: ["$groupPath", null]}, v: "$path"}}`: one row per
    /// distinct pair. A pair leaves out a missing `k`, which would make it
    /// differ from a pair whose `k` is `null` and count the value twice.
    private func distinctPairGroupStage(_ path: String, groupedBy groupPath: String) -> Document {
        let key: Document = ["$ifNull": ["$" + groupPath, Null()] as Document]
        return ["_id": ["k": key, "v": "$" + path] as Document]
    }

    /// `{_id: "$_id.k", count: {$sum: 1}}`: the distinct pairs per group.
    private func pairCountGroupStage() -> Document {
        ["_id": "$_id.k", "count": ["$sum": Int32(1)] as Document]
    }

    /// `{_id: {$ne: null}}`: drops the group of a `nil` or missing value.
    private func nonNullIDStage() -> Document {
        ["_id": ["$ne": Null()] as Document]
    }

    /// `{"_id.v": {$ne: null}}`: drops pairs whose value is `nil` or missing.
    private func nonNullPairValueStage() -> Document {
        ["_id.v": ["$ne": Null()] as Document]
    }

    /// The pipeline `count(groupedBy:on:)` sends: `[{$match: filter},
    /// {$group: {_id: "$path", count: {$sum: 1}}}]`.
    package func groupPipeline<V>(for keyPath: KeyPath<M, V>) throws -> [Document] {
        [["$match": filter], ["$group": try groupStage(for: keyPath)]]
    }

    /// The `$group` stage's body, shared by the pipeline the terminal sends
    /// and the one `groupPipeline(for:)` shows.
    private func groupStage<V>(for keyPath: KeyPath<M, V>) throws -> Document {
        ["_id": "$" + (try Condition<M>.queryPath(keyPath)), "count": ["$sum": Int32(1)] as Document]
    }

    /// Every read goes through here, so `all`, `first`, `exists` and `pluck` apply
    /// filter, sort, skip and limit identically.
    func cursor(in mongo: MongoDatabase) -> FindQueryBuilder {
        var cursor = mongo[M.collection].find(filter)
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

/// One row of `count(groupedBy:per:on:)`: a bucket's start and its count.
private struct DateBucketRow: Decodable {
    let _id: Date
    let count: Int
}

/// The one row `$count` emits.
private struct CountRow: Decodable {
    let count: Int
}
