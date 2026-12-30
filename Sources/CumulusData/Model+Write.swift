import Foundation
import MongoKitten

extension Model {
    /// Writes this model as a new document, once its `validations` pass,
    /// stamping `createdAt` and `updatedAt` with the database clock's current
    /// instant first (ADR 0026 §1, §4, §5, §8). Rails analogue: `post.save!`
    /// on a new record, or `Post.create!`.
    ///
    /// ```swift
    /// var post = Post(id: ObjectID(), title: draft.title, …)
    /// try await post.create(on: req.db)
    /// ```
    ///
    /// In order: `beforeValidation(_:)`, the `validations`, `beforeSave(_:)`,
    /// `beforeCreate(_:)`, then the stamp and the write. Each hook mutates
    /// this value, so the rules check what `beforeValidation` set and the
    /// write carries what every hook set.
    ///
    /// Both timestamps are set, overwriting whatever the value carried;
    /// a model without them, or that declares one as a `let` or a `Date?`,
    /// keeps it as given. The value is stamped only once the server accepts
    /// the document: when this throws, `self` is unstamped and holds what it
    /// was given plus whatever the hooks that ran changed. The stamp is the
    /// clock's reading snapped to a whole millisecond BSON stores exactly, so
    /// the value equals its reload; it can be a millisecond or two earlier
    /// than the reading. `insert(on:)` is the path that writes a value
    /// verbatim, running no hooks and no rules.
    ///
    /// - Throws: ``ValidationFailed`` when a rule fails, or when the server
    ///   refuses the document for a key held under a unique index `indexes`
    ///   declares on a single field; ``InsertFailed`` when it refuses the
    ///   document for anything else, for example a duplicate `_id` or
    ///   compound key (code 11000); whatever a hook or a custom rule throws,
    ///   unchanged. Nothing is written when any of these throws.
    public mutating func create(on db: Database) async throws {
        let write = WriteContext(db: db, operation: .create, now: db.clock().snappedToBSONMillisecond)
        // ADR 0026 §1 steps 1 to 4, on `self`: what the hooks change stays
        // on the value even when a later step throws (ADR 0026 §2).
        try await beforeValidation(write)
        let errors = try await validationErrors(write)
        guard errors.isEmpty else { throw ValidationFailed(errors: errors) }
        try await beforeSave(write)
        try await beforeCreate(write)
        // ADR 0026 §1 steps 5 (stamp) and 6 (write), on a copy taken after
        // the hooks so a refused write leaves `self` unstamped.
        var stamped = self
        stamped.stampTimestamps(at: write.now, creating: true)
        let reply = try await db.run { try await $0[Self.collection].insertEncoded(stamped) }
        if let refusal = reply.writeErrors?.first,
            let taken = Self.duplicateKeyFailure(
                code: refusal.code, message: refusal.message, databaseName: db.name)
        {
            throw taken
        }
        try Self.throwIfRefused(reply)
        self = stamped
    }

