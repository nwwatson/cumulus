import CumulusCore
import Foundation
import MongoKitten

/// Every driver call the migration runner makes on `cumulus_migrations`
/// (ADR 0119 §3, §4): one document per migration, whose `_id` is its name.
/// While it runs the document holds `startedAt`, `claim` and `leaseUntil`;
/// once finished, `startedAt` and `finishedAt`. A run that throws deletes
/// it. Package-scoped; no driver type leaves this target.
///
/// Not a `Model`, for the reason `RecurringStore` gives: a `Model`'s `_id`
/// is an `ObjectID`.
package struct MigrationStore: Sendable {
    package static let collection = "cumulus_migrations"

    package let db: Database

    package init(db: Database) {
        self.db = db
    }

    /// What ``claim(_:as:at:until:)`` found.
    package enum Claim: Equatable, Sendable {
        /// The caller holds it and must run the migration.
        case claimed
        /// Another runner holds it.
        case held
        /// It has finished on this database.
        case finished
    }

    /// The server refused a write to `cumulus_migrations`.
    package struct WriteRefused: Error, CustomStringConvertible {
        package var name: String
        package var code: Int
        package var message: String

        package var description: String {
            "cumulus_migrations write for \(name) refused (code \(code)): \(message)"
        }
    }

    private func run<T>(
        isolation: isolated (any Actor)? = #isolation, _ body: (MongoCollection) async throws -> T
    ) async throws -> T {
        try await db.run { try await body($0[Self.collection]) }
    }

    /// The names of the migrations that have finished.
    package func finishedNames() async throws -> Set<String> {
        try await run { collection in
            var names: Set<String> = []
            for try await document in collection.find(["finishedAt": ["$exists": true] as Document]) {
                if let name = document["_id"] as? String { names.insert(name) }
            }
            return names
        }
    }

    /// Takes the migration for `claim` until `lease`, unless it has finished
    /// or another claim's lease ends after `now`. The insert, and then the
    /// conditional update, are each atomic, so of two callers one gets it.
    package func claim(_ name: String, as claim: ObjectID, at now: Date, until lease: Date) async throws
        -> Claim
    {
        let inserted = try await run {
            try await $0.insert(["_id": name, "startedAt": now, "claim": claim, "leaseUntil": lease])
        }
        guard let refusal = inserted.writeErrors?.first else { return .claimed }
        guard refusal.code == 11000 else {
            throw WriteRefused(name: name, code: refusal.code, message: refusal.message)
        }
        if try await update(
            name, where: ["leaseUntil": ["$lte": now] as Document],
            to: ["$set": ["startedAt": now, "claim": claim, "leaseUntil": lease] as Document])
        {
            return .claimed
        }
        let finished = try await run {
            try await $0.findOne(["_id": name, "finishedAt": ["$exists": true] as Document])
        }
        return finished == nil ? .held : .finished
    }

    /// Extends the lease. `false` means `claim` no longer holds it.
    package func renew(_ name: String, claim: ObjectID, until lease: Date) async throws -> Bool {
        try await update(
            name, where: ["claim": claim], to: ["$set": ["leaseUntil": lease] as Document])
    }

    /// Records the migration as finished. `false` means `claim` no longer
    /// holds it, and nothing was recorded.
    package func finish(_ name: String, claim: ObjectID, at now: Date) async throws -> Bool {
        try await update(
            name, where: ["claim": claim],
            to: [
                "$set": ["finishedAt": now] as Document,
                "$unset": ["claim": "", "leaseUntil": ""] as Document,
            ])
    }

    /// Gives up a claim, so the next runner can start at once.
    package func release(_ name: String, claim: ObjectID) async throws {
        _ = try await run { try await $0.deleteOne(where: ["_id": name, "claim": claim]) }
    }

    /// Whether the conditional update matched the migration's document.
    private func update(_ name: String, where condition: Document, to change: Document) async throws -> Bool {
        var filter: Document = ["_id": name]
        for (key, value) in condition { filter[key] = value }
        let matching = filter
        let reply = try await run { try await $0.updateOne(where: matching, to: change) }
        // A refused update also reports zero matched, so read the errors first.
        if let refusal = reply.writeErrors?.first {
            throw WriteRefused(name: name, code: refusal.code, message: refusal.message)
        }
        return reply.updatableCount == 1
    }
}
