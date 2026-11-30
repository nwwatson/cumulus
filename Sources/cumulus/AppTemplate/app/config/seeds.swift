import CumulusData
import Vapor

/// The development data set, registered in `app/config/configure.swift`
/// and written by `swift run App db seed` (`bin/setup` runs it after
/// `db prepare`). Rails analogue: `db/seeds.rb`.
///
/// Write each record with `firstOrInsert`, keyed on a natural key, so a
/// second run changes nothing:
///
/// ```swift
/// _ = try await Note.where(\.title == "Welcome").firstOrInsert(on: db) {
///     Note(id: ObjectID(), title: "Welcome", body: "Hello.", author: Author(name: "Ada"))
/// }
/// ```
///
/// A stored document is never updated, so after editing a seed drop the
/// development database and run `db seed` again. Production refuses to
/// seed unless `--allow-production` is given.
@Sendable func seeds(_ app: Application, _ db: Database) async throws {
}
