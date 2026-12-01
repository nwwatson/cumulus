import MongoKitten

extension Model {
    /// Writes this model as a new document, stamping `createdAt` and
    /// `updatedAt` with the database clock's current instant first (ADR 0026
    /// §1, §8). Rails analogue: `post.save!` on a new record, or
    /// `Post.create!`.
    ///
    /// ```swift
    /// var post = Post(id: ObjectID(), title: draft.title, …)
    /// try await post.create(on: req.db)
    /// ```
    ///
    /// Both timestamps are set, overwriting whatever the value carried;
    /// a model without them, or that declares one as a `let` or a `Date?`,
    /// keeps it as given. The value is stamped only once the server accepts
    /// the document: when this throws, `self` is unchanged. The stored
    /// instant has millisecond precision, so a value read back can differ
    /// from this one by under 1 ms. `insert(on:)` is the path that writes a
    /// value verbatim.
    ///
    /// - Throws: ``InsertFailed`` when the server refuses the document, for
    ///   example a duplicate `_id` or unique-index key (code 11000).
    public mutating func create(on db: Database) async throws {
        let write = WriteContext(db: db, operation: .create, now: db.clock())
        // ADR 0026 §1 steps 5 (stamp) and 6 (write), on a copy so a refused
        // write leaves `self` unstamped.
        var stamped = self
        stamped.stampTimestamps(at: write.now, creating: true)
        let reply = try await db.mongo[Self.collection].insertEncoded(stamped)
        try Self.throwIfRefused(reply)
        self = stamped
    }

    /// Replaces the stored document that has this model's `_id` with this
    /// model, stamping `updatedAt` with the database clock's current instant
    /// first (ADR 0026 §1, §7, §8). Rails analogue: `post.save!` on a
    /// persisted record (Rails' `update!` is: assign, then `save!`).
    ///
    /// ```swift
    /// var post = try await Post.find(\.slug, slug, on: req.db)
    /// post.title = draft.title
    /// try await post.save(on: req.db)
    /// ```
    ///
    /// The whole document is replaced, not patched: a key the model no
    /// longer encodes — a `nil` optional, or a stored field the struct does
    /// not declare — is removed. `createdAt` is written as the model carries
    /// it, never stamped. `save` never inserts: a model whose `_id` is not
    /// stored (never created, or deleted since it was read) throws and
    /// writes nothing. A save that changes nothing succeeds.
    ///
    /// The value is stamped only once the server accepts the replacement:
    /// when this throws, `self` is unchanged. The stored instant has
    /// millisecond precision, so a value read back can differ from this one
    /// by under 1 ms.
    ///
    /// - Throws: ``UpdateFailed`` when the server refuses the replacement,
    ///   for example a unique-index key another document holds (code
    ///   11000); ``ModelNotFound`` when no document has this `_id`.
    public mutating func save(on db: Database) async throws {
        let write = WriteContext(db: db, operation: .update, now: db.clock())
        // ADR 0026 §1 steps 5 (stamp) and 6 (write), on a copy so a refused
        // write leaves `self` unstamped.
        var stamped = self
        stamped.stampTimestamps(at: write.now, creating: false)
        let reply = try await db.mongo[Self.collection].updateEncoded(where: ["_id": id], to: stamped)
        // A refused replacement also reports zero matched, so `writeErrors`
        // must be read first or a duplicate key would surface as
        // `ModelNotFound`. Not found is zero *matched*: an unchanged
        // replacement matches one and modifies none, and must succeed.
        if let refusal = reply.writeErrors?.first {
            throw UpdateFailed<Self>(id: id, code: refusal.code, message: refusal.message)
        }
        guard reply.updatableCount > 0 else { throw ModelNotFound<Self>(id: id) }
        self = stamped
    }

    /// Removes the stored document that has this model's `_id`. Rails
    /// analogue: `post.destroy`, except that nothing runs around the delete
    /// and nothing cascades (ADR 0026 §1).
    ///
    /// Deleting a document that is already gone does nothing and does not
    /// throw, so a resubmitted delete form is harmless.
    public func delete(on db: Database) async throws {
        // The reply is not read. Its count is zero for a missing document,
        // which is not an error; its `writeErrors` is deliberately ignored
        // because no refusal of a delete by `_id` could be provoked on mongod
        // 8 (capped and validated collections delete normally), and a
        // command-level failure is thrown by the driver. Surface it here if
        // one is ever found.
        _ = try await db.mongo[Self.collection].deleteOne(where: ["_id": id])
    }
}
