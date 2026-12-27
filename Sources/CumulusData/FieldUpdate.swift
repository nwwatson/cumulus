import MongoKitten

/// One change `Query.updateAll(_:_:on:)` applies to every matching document:
/// a stored field set to a value, or unset, or an element added to or removed
/// from an array field, or an `Int` field incremented. Build it with
/// `set(_:to:)` on a KeyPath (`.set(\.lastDigestAt, to: now)`), with
/// `addToSet(_:_:)` and `pull(_:_:)` (`.addToSet(\.labelIDs, label.id)`, ADR
/// 0054), or with `increment(_:by:)` (`.increment(\.lovesCount, by: 1)`, ADR
/// 0066).
///
/// Rails analogue: one `attr: value` pair of `update_all(attr: value)`. The
/// divergence (ADR 0046 §2): the field is a KeyPath and the value is typed,
/// so a misspelt field, a field of another model, or a value of the wrong
/// type does not compile; there is no string or SQL-fragment form.
///
/// The path is resolved through the model's `fieldPath(_:)` and the value is
/// BSON-encoded when the change is built, as a ``Condition`` is, so a
/// `FieldUpdate` is a plain `Sendable` value. An embedded KeyPath
/// (`\.seo.title`) resolves to its dotted path. With a KeyPath that is not a
/// stored field, or one to an ``EncryptedString``, `updateAll` throws
/// ``UnqueryableField`` and sends nothing (ADR 0111).
///
/// Setting an optional field to `nil` **unsets** it (`$unset`), never writes
/// `null`: `@Model` stores a `nil` optional as an absent key, so a document
/// written by `updateAll` stays identical to one written by `save`.
public struct FieldUpdate<M: Model>: Sendable, CustomStringConvertible {
    /// What the change does to its path (ADR 0046 §2, ADR 0054 §1, ADR 0066).
    package enum Kind: Sendable {
        /// `$set` the path to an already-encoded value.
        case set(Primitive)
        /// `$unset` the path — what a `nil` optional is stored as.
        case unset
        /// `$addToSet` an already-encoded element to the array at the path.
        case addToSet(Primitive)
        /// `$pull` every element equal to an already-encoded value.
        case pull(Primitive)
        /// `$inc` the path by an amount (ADR 0066).
        case increment(Int)
    }

    /// The dotted BSON path of the field the change applies to.
    package let path: String
    /// What the change does to `path`.
    package let kind: Kind
    /// Why this change cannot be sent, if its KeyPath cannot be queried;
    /// `updateDocument(_:)` throws it (ADR 0111).
    package let problem: UnqueryableField<M>?

    /// The change `kind` makes from the path of `keyPath`, or one that
    /// carries why there is no such path.
    private init(_ keyPath: PartialKeyPath<M>, _ kind: (String) -> Kind) {
        do {
            path = try Condition<M>.queryPath(keyPath)
            self.kind = kind(path)
            problem = nil
        } catch {
            path = ""
            self.kind = .unset
            problem = error
        }
    }

    /// Sets the field to `value`. Rails analogue: `update_all(title: value)`.
    public static func set<V: Encodable>(_ keyPath: KeyPath<M, V>, to value: V) -> FieldUpdate {
        FieldUpdate(keyPath) { setting(value, at: $0) }
    }

    /// Sets the optional field to `value`, or unsets it when `value` is
    /// `nil` — the absent key `@Model` stores for a `nil` optional. Rails
    /// analogue: `update_all(subscribers_notified_at: value)`.
    public static func set<V: Encodable>(_ keyPath: KeyPath<M, V?>, to value: V?) -> FieldUpdate {
        FieldUpdate(keyPath) { path in value.map { setting($0, at: path) } ?? .unset }
    }

    /// Adds `element` to the array field unless it already holds an equal
    /// element (`$addToSet`). A document lacking the field gets a one-element
    /// array. Rails analogue: creating a join row under `validates
    /// :subscriber_label_id, uniqueness: { scope: :subscriber_id }` — here
    /// adding twice leaves one, atomically, with no uniqueness race.
    ///
    /// Pinned for scalar elements (ids, strings, numbers). An element that
    /// encodes as a sub-document follows Mongo's own `$addToSet` equality,
    /// which is sensitive to field order (ADR 0054 §1).
    public static func addToSet<E: Encodable>(_ keyPath: KeyPath<M, [E]>, _ element: E) -> FieldUpdate {
        FieldUpdate(keyPath) { .addToSet(Condition<M>.bson(element, at: $0)) }
    }

    /// Removes every element equal to `element` from the array field
    /// (`$pull`); a document lacking the field, or the element, is left as it
    /// is. Rails analogue: destroying the join row, and `has_many
    /// :subscriber_labelings, dependent: :destroy` when sent to every
    /// document that `.contains` the element.
    ///
    /// Pinned for scalar elements (ids, strings, numbers). An element that
    /// encodes as a sub-document follows Mongo's `$pull` query matching,
    /// which ADR 0054 §1 does not pin.
    public static func pull<E: Encodable>(_ keyPath: KeyPath<M, [E]>, _ element: E) -> FieldUpdate {
        FieldUpdate(keyPath) { .pull(Condition<M>.bson(element, at: $0)) }
    }

