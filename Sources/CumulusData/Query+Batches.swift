import MongoKitten

extension Query {
    /// The documents this query matches, loaded `size` at a time, as an
    /// `AsyncSequence` of arrays. Rails analogue: `in_batches(of:)`, here
    /// yielding loaded models rather than a relation.
    ///
    /// ```swift
    /// for try await batch in Subscriber.confirmed.batches(of: 500, on: db) {   // batch: [Subscriber]
    ///     …
    /// }
    /// ```
    ///
    /// The walk is by `_id` ascending, always: the query's own sort is
    /// replaced, as Rails' `find_each` ignores `order`. Each batch is one
    /// fresh `find` — the query's filter and `_id` greater than the last one
    /// yielded, sorted by `_id`, limited to `size` — so no server cursor is
    /// held while the caller works on a batch. (An idle cursor dies after
    /// Mongo's cursor timeout; a job that sends mail per batch would then
    /// fail mid-walk and send the first batches again on retry.)
    ///
    /// A batch shorter than `size` ends the walk without another query; a
    /// batch of exactly `size` is followed by one more query, and an empty
    /// answer ends the walk without yielding an empty batch. An empty result
    /// yields no batches and does not throw. A blank text search sends
    /// nothing. Nothing is sent until iteration starts, so the sequence can
    /// be built in one place and iterated in another. Task cancellation is
    /// checked before each batch's query and throws `CancellationError`.
    ///
    /// What a change made during the walk does:
    /// - A document inserted mid-walk is yielded only if its `_id` sorts
    ///   after the last one yielded. A fresh `ObjectID` made in a later
    ///   second than that `_id` always does; one made in the same second may
    ///   sort either side, because its low bytes are random.
    /// - A document deleted before the walk reaches it is not yielded.
    /// - A document changed so that it no longer matches is not yielded, if
    ///   the walk has not reached it.
    /// - No document is ever yielded twice, so updating the documents of the
    ///   batch in hand while walking (`updateAll` on their ids) is safe.
    ///
    /// Traps when `size` is not positive, or when the query carries `skip`
    /// or `limit`, which a keyset walk cannot honour — at this call, not at
    /// the first iteration. A debug build prints a message naming the model
    /// first; a release build stops without one (ADR 0021, ADR 0046 §3).
    public func batches(of size: Int, on db: Database) -> ModelBatches<M> {
        precondition(size > 0, "\(M.self): batches(of:) needs a positive size, got \(size) (ADR 0046)")
        preconditionNoSkipOrLimit("batches")
        return ModelBatches(query: self, size: size, db: db)
    }

    /// The documents this query matches one at a time, loaded `batchSize` at
    /// a time — a flattening of ``batches(of:on:)``, whose order, mid-walk
    /// behaviour, cancellation and traps it shares. Rails analogue:
    /// `find_each(batch_size:)`, whose default of 1000 it keeps.
    ///
    /// ```swift
    /// for try await subscriber in recipients.each(on: job.db) { … }
    /// ```
    public func each(batchSize: Int = 1000, on db: Database) -> ModelEach<M> {
        ModelEach(batches: batches(of: batchSize, on: db))
    }
}

/// The batches of ``Query/batches(of:on:)``: an `AsyncSequence` of `[M]`,
/// each array one keyset page by `_id`. A `Sendable` value holding the
/// query, the size and the database; nothing is sent until iteration.
public struct ModelBatches<M: Model>: AsyncSequence, Sendable {
    /// One loaded batch.
    public typealias Element = [M]
    /// A batch's query can fail, and cancellation throws.
    public typealias Failure = any Error

    let query: Query<M>
    let size: Int
    let db: Database

    /// A fresh walk from the first document.
    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(query: query, size: size, db: db)
    }

    /// The walk's position: the last `_id` yielded.
    public struct AsyncIterator: AsyncIteratorProtocol, Sendable {
        let query: Query<M>
        let size: Int
        let db: Database
        var lastID: ObjectID?
        var finished = false

        init(query: Query<M>, size: Int, db: Database) {
            self.query = query
            self.size = size
            self.db = db
        }

        /// The next batch, or `nil` when the walk is over.
        public mutating func next() async throws -> [M]? {
            if finished { return nil }
            try Task.checkCancellation()
            var page = query
            page.sortDocument = ["_id": Int32(1)]
            page.limitCount = size
            // Appended, so `filter` puts it under `$and` beside the query's
            // own conditions and a condition on `_id` is never overwritten.
            if let lastID { page.conditions.append(["_id": ["$gt": lastID] as Document]) }
            let batch = try await page.all(on: db)
            if batch.count < size { finished = true }
            guard let last = batch.last else { return nil }
            // The server sorted the batch by `_id`; its last element is the
            // cursor. ObjectIDs are never compared in Swift.
            lastID = last.id
            return batch
        }
    }
}

/// The documents of ``Query/each(batchSize:on:)``: an `AsyncSequence` of `M`,
/// loaded in batches by ``ModelBatches``. A `Sendable` value; nothing is
/// sent until iteration.
public struct ModelEach<M: Model>: AsyncSequence, Sendable {
    /// One loaded document.
    public typealias Element = M
    /// A batch's query can fail, and cancellation throws.
    public typealias Failure = any Error

    let batches: ModelBatches<M>

    /// A fresh walk from the first document.
    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(batches: batches.makeAsyncIterator())
    }

    /// The batch in hand and the position in it.
    public struct AsyncIterator: AsyncIteratorProtocol, Sendable {
        var batches: ModelBatches<M>.AsyncIterator
        var pending: [M] = []
        var index = 0

        init(batches: ModelBatches<M>.AsyncIterator) {
            self.batches = batches
        }

        /// The next document, or `nil` when the walk is over.
        public mutating func next() async throws -> M? {
            while index == pending.count {
                guard let batch = try await batches.next() else { return nil }
                pending = batch
                index = 0
            }
            defer { index += 1 }
            return pending[index]
        }
    }
}
