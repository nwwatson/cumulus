import CumulusData
import Foundation
import MongoKitten

/// Every driver call the queue makes on `cumulus_jobs` (ADR 0040 §4): the
/// insert, the claim, the three outcome writes, the heartbeat and the
/// release at shutdown. Package-scoped; no
/// driver type leaves this target.
///
/// Every write after the claim filters on `{ _id, claim }`, so a worker
/// whose claim was superseded (its lease expired and another worker took
/// the job) matches nothing, and each such write reports whether it matched.
package struct JobStore: Sendable {
    /// How long a claim holds a job before the ordinary claim query may take
    /// it again (ADR 0040 §4).
    package static let lease: TimeInterval = 60

    package let db: Database

    package init(db: Database) {
        self.db = db
    }

    /// One command on the least busy connection (ADR 0114).
    private func run<T>(
        isolation: isolated (any Actor)? = #isolation, _ body: (MongoCollection) async throws -> T
    ) async throws -> T {
        try await db.run { try await body($0[JobRecord.collection]) }
    }

    /// Deletes every stored job, whatever its state. Only
    /// `JobQueue.reset()` in CumulusTesting calls it (ADR 0049).
    package func removeAll() async throws {
        _ = try await run { try await $0.deleteAll(where: [:]) }
    }

    /// Writes `record` as given.
    package func insert(_ record: JobRecord) async throws {
        try await record.insert(on: db)
    }

    /// What ``claim(at:)`` throws when the document it claimed is not a job
    /// it can hand back.
    package enum ClaimError: Error, Equatable, Sendable {
        /// The claimed document does not decode as a ``JobRecord``. The
        /// claim parked it as failed with `lastError` — unless the fail
        /// write matched nothing (`parked` is `false`), because the claim had
        /// already been superseded. Either way a job was consumed: this is
        /// not "nothing claimable".
        case undecodableRecord(id: ObjectID, lastError: String, parked: Bool)
        /// The claimed document has no `ObjectID` `_id` or `claim`, so it
        /// cannot be parked. The claim's update sets `claim`, so this names
        /// a server reply the claim never expects.
        case unidentifiableClaim(String)
    }

    /// Claims the claimable job with the oldest `availableAt` at `now`, or
    /// returns `nil` when none is claimable. One atomic `findAndModify`, as
    /// ADR 0040 §4 writes it: the update moves `availableAt` past `now`, so a
    /// concurrent claimer's filter no longer matches the same document. The
    /// returned record is the updated one — `running`, `attempts`
    /// incremented, a fresh `claim`, and `availableAt` at the lease's end.
    ///
    /// A claimed document that does not decode as a ``JobRecord`` is parked
    /// as failed at `now`, naming the decoding error, so it is not claimed
    /// again after every lease; the claim then throws
    /// ``ClaimError/undecodableRecord(id:lastError:parked:)``.
    ///
    /// `now` should already be a whole BSON millisecond
    /// (`snappedToBSONMillisecond`), so the returned instants reload equal.
    ///
    /// `QueueSoakTests.claimUsesTheSparseIndexAmongFailedJobs` explains a
    /// hand copy of this query (filter, sort, update): change both together,
    /// or that test keeps passing on the old query.
    package func claim(at now: Date) async throws -> JobRecord? {
        let reply = try await run {
            try await $0.findOneAndUpdate(
                where: ["availableAt": ["$lte": now] as Document],
                to: [
                    "$set": [
                        "state": JobRecord.State.running.rawValue,
                        "availableAt": now.addingTimeInterval(Self.lease),
                        "claim": ObjectID(),
                    ] as Document,
                    "$inc": ["attempts": 1] as Document,
                ],
                returnValue: .modified
            )
            .sort(["availableAt": 1] as Document)
            .execute()
        }
        guard let document = reply.value else { return nil }
        do {
            return try BSONDecoder().decode(JobRecord.self, from: document)
        } catch {
            guard let id = document["_id"] as? ObjectID, let claim = document["claim"] as? ObjectID else {
                throw ClaimError.unidentifiableClaim(
                    "claimed document has no ObjectID _id or claim; it does not decode either: \(error)")
            }
            let lastError = "stored job does not decode: \(error)"
            let parked = try await fail(id: id, claim: claim, failedAt: now, lastError: lastError)
            throw ClaimError.undecodableRecord(id: id, lastError: lastError, parked: parked)
        }
    }

    /// The stored jobs named `name` whose state is `ready`, oldest
    /// `availableAt` first, then `enqueuedAt`, then `id`. Package-scoped:
    /// the test call `enqueued(_:)` of ADR 0040 §9 reads through it.
    package func ready(named name: String) async throws -> [JobRecord] {
        try await JobRecord.where(\.name == name, \.state == .ready)
            .sort(\.availableAt).sort(\.enqueuedAt).sort(\.id).all(on: db)
    }

    /// Success: deletes the job. Returns whether `claim` still held it.
    package func succeed(id: ObjectID, claim: ObjectID) async throws -> Bool {
        let reply = try await run {
            try await $0.deleteOne(where: ["_id": id, "claim": claim])
        }
        return reply.deletes == 1
    }

    /// Retry: the job is `ready` again from `availableAt`, with `lastError`.
    /// Returns whether `claim` still held it.
    package func retry(id: ObjectID, claim: ObjectID, availableAt: Date, lastError: String) async throws
        -> Bool
    {
        let reply = try await run {
            try await $0.updateOne(
                where: ["_id": id, "claim": claim],
                to: [
                    "$set": [
                        "state": JobRecord.State.ready.rawValue,
                        "availableAt": availableAt,
                        "lastError": lastError,
                    ] as Document,
                    "$unset": ["claim": ""] as Document,
                ])
        }
        return reply.updatableCount == 1
    }

    /// Heartbeat: renews a running job's lease to `availableAt`, so no other
    /// worker claims it while it runs. Returns whether `claim` still held
    /// it; `false` means the lease had already expired and another worker
    /// took the job.
    package func heartbeat(id: ObjectID, claim: ObjectID, availableAt: Date) async throws -> Bool {
        let reply = try await run {
            try await $0.updateOne(
                where: ["_id": id, "claim": claim],
                to: ["$set": ["availableAt": availableAt] as Document])
        }
        return reply.updatableCount == 1
    }

    /// Release at shutdown: the job is `ready` again from `availableAt`,
    /// unclaimed, and with the claim's attempt taken back, so a deploy does
    /// not use up its retries (ADR 0040 §7). Returns whether `claim` still
    /// held it.
    package func release(id: ObjectID, claim: ObjectID, availableAt: Date) async throws -> Bool {
        let reply = try await run {
            try await $0.updateOne(
                where: ["_id": id, "claim": claim],
                to: [
                    "$set": [
                        "state": JobRecord.State.ready.rawValue,
                        "availableAt": availableAt,
                    ] as Document,
                    "$unset": ["claim": ""] as Document,
                    "$inc": ["attempts": -1] as Document,
                ])
        }
        return reply.updatableCount == 1
    }

    /// Fail: the job is parked as `failed` with `failedAt` and `lastError`,
    /// and without `availableAt`, so no claim ever finds it again. Returns
    /// whether `claim` still held it.
    package func fail(id: ObjectID, claim: ObjectID, failedAt: Date, lastError: String) async throws -> Bool {
        let reply = try await run {
            try await $0.updateOne(
                where: ["_id": id, "claim": claim],
                to: [
                    "$set": [
                        "state": JobRecord.State.failed.rawValue,
                        "failedAt": failedAt,
                        "lastError": lastError,
                    ] as Document,
                    "$unset": ["availableAt": "", "claim": ""] as Document,
                ])
        }
        return reply.updatableCount == 1
    }
}
