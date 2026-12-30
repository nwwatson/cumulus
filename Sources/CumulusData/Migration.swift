// Data migrations (#703, ADR 0119): the protocol, the app's list and the
// error `save` throws inside one. `MigrationRunner` runs them.

import CumulusCore
import Vapor

/// A change to the documents that are already stored, such as filling in a
/// new field. Each one in `app.cumulus.migrations` finishes once per
/// database, in the order of the list.
///
/// ```swift
/// // app/migrations/AddSlugs.swift
/// struct AddSlugs: Migration {
///     /// Posts as they were stored when this migration was written.
///     @Model("posts")
///     struct Post {
///         var id: ObjectID
///         var title: String
///         var slug: String?
///     }
///
///     func run(on db: Database) async throws {
///         for try await post in Post.where(\.slug == nil).each(on: db) {
///             try await Post.where(\.id == post.id, \.slug == nil)
///                 .updateAll(.set(\.slug, to: post.title.lowercased()), on: db)
///         }
///     }
/// }
///
/// // configure(_:)
/// app.cumulus.migrations = [AddSlugs.self]
/// ```
///
/// `db prepare`, which a container runs before its server starts, runs the
/// pending migrations and then creates the missing indexes; `db migrate`
/// runs only the migrations.
///
/// **Declare a copy of the model inside the migration,** with only the
/// fields it reads or changes, as old documents store them. The migration
/// then still compiles after the app's own model has changed.
///
/// **It must be safe to repeat.** There are no transactions: a migration
/// that throws or is killed leaves what it wrote, and the next run starts it
/// from its beginning. Look only for documents that still need the change,
/// as above, and write new ones with `firstOrInsert`. Let cancellation
/// through (`try await` it): a run that lost its claim is cancelled.
///
/// **Write with `updateAll`.** `save` replaces the whole document, which
/// would delete every field the copy leaves out, so inside a migration it
/// throws ``SaveInMigration``.
///
/// Rails analogue: a file in `db/migrate`. The divergences (ADR 0119): it
/// only changes documents, since indexes are declared in the model; the app
/// lists its migrations, because Swift cannot find types at runtime; and
/// there is no `down`.
public protocol Migration: Sendable {
    /// The name it is recorded under in the database. Defaults to the
    /// type's name. Override it when renaming the type, or the migration
    /// runs again under its new name. Rails analogue: the version in the
    /// file's name.
    static var name: String { get }

    /// Makes the migration; the runner calls it just before `run(on:)`.
    init()

    /// Changes the documents. Returning records the migration as finished;
    /// throwing stops the command, and the next one starts it again.
    func run(on db: Database) async throws
}

extension Migration {
    /// The type's name, `AddSlugs`.
    public static var name: String { String(describing: Self.self) }
}

extension Application.Cumulus {
    /// The app's data migrations, in the order they run. Set it once in
    /// `configure(_:)`:
    ///
    /// ```swift
    /// app.cumulus.migrations = [AddSlugs.self, NameEveryAuthor.self]
    /// ```
    ///
    /// Add a new one at the end. Once every database has run one, delete it
    /// from the list with its file; its record stays and is ignored. Two
    /// with the same name, or one with an empty name, stop the app: a debug
    /// build prints the message, a release build stops without it (ADR
    /// 0021). Defaults to empty.
    ///
    /// Rails analogue: the files in `db/migrate`, which Rails finds and
    /// orders by the timestamp in their names.
    public var migrations: [any Migration.Type] {
        get { application.storage[MigrationsKey.self] ?? [] }
        nonmutating set {
            if let problem = migrationsProblem(newValue) { preconditionFailure(problem) }
            application.storage[MigrationsKey.self] = newValue
        }
    }
}

/// What is wrong with a list of migrations, or `nil`.
package func migrationsProblem(_ migrations: [any Migration.Type]) -> String? {
    var seen: Set<String> = []
    for migration in migrations {
        if migration.name.isEmpty { return "app.cumulus.migrations: \(migration) has an empty name" }
        guard seen.insert(migration.name).inserted else {
            return "app.cumulus.migrations: two migrations are named \(migration.name) (ADR 0119)"
        }
    }
    return nil
}

private struct MigrationsKey: StorageKey {
    typealias Value = [any Migration.Type]
}

/// Thrown by `save(on:)` inside a running ``Migration``, before anything is
/// written. `save` replaces the whole document, and a migration's copy of a
/// model declares only some of its fields, so the others would be deleted.
/// Use `updateAll`, which changes only the fields it names.
///
/// It is thrown for every model, because a complete one looks the same. A
/// test that calls `run(on:)` itself is not covered.
///
/// Rails analogue: none; there `save` writes only the changed columns.
public struct SaveInMigration: Error, Equatable, Sendable, CustomStringConvertible {
    /// The model that was saved, such as `Post`.
    public let model: String
    /// The migration's name.
    public let migration: String

    public var description: String {
        "\(migration) called save on \(model), which replaces the whole document and would delete each "
            + "field \(model) does not declare; use updateAll in a migration. Nothing was saved"
    }
}
