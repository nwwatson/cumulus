import MongoKitten

extension Query {
    /// The first document this query matches, or — when none does — the
    /// one `make` builds, inserted and returned. Rails analogue:
    /// `where(...).first_or_create!`, the idiom of `db/seeds.rb` (ADR 0025
    /// §2):
    ///
    /// ```swift
    /// let swift = try await Category.where(\.slug == "swift").firstOrInsert(on: db) {
    ///     Category(name: "Swift", slug: "swift")
    /// }
    /// ```
    ///
    /// A matching document is returned **untouched** and `make` is not
    /// called, so running the same seeds twice changes no collection's
    /// count. It never updates: editing the closure does not rewrite a
    /// document already stored — drop the database (or the document) to
    /// pick the change up. Updates are M2's `save`.
    ///
    /// Rails copies the `where` attributes into the new record; a KeyPath
    /// predicate cannot be applied to a value, so instead the inserted
    /// document is checked against this query (restricted to its `_id`,
    /// ignoring `sort`, `skip` and `limit`). A document that does not match
    /// would be inserted again on every run, so that throws.
    ///
    /// Not transactional: a concurrent writer can insert between the find
    /// and the insert. Declare a unique index on the natural key (`db
    /// prepare`) as the backstop; a duplicate then throws ``InsertFailed``.
    ///
    /// - Throws: ``SeedMismatch`` when the inserted document does not match
    ///   this query — it is already written when this throws;
    ///   ``InsertFailed`` when the server refuses the insert; whatever
    ///   `make` throws, with nothing written.
    public func firstOrInsert(on db: Database, _ make: () throws -> M) async throws -> M {
        if let found = try await first(on: db) {
            return found
        }
        let made = try make()
        try await made.insert(on: db)
        // `\.id` is not spelled here: nothing resolves a KeyPath through the
        // `Model.id` requirement, so the `_id` fragment is appended raw.
        // `count` ignores sort, skip and limit, so a `skip` on the query
        // cannot make the check miss the document just written.
        var inserted = self
        inserted.conditions.append(["_id": made.id])
        guard try await inserted.count(on: db) > 0 else {
            throw SeedMismatch(query: self, id: made.id)
        }
        return made
    }
}

/// `firstOrInsert(on:_:)` inserted a document its own query does not
/// match. The document **is** written; because the query still finds
/// nothing, every re-run would insert another, so the seed must be fixed
/// (and the stray document removed by hand, or the database dropped).
///
/// Rails has no equivalent: `first_or_create!` copies the `where`
/// attributes into the new record, which Swift cannot do with a KeyPath
/// predicate (ADR 0025 §2).
public struct SeedMismatch<M: Model>: Error, Sendable, CustomStringConvertible {
    /// The query's filter, rendered as ``ModelNotFound`` renders it
    /// (`["slug": "hello"]`).
    public let filter: String
    /// The `_id` of the document that was inserted.
    public let id: ObjectID

    package init(query: Query<M>, id: ObjectID) {
        self.filter = query.filter.debugDescription
        self.id = id
    }

    /// `firstOrInsert inserted Post _id …, which does not match ["slug": "hello"]; …`.
    public var description: String {
        "firstOrInsert inserted \(M.self) _id \(id.hexString), which does not match \(filter); "
            + "the document is written, and every re-run will insert another. "
            + "Make the closure build a document the query matches."
    }
}
