import CumulusData
import Foundation
import MongoKitten

/// Every driver call the scheduler makes on `cumulus_recurring` (ADR 0040
/// §3, §6): one document per schedule, `{ _id: <key>, lastRunAt: <tick> }`.
/// Package-scoped; no driver type leaves this target.
///
/// Not a `Model`, though ADR 0040 §3 calls it one: a `Model`'s `_id` is an
/// `ObjectID`, and this document's `_id` is the schedule's key. The
/// collection has no index beyond `_id`, so `db prepare` has nothing to do
/// for it, and MongoDB creates it on the first write.
package struct RecurringStore: Sendable {
    package static let collection = "cumulus_recurring"

    package let db: Database

    package init(db: Database) {
        self.db = db
    }

    /// One command on the least busy connection (ADR 0114).
    private func run<T>(
        isolation: isolated (any Actor)? = #isolation, _ body: (MongoCollection) async throws -> T
    ) async throws -> T {
        try await db.run { try await body($0[Self.collection]) }
    }

    /// The server refused a write to `cumulus_recurring`.
    package struct WriteRefused: Error, CustomStringConvertible {
        package var key: String
        package var code: Int
        package var message: String

        package var description: String {
            "cumulus_recurring write for \(key) refused (code \(code)): \(message)"
        }
    }

    /// Claims `tick` for the schedule under `key` — ADR 0040 §6's
    /// conditional update, `{ _id: key, lastRunAt: { $lt: tick } } →
    /// { $set: { lastRunAt: tick } }`. Returns whether it matched: `true`
    /// means this caller owns the tick and must enqueue; `false` means the
    /// document is absent, or another process has already claimed this tick
    /// or a later one.
    package func claim(key: String, tick: Date) async throws -> Bool {
        let reply = try await run {
            try await $0.updateOne(
                where: ["_id": key, "lastRunAt": ["$lt": tick] as Document],
                to: ["$set": ["lastRunAt": tick] as Document])
        }
        // A refused update also reports zero matched, so read the errors first.
        if let refusal = reply.writeErrors?.first {
            throw WriteRefused(key: key, code: refusal.code, message: refusal.message)
        }
        return reply.updatableCount == 1
    }

    /// Deletes every schedule's record, so each schedule is as if it had
    /// never run. Only `JobQueue.reset()` in CumulusTesting calls it
    /// (ADR 0049).
    package func removeAll() async throws {
        _ = try await run { try await $0.deleteAll(where: [:]) }
    }

    /// Releases a claim whose enqueue failed: the conditional update
    /// `{ _id: key, lastRunAt: tick } → { $set: { lastRunAt: back } }`,
    /// with `back` earlier than `tick`, so the next pass can claim `tick`
    /// again. Returns whether it matched; `false` means `lastRunAt` no
    /// longer equals `tick` — another process has claimed a later tick, and
    /// the condition keeps this from undoing that claim — or the document
    /// is gone.
    package func release(key: String, tick: Date, back: Date) async throws -> Bool {
        let reply = try await run {
            try await $0.updateOne(
                where: ["_id": key, "lastRunAt": tick],
                to: ["$set": ["lastRunAt": back] as Document])
        }
        // A refused update also reports zero matched, so read the errors first.
        if let refusal = reply.writeErrors?.first {
            throw WriteRefused(key: key, code: refusal.code, message: refusal.message)
        }
        return reply.updatableCount == 1
    }

    /// Inserts `{ _id: key, lastRunAt: tick }` unless a document for `key`
    /// exists. Returns `true` when it inserted, `false` when another process
    /// had the document (a duplicate `_id`, code 11000). The driver does not
    /// throw for a refused document — it arrives in `writeErrors` on an
    /// `ok: 1` reply — so any other refusal is thrown from here.
    package func insertIfAbsent(key: String, lastRunAt tick: Date) async throws -> Bool {
        let reply = try await run { try await $0.insert(["_id": key, "lastRunAt": tick]) }
        guard let refusal = reply.writeErrors?.first else { return true }
        if refusal.code == 11000 { return false }
        throw WriteRefused(key: key, code: refusal.code, message: refusal.message)
    }
}