    /// Adds `amount` to the `Int` field atomically (`$inc`), so concurrent
    /// increments never lose one. A negative `amount` decrements; there is
    /// no `decrement`. Rails analogue: `Post.update_counters(id, loves_count:
    /// 1)`, and `increment_counter` / `decrement_counter`, which is what
    /// `counter_cache: true` calls (ADR 0066).
    ///
    /// There is no floor: the counter can go below zero, as Rails' does. A
    /// document without the field counts from 0, so it ends up holding
    /// `amount`.
    ///
    /// Declare the field in `readonlyFields`, or a `save` of a copy loaded
    /// before the increment writes the old count back (ADR 0061). This is
    /// not enforced.
    ///
    /// Like every `updateAll`, it skips validations, hooks and `updatedAt`;
    /// add `.set(\.updatedAt, to: now)` beside it to move the timestamp.
    /// `updateAll` throws ``UpdateAllFailed`` when the result would pass
    /// `Int.max` or `Int.min` (server code 2; the value is left unchanged)
    /// or when the stored value is not a number (code 14).
    public static func increment(_ keyPath: KeyPath<M, Int>, by amount: Int) -> FieldUpdate {
        FieldUpdate(keyPath) { _ in .increment(amount) }
    }

    /// Encodes `value` at `path`; a value that encodes as `null` (a `nil`
    /// reaching the non-optional overload through a generic `V == T?`)
    /// unsets rather than writing `null`.
    private static func setting(_ value: some Encodable, at path: String) -> Kind {
        let primitive = Condition<M>.bson(value, at: path)
        return primitive is Null ? .unset : .set(primitive)
    }

    /// The update document this change alone sends: `["$set": [path: value]]`,
    /// `["$unset": [path: ""]]`, `["$addToSet": [path: element]]`,
    /// `["$pull": [path: element]]` or `["$inc": [path: amount]]`.
    package var document: Document {
        get throws(UnqueryableField<M>) { try Self.updateDocument([self]) }
    }

    /// The update document, rendered for logs and test failures; what is
    /// wrong, for a change that cannot be sent.
    public var description: String {
        do { return try document.debugDescription } catch { return "<\(error)>" }
    }

    /// One update document for `changes`, in order: every set under one
    /// `$set`, every unset under one `$unset`, every add under one
    /// `$addToSet`, every pull under one `$pull`, every increment under one
    /// `$inc`, an empty operator omitted.
    ///
    /// Traps — a programmer error, caught before anything is sent — when a
    /// change targets `_id` (Mongo refuses it, code 66) or when two changes
    /// overlap: the same path, or a path and its own sub-path (Mongo refuses
    /// the conflict, code 40). A debug build prints a message naming the
    /// model first; a release build stops without one (ADR 0021).
    ///
    /// Throws ``UnqueryableField`` when a change names a field that cannot be
    /// queried, before those traps, so a change is never left out silently.
    package static func updateDocument(_ changes: [FieldUpdate]) throws(UnqueryableField<M>) -> Document {
        if let problem = changes.lazy.compactMap(\.problem).first { throw problem }
        var sets: Document = [:]
        var unsets: Document = [:]
        var adds: Document = [:]
        var pulls: Document = [:]
        var incs: Document = [:]
        var seen: [String] = []
        for change in changes {
            let path = change.path
            // The resolved path, not the KeyPath: nothing resolves a KeyPath
            // through the `Model.id` requirement, but `\.id` on a concrete
            // `@Model` resolves to `"_id"`.
            precondition(
                path != "_id",
                "\(M.self): updateAll cannot change `_id`; Mongo refuses a change to a document's _id (ADR 0046)"
            )
            for earlier in seen {
                precondition(
                    !(path == earlier || path.hasPrefix(earlier + ".") || earlier.hasPrefix(path + ".")),
                    "\(M.self): updateAll changes `\(earlier)` and `\(path)` in one call; Mongo refuses overlapping paths (ADR 0046)"
                )
            }
            seen.append(path)
            switch change.kind {
            case .set(let value): sets[path] = value
            case .unset: unsets[path] = ""
            case .addToSet(let element): adds[path] = element
            case .pull(let element): pulls[path] = element
            case .increment(let amount): incs[path] = amount
            }
        }
        var update: Document = [:]
        if !sets.isEmpty { update["$set"] = sets }
        if !unsets.isEmpty { update["$unset"] = unsets }
        if !adds.isEmpty { update["$addToSet"] = adds }
        if !pulls.isEmpty { update["$pull"] = pulls }
        if !incs.isEmpty { update["$inc"] = incs }
        precondition(!update.isEmpty, "\(M.self): updateAll needs at least one change (ADR 0046)")
        return update
    }
}
