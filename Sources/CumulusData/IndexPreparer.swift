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
    /// line. Models sharing a collection are merged first: a duplicate
    /// declaration counts once, and two models declaring the same index
    /// name differently is a declaration conflict — reported with both
    /// model names, and nothing is written to any collection (no flag
    /// resolves it; fix the models). Mongo allows one text index per
    /// collection, so two text declarations on one collection — on one
    /// model or two sharing it — are a declaration conflict too (ADR 0016
    /// §2). Within one merged collection neither model's indexes are
    /// undeclared to the other.
    ///
    /// Per collection, a run that is not checking (#258):
    ///
    /// 1. drops what the plan drops outside its replacements (`--prune`'s
    ///    drops, leftover proof indexes), then creates what it creates
    ///    outside them — a refusal here stops the run before any
    ///    conflicting index is touched;
    /// 2. builds a proof of every replaced declared index that
    ///    `isProvable`: its keys and `unique` under
    ///    `IndexPlan.proofName(for:)`, with a partial filter that matches
    ///    every document, so the build accepts or refuses exactly what the
    ///    declared index would. All proofs come before any drop, so a
    ///    refused proof leaves every conflicting index in place;
    /// 3. per replacement, in `IndexPlan.replacements` order (a
    ///    declaration that takes the live index's name goes last, so a
    ///    refused sibling can be put back under it), drops the live index
    ///    (once, when two declarations share it) and its
    ///    `IndexPlan.blockers(of:)` — the other replaced live indexes
    ///    holding the declared keys, which would refuse the create (#269)
    ///    — creates the declared one beside its proof, and drops the proof;
    /// 4. when anything in step 3 is refused, recreates every dropped index
    ///    whose replacement is unfinished from its raw `listIndexes`
    ///    document, in drop order, and records each outcome in
    ///    `IndexReport.restores`.
    ///
    /// A server refusal while dropping or creating stops the run and is
    /// carried in the report (`IndexReport.error`) rather than thrown;
    /// indexes already dropped or created stay, as Mongo has no transaction
    /// for index builds. Anything else — the connection failing,
    /// `listIndexes` refused for another reason — is thrown.
    ///
    /// Before any of that, every model's `readonlyFields` is resolved: the
    /// first KeyPath `save` could not leave alone, or the first `Attachment?`
    /// field the list leaves out, throws ``InvalidReadonlyFields`` before the
    /// server is touched (ADR 0062, ADR 0094).
    package static func prepare(
        models: [any Model.Type], on db: Database, options: IndexPrepareOptions
    ) async throws -> IndexReport {
        // Every collection is merged before the server is touched: a
        // declaration conflict anywhere stops the run with nothing written.
        let (collections, merged) = try merge(models)
        let declarationConflicts = merged.flatMap(\.conflicts)
        if !declarationConflicts.isEmpty {
            return IndexReport(collections: [], declarationConflicts: declarationConflicts)
        }

        var report = IndexReport(collections: [])
        for (collection, merged) in zip(collections, merged) {
            let listed = try await listedIndexes(of: collection, on: db) ?? []
            let plan = IndexPlan.diff(
                declared: merged.specifications, live: listed.map(\.index), prune: options.prune,
                force: options.force)
            var entry = IndexReport.CollectionReport(collection: collection, plan: plan)
            if !options.check {
                var execution = Execution(collection: collection, db: db, entry: entry)
                do {
                    try await execution.run(plan, listed: listed)
                } catch let error as IndexPrepareError {
                    try await execution.dropProofs()
                    report.collections.append(execution.entry)
                    report.error = error
                    report.restores = execution.restores
                    return report
                }
                entry = execution.entry
            }
            report.collections.append(entry)
        }
        return report
    }

    /// Whether `prepare` would stop on the declarations alone, before it
    /// touches the server: a declaration conflict, or the
    /// ``InvalidReadonlyFields`` it throws. `db prepare` asks before it runs
    /// migrations, so that nothing is written then either (ADR 0119 §5).
    package static func hasDeclarationConflicts(_ models: [any Model.Type]) throws -> Bool {
        try merge(models).merged.contains { !$0.conflicts.isEmpty }
    }

    /// The distinct collections in registration order, each with its models'
    /// declarations merged.
    private static func merge(_ models: [any Model.Type]) throws -> (
        collections: [String], merged: [MergedDeclarations]
    ) {
        for model in models {
            if let problem = model.registrationProblem { throw InvalidReadonlyFields(message: problem) }
        }
        var collections: [String] = []
        var declared: [String: [IndexDeclaration]] = [:]
        for model in models {
            if declared[model.collection] == nil {
                collections.append(model.collection)
                declared[model.collection] = []
            }
            declared[model.collection, default: []] += declarations(of: model)
        }
        return (collections, collections.map { IndexPlan.merge(declared[$0] ?? []) })
    }

    /// One collection's plan being carried out: what was dropped and
    /// created so far, the proofs still live, and the restore outcomes.
    private struct Execution {
        let collection: String
        let db: Database
        var entry: IndexReport.CollectionReport
        /// Proof indexes built and not yet dropped, by name.
        var proofs: [String] = []
        var restores: [IndexReport.Restore] = []

        init(collection: String, db: Database, entry: IndexReport.CollectionReport) {
            self.collection = collection
            self.db = db
            self.entry = entry
        }

        /// The order `IndexPreparer.prepare` documents. Throws the first
        /// server refusal as `IndexPrepareError`, after any restore.
        mutating func run(_ plan: IndexPlan, listed: [ListedIndex]) async throws {
            let replacedLive = Set(plan.replacements.map(\.live.name))
            let replacedDeclared = Set(plan.replacements.map(\.declared.name))
            for index in plan.drops where !replacedLive.contains(index.name) {
                try await drop(index)
            }
            for index in plan.creates where !replacedDeclared.contains(index.name) {
                try await create(index)
            }

            for replacement in plan.replacements where replacement.declared.isProvable {
                let declared = replacement.declared
                // The server's message names the proof; the error names the
                // declared index it stands for.
                try await refusal(collection: collection, index: declared.name) {
                    try await db.run { try await $0[collection].createIndexes([proofCommand(for: declared)]) }
                }
                proofs.append(IndexPlan.proofName(for: declared))
            }

            for replacement in plan.replacements {
                do {
                    // The live index, then any other replaced live index
                    // holding the declared keys, which would refuse the
                    // create with code 85 (#269).
                    for live in [replacement.live] + plan.blockers(of: replacement)
                    where !entry.dropped.contains(where: { $0.name == live.name }) {
                        try await drop(live)
                    }
                    try await create(replacement.declared)
                    let proof = IndexPlan.proofName(for: replacement.declared)
                    if proofs.contains(proof) {
                        try await refusal(collection: collection, index: proof) {
                            try await db.run { try await $0[collection].dropIndex(.name(proof)) }
                        }
                        proofs.removeAll { $0 == proof }
                    }
                } catch let error as IndexPrepareError {
                    try await putBackUnsettled(plan, listed: listed)
                    throw error
                }
            }
        }

        /// Puts back, in drop order, every dropped index that is some
        /// replacement's live index and is not yet settled — at least one
        /// replacement naming it as `live` has not had its declared index
        /// created. A settled index was replaced, which is what `--force`
        /// is for. A refused put-back is recorded as `.lost` and the next
        /// index is tried. Step-1 drops are no replacement's live index, so
        /// they are never put back.
        private mutating func putBackUnsettled(_ plan: IndexPlan, listed: [ListedIndex]) async throws {
            let createdNames = Set(entry.created.map(\.name))
            for dropped in entry.dropped {
                let unsettled = plan.replacements.contains {
                    $0.live.name == dropped.name && !createdNames.contains($0.declared.name)
                }
                guard unsettled,
                    let document = listed.first(where: { $0.index.name == dropped.name })?.document
                else { continue }
                restores.append(try await putBack(dropped, from: document))
            }
        }

        /// Drops every proof still live after the run stopped. A server
        /// refusal here is not reported: the first error stays the one
        /// reported, and a proof left behind is listed by the next run as
        /// `undeclared` and dropped by `--force` or `--prune`. Any other
        /// error propagates, as everywhere in `prepare`.
        mutating func dropProofs() async throws {
            for proof in proofs {
                do {
                    try await db.run { try await $0[collection].dropIndex(.name(proof)) }
                } catch is MongoGenericErrorReply {
                    continue
                }
            }
            proofs = []
        }

        private mutating func drop(_ index: LiveIndex) async throws {
            try await refusal(collection: collection, index: index.name) {
                try await db.run { try await $0[collection].dropIndex(.name(index.name)) }
            }
            entry.dropped.append(index)
        }

        private mutating func create(_ index: IndexSpecification) async throws {
            try await refusal(collection: collection, index: index.name) {
                try await db.run { try await $0[collection].createIndexes([createCommand(for: index)]) }
            }
            entry.created.append(index)
        }

        /// Sends `createIndexes` with the document `listIndexes` gave for
        /// `index` (less `ns`, which older servers listed and the command
        /// does not take), so every option comes back with its value.
        private func putBack(_ index: LiveIndex, from document: Document) async throws
            -> IndexReport.Restore
        {
            var document = document
            document["ns"] = nil
            let command = CreateRawIndexes(createIndexes: collection, indexes: [document])
            do {
                try await refusal(collection: collection, index: index.name) {
                    try await db.run { mongo in
                        let connection = try await mongo.pool.next(for: .writable)
                        try await connection.executeEncodable(
                            command, namespace: mongo.commandNamespace,
                            sessionId: connection.implicitSessionId,
                            logMetadata: mongo.logMetadata, traceLabel: "CreateIndexes<\(collection)>"
                        ).assertOK()
                    }
                }
                return .restored(index)
            } catch let error as IndexPrepareError {
                return .lost(index, error)
            }
        }
    }

    /// The `createIndexes` command document with raw index documents. The
    /// command name must be the first key, so it is the first property.
    private struct CreateRawIndexes: Encodable {
        let createIndexes: String
        let indexes: [Document]
    }

    /// One `listIndexes` entry: the decoded index and the raw document,
    /// kept to restore the index exactly as it was.
    package struct ListedIndex: Sendable {
        package var index: LiveIndex
        package var document: Document
    }

    /// The live indexes of `collection`, or `nil` when the collection does
    /// not exist (Mongo answers `listIndexes` with `NamespaceNotFound`;
    /// `createIndexes` creates the collection).
    ///
    /// The `listIndexes` command is run here and its raw documents read,
    /// because MongoKitten's decoded index drops the options a declaration
    /// cannot express (`partialFilterExpression`, `collation`, `hidden`,
    /// text settings), and those must be seen to be reported. Only the
    /// first batch is read: a collection holds at most 64 indexes, and the
    /// server answers all 64 in `firstBatch` with `cursor.id == 0` (probed).
    package static func liveIndexes(of collection: String, on db: Database) async throws -> [LiveIndex]? {
        try await listedIndexes(of: collection, on: db)?.map(\.index)
    }

    /// `liveIndexes(of:on:)` with each index's raw listed document beside
    /// it — what a `--force` restore sends back (#258). The documents stay
    /// out of `LiveIndex`, whose equality is the planner's.
    package static func listedIndexes(of collection: String, on db: Database) async throws -> [ListedIndex]? {
        let reply: MongoCursorResponse
        do {
            reply = try await db.run { mongo in
                try await mongo.pool.next(for: .basic).executeCodable(
                    ListIndexes(listIndexes: collection), decodeAs: MongoCursorResponse.self,
                    namespace: mongo.commandNamespace, sessionId: nil, logMetadata: mongo.logMetadata,
                    traceLabel: "ListIndexes<\(collection)>")
            }
        } catch  where isNamespaceNotFound(error) {
            return nil
        }
        return try reply.cursor.firstBatch.map {
            ListedIndex(index: try LiveIndex(listed: $0, collection: collection), document: $0)
        }
    }

    /// The `listIndexes` command document.
    private struct ListIndexes: Encodable {
        let listIndexes: String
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
    fileprivate static func order(_ value: Primitive) -> Int32 {
        switch value {
        case let value as Int32: return value
        case let value as Int: return Int32(clamping: value)
        case let value as Double: return Int32(exactly: value) ?? 0
        default: return 0
        }
    }

    /// A text index's weight as the server lists it (`Int32` when the
    /// server wrote it; `Int` or `Double` by hand), widened as `order(_:)`
    /// does. A non-numeric weight reads as `0`, which no declaration
    /// produces, so such an index is reported, never matched.
    fileprivate static func weight(_ value: Primitive) -> Int {
        switch value {
        case let value as Int32: return Int(value)
        case let value as Int: return value
        case let value as Double: return Int(exactly: value) ?? 0
        default: return 0
        }
    }

    /// The `createIndexes` entry for `index`. `unique`/`sparse` are sent
    /// only when `true`: Mongo persists an explicit `false`, and leaving it
    /// out keeps the listed index identical to a hand-made one. A text
    /// index is sent as `{ field: "text", … }` in field order with every
    /// field's weight and `default_language`; `language_override` and
    /// `textIndexVersion` are left to the server's defaults (ADR 0016 §1).
    private static func createCommand(for index: IndexSpecification) -> CreateIndexes.Index {
        var keys = Document()
        if let text = index.text {
            var weights = Document()
            for field in text.fields {
                keys[field] = "text"
                weights[field] = text.weights[field] ?? 1
            }
            var command = CreateIndexes.Index(named: index.name, keys: keys)
            command.weights = weights
            command.defaultLanguage = text.defaultLanguage
            return command
        }
        for key in index.keys { keys[key.path] = key.order }
        var command = CreateIndexes.Index(named: index.name, keys: keys)
        if index.unique { command.unique = true }
        if index.sparse { command.sparse = true }
        if index.caseInsensitive { command.collation = caseInsensitiveCollation }
        if let seconds = index.expireAfterSeconds { command.expireAfterSeconds = seconds }
        return command
    }

    /// The collation `Index(…, caseInsensitive: true)` sends: English, ICU
    /// secondary strength — case is ignored, accents are not (ADR 0056 §1).
    package static var caseInsensitiveCollation: Collation {
        var collation = Collation(locale: "en")
        collation.strength = 2
        return collation
    }

    /// The `createIndexes` entry for `index`'s proof (#258): its keys and
    /// `unique`, under `IndexPlan.proofName(for:)`, with a partial filter
    /// every document matches. The filter is part of the server's index
    /// signature, so the proof stands beside the live and the declared
    /// index of the same keys (probed, MongoDB 8.2.6). Only for an index
    /// that `isProvable`.
    private static func proofCommand(for index: IndexSpecification) -> CreateIndexes.Index {
        var keys = Document()
        for key in index.keys { keys[key.path] = key.order }
        var command = CreateIndexes.Index(named: IndexPlan.proofName(for: index), keys: keys)
        if index.unique { command.unique = true }
        if index.caseInsensitive { command.collation = caseInsensitiveCollation }
        command.partialFilterExpression = ["_id": ["$exists": true]]
        return command
    }

    private static func declarations<M: Model>(of model: M.Type) -> [IndexDeclaration] {
        M.indexes.map { IndexDeclaration(model: String(describing: M.self), index: $0.specification) }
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

extension LiveIndex {
    /// The listed keys that hold a text index's settings, read into `text`
    /// rather than reported as options — for a text index only.
    static let textSettingKeys: Set<String> = [
        "weights", "default_language", "language_override", "textIndexVersion",
    ]

    /// The index a raw `listIndexes` document describes: its name, its
    /// keys in listed (spec) order, `unique`/`sparse` (absent reads as
    /// `false`), and every other non-neutral key as an option.
    ///
    /// An index whose key holds `_fts` is a text index (ADR 0016 §2): its
    /// fields and weights come from `weights` (in listed order —
    /// alphabetical), its language from `default_language` and
    /// `language_override` (absent reads as Mongo's defaults, `english` and
    /// `language`), and those keys and `textIndexVersion` are not options.
    /// A non-text index carrying one of them still reports it.
    package init(listed document: Document, collection: String) throws {
        guard let name = document["name"] as? String, let key = document["key"] as? Document else {
            throw UnreadableIndexError(collection: collection, document: String(describing: document))
        }
        var text: TextIndexSettings?
        var excluded = LiveIndex.neutralKeys
        if key.keys.contains("_fts") {
            let weights = document["weights"] as? Document ?? [:]
            text = TextIndexSettings(
                fields: weights.keys,
                weights: Dictionary(
                    weights.map { field, value in (field, IndexPreparer.weight(value)) },
                    uniquingKeysWith: { a, _ in a }
                ),
                defaultLanguage: document["default_language"] as? String ?? "english",
                languageOverride: document["language_override"] as? String ?? "language")
            excluded.formUnion(Self.textSettingKeys)
        }
        let caseInsensitive = (document["collation"] as? Document).map(Self.isCaseInsensitive) ?? false
        if caseInsensitive { excluded.insert("collation") }
        self.init(
            collection: collection, name: name,
            keys: key.map { path, value in IndexKey(path: path, order: IndexPreparer.order(value)) },
            unique: document["unique"] as? Bool ?? false, sparse: document["sparse"] as? Bool ?? false,
            caseInsensitive: caseInsensitive,
            options: document.keys.filter { !excluded.contains($0) }.sorted(), text: text,
            expireAfterSeconds: document["expireAfterSeconds"].flatMap(Self.seconds))
    }
}

extension LiveIndex {
    /// A listed `expireAfterSeconds` as a whole number of seconds: the
    /// server lists it as `Int32`, `Int` or `Double` depending on who
    /// created the index. Anything else, or a fraction, is `nil`.
    static func seconds(_ value: Primitive) -> Int? {
        switch value {
        case let value as Int32: Int(value)
        case let value as Int: value
        case let value as Double: Int(exactly: value)
        default: nil
        }
    }

    /// Whether a listed collation is exactly the one
    /// `Index(…, caseInsensitive: true)` sends. The server lists a collation
    /// with every default filled in (`caseLevel: false`, `caseFirst: "off"`,
    /// `alternate: "non-ignorable"`, …, plus its ICU `version`), so those
    /// defaults — absent or present — still match; `maxVariable` only
    /// matters under `alternate: "shifted"` and `version` names the ICU
    /// build, so neither is compared. Anything else is a collation the
    /// declaration cannot express (ADR 0056 §1).
    static func isCaseInsensitive(_ collation: Document) -> Bool {
        func isDefault(_ key: String, _ expected: Bool) -> Bool {
            collation[key] == nil || collation[key] as? Bool == expected
        }
        func isDefault(_ key: String, _ expected: String) -> Bool {
            collation[key] == nil || collation[key] as? String == expected
        }
        return collation["locale"] as? String == "en"
            && IndexPreparer.weight(collation["strength"] ?? Null()) == 2
            && isDefault("caseLevel", false) && isDefault("caseFirst", "off")
            && isDefault("numericOrdering", false) && isDefault("alternate", "non-ignorable")
            && isDefault("normalization", false) && isDefault("backwards", false)
    }
}

/// A `listIndexes` entry without a `String` name or a `key` document — not
/// an index the planner can compare, so `db prepare` stops on it.
package struct UnreadableIndexError: Error, Hashable, Sendable, CustomStringConvertible {
    package var collection: String
    package var document: String

    package init(collection: String, document: String) {
        self.collection = collection
        self.document = document
    }

    package var description: String {
        "\(collection): the server listed an index without a name or key: \(document)"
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

/// A model's `readonlyFields` names a KeyPath `save` cannot leave alone, so
/// `db prepare` stopped before touching the server (ADR 0062). The message
/// names the model and `readonlyFields`.
package struct InvalidReadonlyFields: Error, Sendable, Equatable, CustomStringConvertible {
    package let message: String

    package var description: String { message }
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
    /// What became of an index `--force` dropped when the server then
    /// refused its replacement (#258).
    package enum Restore: Hashable, Sendable {
        /// Recreated from its listed document, every option included.
        case restored(LiveIndex)
        /// The server refused to recreate it too; the collection lacks it.
        case lost(LiveIndex, IndexPrepareError)
    }

    /// The refusal that stopped the run; collections after it are absent.
    package var error: IndexPrepareError?
    /// The put-backs attempted after `error`: one entry per dropped index
    /// whose replacement was unfinished when the run stopped, in drop
    /// order (#269). Empty when nothing needed putting back.
    package var restores: [Restore]
    /// Declarations the server cannot both hold — two models declaring one
    /// index name differently, or a second text index on a collection — in
    /// collection then declaration order. When any exists, nothing was planned or written
    /// and `collections` is empty.
    package var declarationConflicts: [IndexPlan.DeclarationConflict]

    package init(
        collections: [CollectionReport], error: IndexPrepareError? = nil, restores: [Restore] = [],
        declarationConflicts: [IndexPlan.DeclarationConflict] = []
    ) {
        self.collections = collections
        self.error = error
        self.restores = restores
        self.declarationConflicts = declarationConflicts
    }

    /// The report as printed, one line per index touched or noticed, then a
    /// summary — the contract in `docs/cli/db-prepare-output.md`. The last
    /// line is `nothing to do` when no index changes, unless
    /// `afterMigrations` says that the run had migrations to do.
    package func lines(check: Bool, afterMigrations: Bool = false) -> [String] {
        var lines: [String] = []
        if collections.isEmpty, error == nil, declarationConflicts.isEmpty {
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

        for conflict in declarationConflicts {
            let (first, second) = (conflict.first, conflict.second)
            let secondName = second.index.name == first.index.name ? "" : "\(second.index.name) "
            let reason = conflict.reason == .secondTextIndex ? " (a collection has one text index)" : ""
            lines.append(
                Self.line(
                    "conflict", "\(first.index.collection).\(first.index.name)",
                    "declared \(first.index.definition) by \(first.model), "
                        + "declared \(secondName)\(second.index.definition) by \(second.model)\(reason)"))
        }
        if !declarationConflicts.isEmpty {
            lines.append(
                "\(Self.count(declarationConflicts.count, "declaration conflict")); fix the models "
                    + "(no flag resolves it); nothing was written")
        }

        if case .serverRefused(let collection, let index, _, _, _) = error {
            lines.append(Self.line("error", "\(collection).\(index)", Self.refusal(error)))
            for restore in restores {
                switch restore {
                case .restored(let index):
                    lines.append(Self.line("restore", "\(index.collection).\(index.name)", index.definition))
                case .lost(let index, let refusal):
                    lines.append(
                        Self.line(
                            "lost", "\(index.collection).\(index.name)",
                            "\(index.definition); dropped, and the server refused to put it back: "
                                + Self.refusal(refusal)))
                }
            }
            // Every recorded drop and create precedes the error, which
            // stops the run; a restore follows it, so it marks its drop
            // rather than removing it.
            let restored = restoredIndexes
            let dropped = collections.flatMap { report in
                report.dropped.map {
                    "\(report.collection).\($0.name)" + (restored.contains($0) ? " (restored)" : "")
                }
            }
            let created = collections.flatMap { report in
                report.created.map { "\(report.collection).\($0.name)" }
            }
            lines.append(
                "stopped at the error; dropped before it: "
                    + (dropped.isEmpty ? "nothing" : dropped.joined(separator: ", "))
                    + "; created before it: "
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
            let restored = restoredIndexes.count
            if restored > 0 { lines.append("restored \(Self.count(restored, "index", plural: "indexes"))") }
            if created > 0 { lines.append("created \(Self.count(created, "index", plural: "indexes"))") }
        }
        if !afterMigrations, error == nil, declarationConflicts.isEmpty,
            collections.allSatisfy(\.plan.isEmpty)
        {
            lines.append("nothing to do")
        }
        return lines
    }

    /// The indexes `restores` put back, in order.
    private var restoredIndexes: [LiveIndex] {
        restores.compactMap {
            if case .restored(let index) = $0 { return index }
            return nil
        }
    }

    /// `0` when the declared indexes are in place (or were just created);
    /// `1` for a declaration conflict, a server error, an unresolved
    /// conflict, or — under `--check` — any pending change.
    package func exitStatus(check: Bool) -> Int32 {
        if !declarationConflicts.isEmpty { return 1 }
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

    /// `<message> (<codeName>, code <n>)`, the detail omitted when the
    /// server sent neither.
    private static func refusal(_ error: IndexPrepareError?) -> String {
        guard case .serverRefused(_, _, let code, let codeName, let message) = error else { return "" }
        let detail = [codeName, code.map { "code \($0)" }].compactMap { $0 }.joined(separator: ", ")
        return message + (detail.isEmpty ? "" : " (\(detail))")
    }

    private static func count(_ n: Int, _ singular: String, plural: String? = nil) -> String {
        "\(n) " + (n == 1 ? singular : plural ?? singular + "s")
    }
}
