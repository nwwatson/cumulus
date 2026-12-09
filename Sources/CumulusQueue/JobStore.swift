import CumulusData
import Foundation
import MongoKitten

/// Every driver call the queue makes on `cumulus_jobs` (ADR 0040 §4): the
/// insert, the claim, and the three outcome writes. Package-scoped; no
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

    private var collection: MongoCollection {
        db.mongo[JobRecord.collection]
    }

    /// Writes `record` as given.
    package func insert(_ record: JobRecord) async throws {
        try await record.insert(on: db)
    }

    /// Claims the claimable job with the oldest `availableAt` at `now`, or
    /// returns `nil` when none is claimable. One atomic `findAndModify`, as
    /// ADR 0040 §4 writes it: the update moves `availableAt` past `now`, so a
    /// concurrent claimer's filter no longer matches the same document. The
    /// returned record is the updated one — `running`, `attempts`
    /// incremented, a fresh `claim`, and `availableAt` at the lease's end.
    ///
    /// `now` should already be a whole BSON millisecond
    /// (`snappedToBSONMillisecond`), so the returned instants reload equal.
    package func claim(at now: Date) async throws -> JobRecord? {
        try await collection.findOneAndUpdate(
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
        .decode(JobRecord.self)
    }

    /// Success: deletes the job. Returns whether `claim` still held it.
    package func succeed(id: ObjectID, claim: ObjectID) async throws -> Bool {
        let reply = try await collection.deleteOne(where: ["_id": id, "claim": claim])
        return reply.deletes == 1
    }

    /// Retry: the job is `ready` again from `availableAt`, with `lastError`.
    /// Returns whether `claim` still held it.
    package func retry(id: ObjectID, claim: ObjectID, availableAt: Date, lastError: String) async throws
        -> Bool
    {
        let reply = try await collection.updateOne(
            where: ["_id": id, "claim": claim],
            to: [
                "$set": [
                    "state": JobRecord.State.ready.rawValue,
                    "availableAt": availableAt,
                    "lastError": lastError,
                ] as Document,
                "$unset": ["claim": ""] as Document,
            ])
        return reply.updatableCount == 1
    }

    /// Fail: the job is parked as `failed` with `failedAt` and `lastError`,
    /// and without `availableAt`, so no claim ever finds it again. Returns
    /// whether `claim` still held it.
    package func fail(id: ObjectID, claim: ObjectID, failedAt: Date, lastError: String) async throws -> Bool {
        let reply = try await collection.updateOne(
            where: ["_id": id, "claim": claim],
            to: [
                "$set": [
                    "state": JobRecord.State.failed.rawValue,
                    "failedAt": failedAt,
                    "lastError": lastError,
                ] as Document,
                "$unset": ["availableAt": "", "claim": ""] as Document,
            ])
        return reply.updatableCount == 1
    }
}
