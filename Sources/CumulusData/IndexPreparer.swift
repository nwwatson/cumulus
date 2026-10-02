// The executing half of `cumulus db prepare` (#106, ADR 0013 §8): reads
// each registered model's live indexes, plans with `IndexPlan.diff`,
// applies the plan unless checking, and reports. The report's lines and
// exit status are computed without I/O so they are unit-tested.

import MongoClient
import MongoKitten

/// Runs `db prepare` against a connected database.
package struct IndexPreparer {
    /// Mongo's `NamespaceNotFound`: `listIndexes` on a collection that does
    /// not exist yet.
    static let namespaceNotFound = 26

    /// Plans every registered model's collection, in registration order,
    /// and — unless `options.check` — drops then creates what the plan
    /// says, one index per call so each creation is reported on its own
    /// line. Models sharing a collection are planned together, so neither
    /// sees the other's indexes as undeclared.
    ///
    /// A server refusal while dropping or creating stops the run and is
    /// carried in the report (`IndexReport.error`) rather than thrown;
    /// indexes already created stay, as Mongo has no transaction for index
    /// builds. Anything else — the connection failing, `listIndexes`
    /// refused for another reason — is thrown.
    package static func prepare(
        models: [any Model.Type], on db: Database, options: IndexPrepareOptions
    ) async throws -> IndexReport {
        var collections: [String] = []
        var declared: [String: [IndexSpecification]] = [:]
        for model in models {
            if declared[model.collection] == nil {
                collections.append(model.collection)
                declared[model.collection] = []
            }
            declared[model.collection, default: []] += specifications(of: model)
        }

        var report = IndexReport(collections: [])
        for collection in collections {
            let live = try await liveIndexes(of: collection, on: db) ?? []
            let plan = IndexPlan.diff(
                declared: declared[collection] ?? [], live: live, prune: options.prune, force: options.force)
            var entry = IndexReport.CollectionReport(collection: collection, plan: plan)
            if !options.check {
                do {
                    for index in plan.drops {
                        try await refusal(collection: collection, index: index.name) {
                            try await db.mongo[collection].dropIndex(.name(index.name))
                        }
                        entry.dropped.append(index)
                    }
                    for index in plan.creates {
                        try await refusal(collection: collection, index: index.name) {
                            try await db.mongo[collection].createIndexes([createCommand(for: index)])
                        }
                        entry.created.append(index)
                    }
                } catch let error as IndexPrepareError {
                    report.collections.append(entry)
                    report.error = error
                    return report
                }
            }
            report.collections.append(entry)
        }
        return report
    }

    /// The live indexes of `collection`, or `nil` when the collection does
    /// not exist (Mongo answers `listIndexes` with `NamespaceNotFound`;
    /// `createIndexes` creates the collection).
    ///
    /// `MongoIndex` is not `Sendable`, so the cursor is drained and
    /// converted here, never held across another suspension.
    package static func liveIndexes(of collection: String, on db: Database) async throws -> [LiveIndex]? {
        let indexes: [MongoIndex]
        do {
            indexes = try await db.mongo[collection].listIndexes().drain()
        } catch  where isNamespaceNotFound(error) {
            return nil
        }
        return indexes.map { index in
            LiveIndex(
                collection: collection, name: index.name,
                keys: index.key.map { path, value in IndexKey(path: path, order: order(value)) },
                unique: index.unique ?? false, sparse: index.sparse ?? false)
        }
    }

    /// Whether `error` is the server saying the collection does not exist.
    ///
    /// MongoKitten 7.16.3 reports a failed `listIndexes` as a
    /// `MongoServerError` carrying the raw reply, not as the
    /// `MongoGenericErrorReply` its `executeCodable` means to throw (the
    /// typed error is thrown inside a `do` whose own `catch` replaces it), so
    /// both shapes are read.
    package static func isNamespaceNotFound(_ error: any Error) -> Bool {
        switch error {
        case let reply as MongoGenericErrorReply:
            return reply.code == namespaceNotFound
        case let server as MongoServerError:
            switch server.document["code"] {
            case let code as Int32: return Int(code) == namespaceNotFound
            case let code as Int: return code == namespaceNotFound
            case let code as Double: return code == Double(namespaceNotFound)
            default: return false
            }
        default:
            return false
        }
    }

    /// A key's order as the server lists it (`1` comes back as `Int32`,
    /// `Int` or `Double` depending on who created the index). A non-numeric
    /// key — `"text"`, `"2dsphere"`, `"hashed"` — reads as `0`, which no
    /// declaration produces, so such an index is reported, never matched.
    private static func order(_ value: Primitive) -> Int32 {
        switch value {
        case let value as Int32: return value
        case let value as Int: return Int32(clamping: value)
        case let value as Double: return Int32(exactly: value) ?? 0
        default: return 0
        }
    }

    /// The `createIndexes` entry for `index`. `unique`/`sparse` are sent
    /// only when `true`: Mongo persists an explicit `false`, and leaving it
    /// out keeps the listed index identical to a hand-made one.
    private static func createCommand(for index: IndexSpecification) -> CreateIndexes.Index {
        var keys = Document()
        for key in index.keys { keys[key.path] = key.order }
        var command = CreateIndexes.Index(named: index.name, keys: keys)
        if index.unique { command.unique = true }
        if index.sparse { command.sparse = true }
        return command
    }

    private static func specifications<M: Model>(of model: M.Type) -> [IndexSpecification] {
        M.indexes.map(\.specification)
    }

    /// Runs `body`, turning a server refusal into `IndexPrepareError`.
    private static func refusal(
        collection: String, index: String, _ body: () async throws -> Void
    ) async throws {
        do {
            try await body()
        } catch let reply as MongoGenericErrorReply {
            throw IndexPrepareError.serverRefused(
                collection: collection, index: index, code: reply.code, codeName: reply.codeName,
                message: reply.errorMessage ?? "the server refused the command")
        }
    }
}

