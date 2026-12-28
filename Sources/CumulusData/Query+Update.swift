import MongoKitten

extension Query {
    /// Applies `first` and every one of `rest` to each document this query
    /// matches, in one `updateMany`, and returns how many documents
    /// **matched**. Rails analogue: `relation.update_all(attr: value)`.
    ///
    /// ```swift
    /// let claimed = try await Post.where(\.id == id, \.subscribersNotifiedAt == nil)
    ///     .updateAll(.set(\.subscribersNotifiedAt, to: Date()), on: db)
    /// if claimed == 1 {
    ///     try await queue.enqueue(SendPostNotificationsJob(postID: id))
    /// }
    /// ```
    ///
    /// The server applies the change to each matching document atomically,
    /// re-checking the filter under that document's lock, so two concurrent
    /// callers claiming the same document get 1 and 0. The count is the
    /// matched count, not the modified one: a document that already holds
    /// the value still counts.
    ///
    /// **Validations, hooks and timestamps are all skipped.** No
    /// `validations` rule, no `beforeValidation`/`beforeSave` hook runs, and
    /// `updatedAt` is **not** stamped. To move it, set it explicitly:
    /// `.set(\.updatedAt, to: now)`. When hooks must run, load the documents
    /// and `save` each one.
    ///
    /// Setting an optional field to `nil` unsets it, as `save` stores a
    /// `nil` optional. The query's filter is sent; its sort is ignored, as
    /// `count` ignores it. A query carrying `skip` or `limit` (even
    /// `skip(0)`) throws, because `updateMany` cannot honour them and would
    /// update every match; so does a change to `_id` or two changes that
    /// overlap (`\.seo` and `\.seo.title`).
    /// A blank text search returns 0 and sends nothing (ADR 0016 §3).
    ///
    /// - Throws: ``UnqueryableField`` when a condition or a change names a
    ///   field that cannot be queried, or ``InvalidQuery`` for the mistakes
    ///   above, and nothing is updated;
    ///   ``UpdateAllFailed`` when the server refuses the update for
    ///   any document, for example a duplicate key (code 11000) — even on a
    ///   unique index `indexes` declares, since no validation ran. The update
    ///   is not atomic across documents: those updated before the refused
    ///   one stay updated.
    @discardableResult
    public func updateAll(_ first: FieldUpdate<M>, _ rest: FieldUpdate<M>..., on db: Database)
        async throws -> Int
    {
        // The checks come before the blank-search short circuit, so a mistake
        // fails on its first run whatever the search is.
        try refusingSkipOrLimit(for: "updateAll").checkRunnable()
        let update = try FieldUpdate<M>.updateDocument([first] + rest)
        guard !isKnownEmpty else { return 0 }
        let reply = try await db.run { try await $0[M.collection].updateMany(where: filter, to: update) }
        // A refused update comes back as `ok: 1` with `writeErrors`, so they
        // are read before the count, as `save` does.
        if let refusal = reply.writeErrors?.first {
            throw UpdateAllFailed(query: self, code: refusal.code, message: refusal.message)
        }
        return reply.updatableCount
    }
}