    /// Replaces the stored document that has this model's `_id` with this
    /// model, once its `validations` pass, stamping `updatedAt` with the
    /// database clock's current instant first (ADR 0026 §1, §4, §5, §7, §8).
    /// Rails analogue: `post.save!` on a persisted record (Rails' `update!`
    /// is: assign, then `save!`).
    ///
    /// ```swift
    /// var post = try await Post.find(\.slug, slug, on: req.db)
    /// post.title = draft.title
    /// try await post.save(on: req.db)
    /// ```
    ///
    /// The whole document is replaced, not patched: a key the model no
    /// longer encodes — a `nil` optional, or a stored field the struct does
    /// not declare — is removed. `createdAt` is written as the model carries
    /// it, never stamped. `save` never inserts: a model whose `_id` is not
    /// stored (never created, or deleted since it was read) throws and
    /// writes nothing. A save that changes nothing succeeds.
    ///
    /// The fields `readonlyFields` names are the exception: they keep their
    /// stored values, or stay absent, whatever the model carries, so a
    /// conditional `updateAll` claim survives a save of a copy read before
    /// it (ADR 0061), and an image an upload replaced is not written back
    /// (ADR 0094). The replacement is then one pipeline update, still a
    /// single atomic write.
    ///
    /// In order: `beforeValidation(_:)`, the `validations`, `beforeSave(_:)`,
    /// then the stamp and the write; `beforeCreate(_:)` never runs here, and
    /// the hooks see `write.operation == .update`.
    ///
    /// The value is stamped only once the server accepts the replacement:
    /// when this throws, `self` is unstamped and holds what it was given plus
    /// whatever the hooks that ran changed. The stamp is the clock's reading
    /// snapped to a whole millisecond BSON stores exactly, so the value equals
    /// its reload; it can be a millisecond or two earlier than the reading.
    ///
    /// - Throws: ``ValidationFailed`` when a rule fails, or when the server
    ///   refuses the replacement for a key another document holds under a
    ///   unique index `indexes` declares on a single field; ``UpdateFailed``
    ///   when it refuses the replacement for anything else, for example a
    ///   compound key (code 11000); ``ModelNotFound`` when no document has
    ///   this `_id`; whatever a hook or a custom rule throws, unchanged.
    ///   Nothing is written when any of these throws.
    ///
    /// Inside a running ``Migration`` it throws ``SaveInMigration`` before
    /// anything else, whatever the model (ADR 0119 §2).
    public mutating func save(on db: Database) async throws {
        if let migration = db.migration {
            throw SaveInMigration(model: "\(Self.self)", migration: migration)
        }
        let write = WriteContext(db: db, operation: .update, now: db.clock().snappedToBSONMillisecond)
        // ADR 0026 §1 steps 1 to 3, on `self` (an update has no step 4):
        // what the hooks change stays on the value (ADR 0026 §2).
        try await beforeValidation(write)
        let errors = try await validationErrors(write)
        guard errors.isEmpty else { throw ValidationFailed(errors: errors) }
        try await beforeSave(write)
        // ADR 0026 §1 steps 5 (stamp) and 6 (write), on a copy taken after
        // the hooks so a refused write leaves `self` unstamped.
        var stamped = self
        stamped.stampTimestamps(at: write.now, creating: false)
        let reply: UpdateReply
        let readonly = try Self.readonlyFieldNames
        if readonly.isEmpty {
            reply = try await db.run {
                try await $0[Self.collection].updateEncoded(where: ["_id": id], to: stamped)
            }
        } else {
            let replacement = try Self.replacementKeeping(readonly, of: stamped)
            reply = try await db.run {
                try await $0[Self.collection].updateOne(where: ["_id": id], to: replacement)
            }
        }
        // A refused replacement also reports zero matched, so `writeErrors`
        // must be read first or a duplicate key would surface as
        // `ModelNotFound`. Not found is zero *matched*: an unchanged
        // replacement matches one and modifies none, and must succeed.
        if let refusal = reply.writeErrors?.first {
            if let taken = Self.duplicateKeyFailure(
                code: refusal.code, message: refusal.message, databaseName: db.name)
            {
                throw taken
            }
            throw UpdateFailed<Self>(id: id, code: refusal.code, message: refusal.message)
        }
        guard reply.updatableCount > 0 else { throw ModelNotFound<Self>(id: id) }
        self = stamped
    }

    /// The dotted field names `readonlyFields` declares, or a thrown
    /// ``InvalidReadonlyFields`` for a KeyPath that is not one (ADR 0061 §1).
    /// Only a model left out of `app.cumulus.models` gets that far: a
    /// registered one stops the app at boot (ADR 0062, ADR 0112).
    static var readonlyFieldNames: [String] {
        get throws {
            let resolved = resolvedReadonlyFields
            if let problem = resolved.problem { throw InvalidReadonlyFields(message: problem) }
            return resolved.names
        }
    }

