import MongoKitten

extension Model {
    /// Inserts this document into its collection, verbatim. Rails analogue:
    /// `Post.insert!(attributes)`: nothing around the write runs (ADR 0013
    /// §11, ADR 0026 §1), and `createdAt`/`updatedAt` are written exactly as
    /// given, never stamped (ADR 0013 §7). It is the path for imports and
    /// seeds; `create(on:)` is the one that stamps timestamps. Inserting the
    /// same `id` twice is a duplicate key.
    ///
    /// - Throws: ``InsertFailed`` when the server refuses the document, for
    ///   example a duplicate `_id` or unique-index key (code 11000).
    public func insert(on db: Database) async throws {
        let reply = try await db.run { try await $0[Self.collection].insertEncoded(self) }
        try Self.throwIfRefused(reply)
    }

    /// Inserts every document in one command, in order, verbatim. Rails
    /// analogue: `Post.insert_all!(rows)` — which raises on a duplicate
    /// rather than skipping it — and like it, nothing around the write runs
    /// and timestamps are carried as given (ADR 0013 §11); `create(on:)` is
    /// the stamping path. An empty array does nothing.
    ///
    /// Inserts stop at the first refused document: everything before it is
    /// written and stays written, nothing after it is attempted, and the
    /// thrown error reports that one document.
    ///
    /// - Throws: ``InsertFailed`` naming the first refused document.
    public static func insert(_ models: [Self], on db: Database) async throws {
        guard !models.isEmpty else { return }
        // Not the driver's `insertManyEncoded`: it slows down with the square
        // of the count (#701, `Document.init(array:)`).
        var insert: Document = ["insert": collection]
        insert["documents"] = Document(array: try models.map { try BSONEncoder().encode($0) })
        let command = insert
        let reply = try await db.run { mongo in
            let connection = try await mongo.pool.next(for: .writable)
            return try await connection.executeCodable(
                command, decodeAs: InsertReply.self, namespace: mongo.commandNamespace,
                sessionId: mongo.sessionId ?? connection.implicitSessionId, logMetadata: mongo.logMetadata,
                traceLabel: "Insert<\(collection)>")
        }
        guard reply.ok == 1 else { throw reply }
        try throwIfRefused(reply)
    }

    /// The driver throws only when `ok != 1`; a refused document comes back
    /// as `writeErrors` on an `ok: 1` reply, so look there. The reply's
    /// `writeConcernError` is deliberately not read: Cumulus sends no write
    /// concern, so the server cannot report one. Surface it here when a write
    /// concern becomes configurable.
    static func throwIfRefused(_ reply: InsertReply) throws {
        guard let errors = reply.writeErrors, !errors.isEmpty else { return }
        throw InsertFailed<Self>(
            failures: errors.map { .init(index: $0.index, code: $0.code, message: $0.message) })
    }
}
