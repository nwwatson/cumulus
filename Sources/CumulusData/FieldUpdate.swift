import MongoKitten

/// One change `Query.updateAll(_:_:on:)` applies to every matching document:
/// a stored field set to a value, or unset, or an element added to or removed
/// from an array field. Build it with `set(_:to:)` on a KeyPath
/// (`.set(\.lastDigestAt, to: now)`), or with `addToSet(_:_:)` and
/// `pull(_:_:)` (`.addToSet(\.labelIDs, label.id)`, ADR 0054).
///
/// Rails analogue: one `attr: value` pair of `update_all(attr: value)`. The
/// divergence (ADR 0046 §2): the field is a KeyPath and the value is typed,
/// so a misspelt field, a field of another model, or a value of the wrong
/// type does not compile; there is no string or SQL-fragment form.
///
/// The path is resolved through the model's `fieldPath(_:)` and the value is
/// BSON-encoded when the change is built, as a ``Condition`` is, so a
/// `FieldUpdate` is a plain `Sendable` value. An embedded KeyPath
/// (`\.seo.title`) resolves to its dotted path; a KeyPath that is not a
/// stored field traps (ADR 0013 §2). A debug build prints a message naming
/// the model first; a release build stops without one (ADR 0021).
///
/// Setting an optional field to `nil` **unsets** it (`$unset`), never writes
/// `null`: `@Model` stores a `nil` optional as an absent key, so a document
/// written by `updateAll` stays identical to one written by `save`.
public struct FieldUpdate<M: Model>: Sendable, CustomStringConvertible {
    /// What the change does to its path (ADR 0046 §2, ADR 0054 §1).
    package enum Kind: Sendable {
        /// `$set` the path to an already-encoded value.
        case set(Primitive)
        /// `$unset` the path — what a `nil` optional is stored as.
        case unset
        /// `$addToSet` an already-encoded element to the array at the path.
        case addToSet(Primitive)
        /// `$pull` every element equal to an already-encoded value.
        case pull(Primitive)
    }

    /// The dotted BSON path of the field the change applies to.
    package let path: String
    /// What the change does to `path`.
    package let kind: Kind

    private init(path: String, kind: Kind) {
        self.path = path
        self.kind = kind
    }

    /// Sets the field to `value`. Rails analogue: `update_all(title: value)`.
    public static func set<V: Encodable>(_ keyPath: KeyPath<M, V>, to value: V) -> FieldUpdate {
        make(path: Condition<M>.path(keyPath), value: value)
    }

    /// Sets the optional field to `value`, or unsets it when `value` is
    /// `nil` — the absent key `@Model` stores for a `nil` optional. Rails
    /// analogue: `update_all(subscribers_notified_at: value)`.
    public static func set<V: Encodable>(_ keyPath: KeyPath<M, V?>, to value: V?) -> FieldUpdate {
        let path = Condition<M>.path(keyPath)
        guard let value else { return FieldUpdate(path: path, kind: .unset) }
        return make(path: path, value: value)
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
        let path = Condition<M>.path(keyPath)
        return FieldUpdate(path: path, kind: .addToSet(Condition<M>.bson(element, at: path)))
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
        let path = Condition<M>.path(keyPath)
        return FieldUpdate(path: path, kind: .pull(Condition<M>.bson(element, at: path)))
    }

    /// Encodes `value` at `path`; a value that encodes as `null` (a `nil`
    /// reaching the non-optional overload through a generic `V == T?`)
    /// unsets rather than writing `null`.
    private static func make(path: String, value: some Encodable) -> FieldUpdate {
        let primitive = Condition<M>.bson(value, at: path)
        if primitive is Null { return FieldUpdate(path: path, kind: .unset) }
        return FieldUpdate(path: path, kind: .set(primitive))
    }

    /// The update document this change alone sends: `["$set": [path: value]]`,
    /// `["$unset": [path: ""]]`, `["$addToSet": [path: element]]` or
    /// `["$pull": [path: element]]`.
    package var document: Document { Self.updateDocument([self]) }

    /// The update document, rendered for logs and test failures.
    public var description: String { document.debugDescription }

    /// One update document for `changes`, in order: every set under one
    /// `$set`, every unset under one `$unset`, every add under one
    /// `$addToSet`, every pull under one `$pull`, an empty operator omitted.
    ///
    /// Traps — a programmer error, caught before anything is sent — when a
    /// change targets `_id` (Mongo refuses it, code 66) or when two changes
    /// overlap: the same path, or a path and its own sub-path (Mongo refuses
    /// the conflict, code 40). A debug build prints a message naming the
    /// model first; a release build stops without one (ADR 0021).
    package static func updateDocument(_ changes: [FieldUpdate]) -> Document {
        var sets: Document = [:]
        var unsets: Document = [:]
        var adds: Document = [:]
        var pulls: Document = [:]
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
            }
        }
        var update: Document = [:]
        if !sets.isEmpty { update["$set"] = sets }
        if !unsets.isEmpty { update["$unset"] = unsets }
        if !adds.isEmpty { update["$addToSet"] = adds }
        if !pulls.isEmpty { update["$pull"] = pulls }
        precondition(!update.isEmpty, "\(M.self): updateAll needs at least one change (ADR 0046)")
        return update
    }
}
