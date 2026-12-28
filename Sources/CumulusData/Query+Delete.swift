import MongoKitten

extension Query {
    /// Deletes every document this query matches, in one command, and
    /// returns how many the server removed. Rails analogue:
    /// `relation.delete_all`.
    ///
    /// ```swift
    /// try await PostView.where(\.postID == id).deleteAll(on: db)
    /// let swept = try await PasskeyChallenge.where(\.expiresAt < now).deleteAll(on: db)
    /// ```
    ///
    /// **Nothing else happens.** No hook runs, nothing cascades and no
    /// attached file is purged. A model that holds an `Attachment` needs a
    /// loop that deletes each document and purges its file.
    ///
    /// **A query with no conditions is refused**, unlike Rails: without a
    /// `where` condition or a text search it would empty the collection, so
    /// it throws ``DeleteAllRefused`` and sends nothing. Pass `force: true`
    /// to delete every document on purpose:
    ///
    /// ```swift
    /// try await PostView.where().deleteAll(force: true, on: db)
    /// ```
    ///
    /// On a query that has conditions `force` changes nothing: they still
    /// apply. The check is for the absence of conditions, not their breadth;
    /// a condition that happens to match every document is not refused.
    ///
    /// The query's sort is ignored, as `count` ignores it. A query carrying
    /// `skip` or `limit` (even `skip(0)`) throws, forced or not, because the
    /// server cannot honour them and would delete every match. To keep the newest few, collect the ids to delete and
    /// match them with `.in(\.id, ids)`. A blank text search returns 0 and
    /// sends nothing (ADR 0016 §3).
    ///
    /// The delete is not atomic across documents: one that starts to match
    /// after the command has passed it survives.
    ///
    /// - Parameter force: Allow a query with no conditions to delete every
    ///   document in the collection.
    /// - Throws: ``UnqueryableField`` when a condition names a field that
    ///   cannot be queried, or ``InvalidQuery`` for `skip` or `limit`, and
    ///   nothing is deleted; ``DeleteAllRefused`` for a query with no conditions, unless
    ///   `force` is true; ``DeleteAllFailed`` when the server refuses the
    ///   delete.
    @discardableResult
    public func deleteAll(force: Bool = false, on db: Database) async throws -> Int {
        // The check comes first, so a mistake fails on its first run whatever
        // the conditions and the search are.
        try refusingSkipOrLimit(for: "deleteAll").checkRunnable()
        guard force || !conditions.isEmpty || textSearch != nil else {
            throw DeleteAllRefused<M>()
        }
        guard !isKnownEmpty else { return 0 }
        let reply = try await db.run { try await $0[M.collection].deleteAll(where: filter) }
        // A filter the server cannot run comes back as `ok: 1`, `n: 0` with
        // `writeErrors` (ADR 0100 §4), so they are read before the count.
        if let refusal = reply.writeErrors?.first {
            throw DeleteAllFailed(query: self, code: refusal.code, message: refusal.message)
        }
        return reply.deletes
    }
}
