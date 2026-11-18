// Seeds (#127, ADR 0025): the registration, the production guard and the
// count report behind `App db seed`. `Seeder` returns or throws instead of
// calling `exit`, so the command's every outcome is tested in-process;
// `DatabaseSeedCommand` turns them into output and an exit status.

import CumulusCore
import Vapor

extension Application.Cumulus {
    /// The app's seeds function — the development data set `db seed`
    /// writes. Set it once in `configure(_:)`, beside `models`:
    ///
    /// ```swift
    /// app.cumulus.models = [Post.self, Category.self]
    /// app.cumulus.seeds = seeds   // app/config/seeds.swift
    /// ```
    ///
    /// Rails analogue: `db/seeds.rb`, run by `bin/rails db:seed`. Swift
    /// cannot load a file at runtime, so seeds are one compiled function the
    /// app registers (ADR 0025 §1); an app with several seed files calls
    /// them from it. It receives the `Database` for its writes and the
    /// `Application` for `app.directory` (copying placeholder files);
    /// nothing else in `Application` is promised to it. Write each record
    /// with `firstOrInsert(on:_:)` so a second run changes nothing.
    ///
    /// Defaults to `nil`; `db seed` then says so and exits 0.
    public var seeds: (@Sendable (Application, Database) async throws -> Void)? {
        get { application.storage[SeedsKey.self] }
        nonmutating set { application.storage[SeedsKey.self] = newValue }
    }
}

private struct SeedsKey: StorageKey {
    typealias Value = @Sendable (Application, Database) async throws -> Void
}

/// Why `App db seed` wrote nothing, or stopped part way. Printed as
/// `error: <description>`, and the command exits 1.
///
/// Rails analogue: none — `bin/rails db:seed` does not guard production
/// (ADR 0025 §3); a failing `seeds.rb` raises its own error.
public enum SeedRefused: Error, Sendable, CustomStringConvertible {
    /// The environment is production and `--allow-production` was not
    /// given. Nothing was called and nothing written.
    case production
    /// The seeds function threw this error. Whatever it wrote before
    /// throwing stays written; re-running continues from there.
    case failed(any Error)

    public var description: String {
        switch self {
        case .production:
            "refusing to seed: the environment is production and seeds are development data "
                + "(pass --allow-production to seed anyway)"
        case .failed(let underlying):
            "the seeds function threw: \(String(describing: underlying)) "
                + "(documents written before the error stay written; re-running continues from there)"
        }
    }
}

/// What a `db seed` run did: nothing (no function registered), or ran the
/// function and counted each registered collection.
package enum SeedReport: Hashable, Sendable {
    /// One registered collection's document count after the run.
    package struct CollectionCount: Hashable, Sendable {
        package var collection: String
        package var count: Int

        package init(collection: String, count: Int) {
            self.collection = collection
            self.count = count
        }
    }

    /// `app.cumulus.seeds` is `nil`.
    case notRegistered
    /// The function ran; one count per distinct registered collection, in
    /// registration order.
    case seeded([CollectionCount])

    /// The report as printed — the contract in `docs/cli/db-seed-output.md`.
    package var lines: [String] {
        switch self {
        case .notRegistered:
            return ["no seeds registered in app.cumulus.seeds"]
        case .seeded(let counts) where counts.isEmpty:
            return ["seeded: no models registered in app.cumulus.models"]
        case .seeded(let counts):
            return ["seeded: " + counts.map { "\($0.collection) \($0.count)" }.joined(separator: ", ")]
        }
    }
}

/// Runs `db seed` against a connected database.
package enum Seeder {
    /// Runs the registered seeds function, then counts every registered
    /// model's collection — the visible proof that a second run changed
    /// nothing (ADR 0025 §4). Creates no indexes.
    ///
    /// An unregistered function is reported before the production guard,
    /// so an app with no seeds succeeds in every environment.
    ///
    /// - Throws: ``SeedRefused/production`` when `application.environment`
    ///   is production and `allowProduction` is false, before anything runs;
    ///   ``SeedRefused/failed(_:)`` wrapping whatever the function throws.
    ///   A failing count is thrown as is.
    package static func run(
        application: Application, database: Database, allowProduction: Bool
    ) async throws -> SeedReport {
        guard let seeds = application.cumulus.seeds else {
            return .notRegistered
        }
        if application.environment == .production, !allowProduction {
            throw SeedRefused.production
        }
        do {
            try await seeds(application, database)
        } catch {
            throw SeedRefused.failed(error)
        }
        var counts: [SeedReport.CollectionCount] = []
        var seen: Set<String> = []
        for model in application.cumulus.models where seen.insert(model.collection).inserted {
            counts.append(.init(collection: model.collection, count: try await count(model, on: database)))
        }
        return .seeded(counts)
    }

    /// `count(on:)` on every document of `model`'s collection, opened from
    /// the existential the registry holds.
    private static func count<M: Model>(_ model: M.Type, on db: Database) async throws -> Int {
        try await Query<M>().count(on: db)
    }
}