    /// Why `readonlyFields` cannot be honoured — the first KeyPath that is
    /// not a stored field other than `id`, or that overlaps another, with a
    /// message naming the model and `readonlyFields` — or `nil` when there is
    /// none. It never traps: `app.cumulus.models` and `db prepare` check it at boot.
    static var readonlyFieldsProblem: String? {
        resolvedReadonlyFields.problem
    }

    /// `readonlyFields` resolved in order: every field name, or the message
    /// for the first KeyPath `save` cannot leave alone.
    static var resolvedReadonlyFields: (names: [String], problem: String?) {
        var names: [String] = []
        for keyPath in readonlyFields {
            let prefix = "\(Self.self).readonlyFields: \(keyPath) is"
            guard let path = fieldPath(keyPath)?.string else {
                return (
                    [],
                    "\(prefix) not a stored field of \(Self.self); a computed property, an array element and a path through an optional are not (ADR 0061 §1, ADR 0062)"
                )
            }
            if path == "_id" {
                return ([], "\(prefix) _id, which save never changes; remove it (ADR 0061 §1, ADR 0062)")
            }
            // A dotted path always runs through non-optional `@Embedded`
            // values: `fieldPath` resolves no other (ADR 0094 §2).
            if let other = names.first(where: { path.hasPrefix($0 + ".") || $0.hasPrefix(path + ".") }) {
                return (
                    [],
                    "\(prefix) \(path), which overlaps \(other); list the outer field or the inner one, not both (ADR 0094)"
                )
            }
            names.append(path)
        }
        return (names, nil)
    }

    /// A one-stage update pipeline that replaces the document with `model`
    /// but keeps each of `fields` as stored (ADR 0061 §2): `$literal` stops a
    /// string starting with `$` from being read as a field path, and a stored
    /// field that is absent stays absent. A dotted field is kept inside its
    /// embedded document, whose other keys are replaced (ADR 0094 §2).
    static func replacementKeeping(_ fields: [String], of model: Self) throws -> Document {
        let encoded = try BSONEncoder().encode(model)
        let paths = fields.map { $0.split(separator: ".").map(String.init)[...] }
        let pipeline: Document = [["$replaceWith": merging(encoded, keeping: paths, under: "$")] as Document]
        return pipeline
    }

    /// The expression for `encoded` with each of `paths` taken from the
    /// stored document, where `prefix` is the field path of `encoded`
    /// itself (`$`, or `$email.`).
    private static func merging(
        _ encoded: Document, keeping paths: [ArraySlice<String>], under prefix: String
    ) -> Document {
        var literal = encoded
        var kept = Document()
        for key in Set(paths.compactMap(\.first)).sorted() {
            // The model's own value is dropped first: a stored field that is
            // absent resolves to nothing, and must not fall back to what the
            // model carries.
            literal[key] = nil
            let inner = paths.filter { $0.first == key && $0.count > 1 }.map { $0.dropFirst() }
            if inner.isEmpty {
                kept[key] = prefix + key
            } else {
                let embedded = encoded[key] as? Document ?? Document()
                kept[key] = merging(embedded, keeping: inner, under: prefix + key + ".")
            }
        }
        return ["$mergeObjects": [["$literal": literal] as Document, kept] as Document]
    }