/// The `db prepare` flags the preparer honours.
package struct IndexPrepareOptions: Hashable, Sendable {
    /// Plan and report only; write nothing.
    package var check: Bool
    /// Drop live indexes no model declares.
    package var prune: Bool
    /// Drop and recreate each conflicting index.
    package var force: Bool

    package init(check: Bool = false, prune: Bool = false, force: Bool = false) {
        self.check = check
        self.prune = prune
        self.force = force
    }
}

/// A server refusal that stopped `db prepare`, with what it was doing.
package enum IndexPrepareError: Error, Hashable, Sendable, CustomStringConvertible {
    /// Mongo refused to create or drop `index` on `collection` — for a
    /// unique index over duplicate values, `DuplicateKey` (code 11000).
    case serverRefused(collection: String, index: String, code: Int?, codeName: String?, message: String)

    package var description: String {
        switch self {
        case .serverRefused(let collection, let index, let code, let codeName, let message):
            let detail = [codeName, code.map { "code \($0)" }].compactMap { $0 }.joined(separator: ", ")
            return "\(collection).\(index): \(message)" + (detail.isEmpty ? "" : " (\(detail))")
        }
    }
}

/// What `db prepare` planned and did, collection by collection, in
/// registration order.
package struct IndexReport: Hashable, Sendable {
    /// One collection's plan and the part of it that was carried out.
    package struct CollectionReport: Hashable, Sendable {
        package var collection: String
        package var plan: IndexPlan
        /// Indexes created, in order; empty under `--check`.
        package var created: [IndexSpecification]
        /// Indexes dropped, in order; empty under `--check`.
        package var dropped: [LiveIndex]

        package init(
            collection: String, plan: IndexPlan, created: [IndexSpecification] = [],
            dropped: [LiveIndex] = []
        ) {
            self.collection = collection
            self.plan = plan
            self.created = created
            self.dropped = dropped
        }
    }

    package var collections: [CollectionReport]
    /// The refusal that stopped the run; collections after it are absent.
    package var error: IndexPrepareError?

    package init(collections: [CollectionReport], error: IndexPrepareError? = nil) {
        self.collections = collections
        self.error = error
    }

    /// The report as printed, one line per index touched or noticed, then a
    /// summary — the contract in `docs/cli/db-prepare-output.md`.
    package func lines(check: Bool) -> [String] {
        var lines: [String] = []
        if collections.isEmpty, error == nil {
            lines.append("no models registered in app.cumulus.models")
        }
        for report in collections {
            let name = { (index: String) in "\(report.collection).\(index)" }
            if check {
                for index in report.plan.drops {
                    lines.append(Self.line("would drop", name(index.name), index.definition, width: 14))
                }
                for index in report.plan.creates {
                    lines.append(Self.line("would create", name(index.name), index.definition, width: 14))
                }
            } else {
                for index in report.dropped {
                    lines.append(Self.line("drop", name(index.name), index.definition))
                }
                for index in report.created {
                    lines.append(Self.line("create", name(index.name), index.definition))
                }
            }
            for conflict in report.plan.conflicts {
                let liveName = conflict.live.name == conflict.declared.name ? "" : "\(conflict.live.name) "
                lines.append(
                    Self.line(
                        "conflict", name(conflict.declared.name),
                        "declared \(conflict.declared.definition), live \(liveName)\(conflict.live.definition)"
                    ))
            }
            for index in report.plan.undeclared {
                lines.append(
                    Self.line("undeclared", name(index.name), "\(index.definition) (kept; --prune drops it)"))
            }
        }

        if case .serverRefused(let collection, let index, let code, let codeName, let message) = error {
            let detail = [codeName, code.map { "code \($0)" }].compactMap { $0 }.joined(separator: ", ")
            lines.append(
                Self.line("error", "\(collection).\(index)", message + (detail.isEmpty ? "" : " (\(detail))"))
            )
            let created = collections.flatMap { report in
                report.created.map { "\(report.collection).\($0.name)" }
            }
            lines.append(
                "stopped at the error; created before it: "
                    + (created.isEmpty ? "nothing" : created.joined(separator: ", ")))
        }

        let conflicts = collections.reduce(0) { $0 + $1.plan.conflicts.count }
        if conflicts > 0 {
            lines.append(
                "\(Self.count(conflicts, "conflict")); rerun with --force to drop and recreate (data-affecting)"
            )
        }
        if check {
            let pending = collections.reduce(0) { $0 + $1.plan.creates.count + $1.plan.drops.count }
            if pending > 0 {
                lines.append("--check: \(Self.count(pending, "change")) pending")
            }
        } else {
            let created = collections.reduce(0) { $0 + $1.created.count }
            let dropped = collections.reduce(0) { $0 + $1.dropped.count }
            if dropped > 0 { lines.append("dropped \(Self.count(dropped, "index", plural: "indexes"))") }
            if created > 0 { lines.append("created \(Self.count(created, "index", plural: "indexes"))") }
        }
        if error == nil, collections.allSatisfy(\.plan.isEmpty) {
            lines.append("nothing to do")
        }
        return lines
    }

    /// `0` when the declared indexes are in place (or were just created);
    /// `1` for a server error, an unresolved conflict, or — under
    /// `--check` — any pending change.
    package func exitStatus(check: Bool) -> Int32 {
        if error != nil { return 1 }
        if collections.contains(where: { !$0.plan.conflicts.isEmpty }) { return 1 }
        if check, collections.contains(where: { !$0.plan.isEmpty }) { return 1 }
        return 0
    }

    /// `verb` padded to `width`, the qualified index name, two spaces, the
    /// detail.
    private static func line(_ verb: String, _ name: String, _ detail: String, width: Int = 11) -> String {
        verb + String(repeating: " ", count: max(1, width - verb.count)) + name + "  " + detail
    }

    private static func count(_ n: Int, _ singular: String, plural: String? = nil) -> String {
        "\(n) " + (n == 1 ? singular : plural ?? singular + "s")
    }
}
