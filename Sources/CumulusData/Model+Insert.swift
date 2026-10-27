import MongoKitten

extension Model {
    /// Inserts this document into its collection. Rails analogue:
    /// `Post.create!(...)`, except that nothing around the write runs
    /// (ADR 0013 §11): there are no validations and no callbacks (M2), and
    /// `createdAt`/`updatedAt` are written exactly as given, never stamped
    /// (ADR 0013 §7). Inserting the same `id` twice is a duplicate key.
    ///
    /// - Throws: ``InsertFailed`` when the server refuses the document, for
    ///   example a duplicate `_id` or unique-index key (code 11000).
    public func insert(on db: Database) async throws {
        let reply = try await db.mongo[Self.collection].insertEncoded(self)
        try Self.throwIfRefused(reply)
    }

    /// Inserts every document in one command, in order. Rails analogue:
    /// `Post.insert_all(rows)` — and like it, no validations, no callbacks,
    /// timestamps carried as given (ADR 0013 §11). An empty array does
    /// nothing. Documents before a refused one are still written.
    ///
    /// - Throws: ``InsertFailed`` listing each refused document.
    public static func insert(_ models: [Self], on db: Database) async throws {
        guard !models.isEmpty else { return }
        let reply = try await db.mongo[collection].insertManyEncoded(models)
        try throwIfRefused(reply)
    }

    /// The driver throws only when `ok != 1`; a refused document comes back
    /// as `writeErrors` on an `ok: 1` reply, so look there.
    private static func throwIfRefused(_ reply: InsertReply) throws {
        guard let errors = reply.writeErrors, !errors.isEmpty else { return }
        throw InsertFailed<Self>(
            failures: errors.map { .init(index: $0.index, code: $0.code, message: $0.message) })
    }
}