    /// Removes the stored document that has this model's `_id`, and reports
    /// whether this call removed it. Rails analogue: `post.destroy`, plus the
    /// affected-row check `counter_cache` makes before it decrements; nothing
    /// runs around the delete and nothing cascades (ADR 0026 §1).
    ///
    /// Returns `true` when this call removed the document, and `false` when
    /// no document had this `_id` (never created, or already deleted by this
    /// process or another). A missing document does not throw, so a
    /// resubmitted delete form is harmless. Of two concurrent deletes of one
    /// document, exactly one returns `true`, so a caller can keep a counter
    /// right by acting only on `true`:
    ///
    /// ```swift
    /// if try await love.delete(on: req.db) {
    ///     try await Post.where(\.id == post.id)
    ///         .updateAll(.increment(\.lovesCount, by: -1), on: req.db)
    /// }
    /// ```
    ///
    /// The result is discardable: `try await post.delete(on: db)` as a
    /// statement is unchanged. A `try?` call needs `_ = try? await …`.
    ///
    /// ADR 0026 §1, ADR 0067.
    @discardableResult
    public func delete(on db: Database) async throws -> Bool {
        // The count is read; `writeErrors` is deliberately ignored because no
        // refusal of a delete by `_id` could be provoked on mongod 8 (capped
        // and validated collections delete normally), and a command-level
        // failure is thrown by the driver. Surface it here if one is ever
        // found.
        let reply = try await db.run { try await $0[Self.collection].deleteOne(where: ["_id": id]) }
        return reply.deletes > 0
    }

    /// The field error for a duplicate key on one of the single-field unique
    /// indexes this model declares, or `nil` for any other refusal (ADR 0026
    /// §6, ADR 0030 §8). It carries the message of the field's `.unique` rule
    /// when there is one, so the pre-check and the index read the same.
    ///
    /// The server's message is parsed because the driver drops the reply's
    /// `keyPattern`. It repeats the duplicated value, which is user input, so
    /// the match is of the namespace and the whole index name right after the
    /// *first* `E11000 …` — everything before that is the server's own text.
    /// A case-insensitive index (ADR 0056) has the server's `collation: { … }`
    /// between its name and `dup key:`; the name is still matched whole,
    /// since a space follows it either way.
    static func duplicateKeyFailure(
        code: Int, message: String, databaseName: String
    ) -> ValidationFailed<Self>? {
        guard code == 11000,
            let opening = message.range(of: "E11000 duplicate key error collection: ")
        else { return nil }
        let refusal = message[opening.upperBound...]
        let index = indexes.first {
            $0.unique && $0.fields.count == 1
                && (refusal.hasPrefix("\(databaseName).\(collection) index: \($0.name) dup key: ")
                    || ($0.caseInsensitive
                        && refusal.hasPrefix("\(databaseName).\(collection) index: \($0.name) collation: ")))
        }
        guard let field = index?.fields[0] else { return nil }
        let rule = validations.first { $0.kind == .unique && $0.field == field }
        var errors = ValidationErrors<Self>()
        errors.add(field: field, rule?.message ?? "has already been taken")
        return ValidationFailed(errors: errors)
    }
}

extension Date {
    /// This instant moved back, if needed, to a whole millisecond that BSON
    /// writes and reads back as exactly this `Date`, so a stamped model is
    /// `==` to its reload.
    ///
    /// It exists because BSON truncates on encode: it stores
    /// `Int(t * 1000)` and decodes `Double(k) / 1000`. For some `k` — about
    /// 8% of them from 2038-01-19 to 2039-09-08, with similar bands in 1987,
    /// 2004 and 2106 — the decoded `Date` truncates to `k - 1` when written
    /// again, so neither plain truncation nor rounding reloads equal. Repeating
    /// the encoder's own conversion until it stops changing finds a
    /// millisecond that does; the #203 probe needed at most two repeats over
    /// 1970–2200, and the bound of four is slack. The result is under 2 ms
    /// earlier than the millisecond BSON would store for this instant (so
    /// under 3 ms earlier than the instant), and can be later only by the
    /// encoder's own rounding of `t * 1000` (under 1 µs).
    package var snappedToBSONMillisecond: Date {
        func encodedAndDecoded(_ date: Date) -> Date {
            Date(timeIntervalSince1970: Double(Int(date.timeIntervalSince1970 * 1000)) / 1000)
        }
        var snapped = encodedAndDecoded(self)
        for _ in 0..<4 {
            let next = encodedAndDecoded(snapped)
            if next == snapped { break }
            snapped = next
        }
        return snapped
    }
}
