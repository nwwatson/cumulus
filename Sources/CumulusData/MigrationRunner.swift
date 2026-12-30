import Foundation
import MongoKitten

/// Why a run of migrations stopped. Printed by `App db migrate` and `App db
/// prepare`, which exit 1.
package struct MigrationFailed: Error, CustomStringConvertible {
    package var name: String
    package var underlying: any Error

    package var description: String { "\(name)  \(String(describing: underlying))" }

    /// The two lines the commands print.
    package var lines: [String] {
        [
            MigrationRunner.line("error", description),
            "stopped at the error; what \(name) wrote before it stays, and the next run starts \(name) again",
        ]
    }
}

/// Runs the pending migrations of one database, in order (ADR 0119 §3, §4).
///
/// Each is claimed for ``lease`` and the claim is renewed while it runs, as
/// a job's is. A runner that finds one claimed waits until it has finished,
/// or until its lease runs out, and then goes on; so runners with the same
/// list never overtake each other.
package struct MigrationRunner: Sendable {
    /// How long a claim lasts without being renewed. After a crash, the next
    /// runner waits this long at most.
    package var lease: TimeInterval = 60
    /// How often a running migration's claim is renewed.
    package var renewInterval: Duration = .seconds(15)
    /// How often a waiting runner looks again.
    package var pollInterval: Duration = .seconds(1)
    /// The clock the leases are measured by.
    package var clock: @Sendable () -> Date = { Date() }

    private let db: Database
    private let store: MigrationStore

    package init(db: Database) {
        self.db = db
        store = MigrationStore(db: db)
    }

    /// The migrations in `migrations` that have not finished, in order.
    /// Writes nothing.
    package func pending(_ migrations: [any Migration.Type]) async throws -> [any Migration.Type] {
        guard !migrations.isEmpty else { return [] }
        let finished = try await store.finishedNames()
        return migrations.filter { !finished.contains($0.name) }
    }

    /// Runs what is pending and returns how many this runner finished.
    /// `print` gets each line of `docs/cli/db-prepare-output.md` as it
    /// happens.
    ///
    /// - Throws: ``MigrationFailed`` when one throws; no later one runs.
    package func run(
        _ migrations: [any Migration.Type], print: @Sendable (String) -> Void = { _ in }
    ) async throws -> Int {
        var count = 0
        for migration in try await pending(migrations) where try await finish(migration, print: print) {
            count += 1
        }
        return count
    }

    /// Returns once `migration` has finished: `true` when this runner ran
    /// it, `false` when another did.
    private func finish(_ migration: any Migration.Type, print: @Sendable (String) -> Void) async throws
        -> Bool
    {
        let name = migration.name
        var waiting = false
        while true {
            let claim = ObjectID()
            let now = clock()
            switch try await store.claim(name, as: claim, at: now, until: now.addingTimeInterval(lease)) {
            case .finished:
                return false
            case .held:
                if !waiting { print(Self.line("waiting", "\(name) is running in another process")) }
                waiting = true
                try await Task.sleep(for: pollInterval)
            case .claimed:
                waiting = false
                print(Self.line("migrating", name))
                let started = ContinuousClock.now
                do {
                    try await perform(migration, claim: claim)
                    guard try await store.finish(name, claim: claim, at: clock()) else { throw ClaimLost() }
                } catch is ClaimLost {
                    print(Self.line("lost", "\(name) was taken over by another process"))
                    continue
                } catch {
                    // Best effort: without it the next runner waits for the
                    // lease to run out.
                    try? await store.release(name, claim: claim)
                    throw MigrationFailed(name: name, underlying: error)
                }
                print(Self.line("migrated", "\(name) (\(Self.seconds(ContinuousClock.now - started)))"))
                return true
            }
        }
    }

    /// The claim ran out and may be another runner's now.
    private struct ClaimLost: Error {}

    /// Runs the migration beside the renewal of its claim. When the claim is
    /// lost, the migration is cancelled and awaited.
    private func perform(_ migration: any Migration.Type, claim: ObjectID) async throws {
        let name = migration.name
        let db = db.inMigration(name)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await migration.init().run(on: db) }
            group.addTask { try await renew(name, claim: claim) }
            defer { group.cancelAll() }
            // The renewal never returns, so a result is the migration's.
            try await group.next()
        }
    }

    /// Renews the claim until cancelled. A renewal that fails is tried again
    /// until the lease has run out.
    private func renew(_ name: String, claim: ObjectID) async throws {
        var end = clock().addingTimeInterval(lease)
        while true {
            try await Task.sleep(for: renewInterval)
            let next = clock().addingTimeInterval(lease)
            do {
                guard try await store.renew(name, claim: claim, until: next) else { throw ClaimLost() }
                end = next
            } catch let error as ClaimLost {
                throw error
            } catch {
                if clock() >= end { throw ClaimLost() }
            }
        }
    }

    /// `verb` padded to the eleven columns of `db prepare`'s lines.
    static func line(_ verb: String, _ detail: String) -> String {
        verb + String(repeating: " ", count: max(1, 11 - verb.count)) + detail
    }

    /// `0.4 s`.
    private static func seconds(_ duration: Duration) -> String {
        let (seconds, attoseconds) = duration.components
        return String(format: "%.1f s", Double(seconds) + Double(attoseconds) / 1e18)
    }

    /// `1 migration`, `2 migrations`.
    package static func count(_ n: Int) -> String { n == 1 ? "1 migration" : "\(n) migrations" }

    /// What `--check` prints for the pending migrations.
    package static func checkLines(_ pending: [any Migration.Type]) -> [String] {
        guard !pending.isEmpty else { return [] }
        return pending.map { "would migrate \($0.name)" } + ["--check: \(count(pending.count)) pending"]
    }
}
