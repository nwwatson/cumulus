import MongoKitten

/// One condition on a model's stored fields — what `where(_:...)` takes.
/// Build it with a comparison operator on a KeyPath (`\.featured == true`,
/// `\.publishedAt <= .now`) or a static factory (`.in(\.status,
/// [.published, .scheduled])`).
///
/// Rails analogue: the hash and range conditions of `where` (`where(featured:
/// true)`, `where(published_at: ..Time.current)`) and `where.not`. The
/// divergence (ADR 0013 §3): fields are KeyPaths resolved through the
/// model's generated `fieldPath(_:)`, so a misspelt field or a value of the
/// wrong type does not compile, and a KeyPath rooted at another model does
/// not either.
///
/// Rails' word for a `where` argument. Not `Predicate`: Foundation declares that (ADR 0023).
///
/// The value is BSON-encoded when the condition is built, so a `Condition`
/// is a plain `Sendable` value with no reference to the Swift value it was
/// built from. A KeyPath that is not a stored field (a computed property, a
/// path into an array element or through an optional) compiles, and so does
/// one to an ``EncryptedString`` field, whose random-nonce ciphertext matches
/// nothing (ADR 0073 decision 6). A query with such a condition throws
/// ``UnqueryableField`` when it runs, and sends nothing (ADR 0111). A value
/// that does not encode as BSON makes it throw ``InvalidQuery`` (ADR 0112).
public struct Condition<M: Model>: Sendable, CustomStringConvertible {
    /// The filter fragment this condition contributes, as Mongo reads it.
    package let document: Document
    /// Why this condition cannot run, if its KeyPath cannot be queried. A
    /// query that takes the condition carries it, and every terminal throws
    /// it before anything is sent (ADR 0111).
    package let problem: (any Error)?

    package init(_ document: Document) {
        self.document = document
        self.problem = nil
    }

    /// A condition that cannot run. Its fragment matches no document, so
    /// even code that sent it without reading `problem` would touch nothing.
    private init(problem: any Error) {
        self.document = ["$expr": false]
        self.problem = problem
    }

    /// The filter fragment, rendered for logs and test failures; what is
    /// wrong, for a condition that cannot run.
    public var description: String {
        problem.map { "<\($0)>" } ?? document.debugDescription
    }

    /// The dotted BSON path of `keyPath`, or a thrown ``UnqueryableField``:
    /// what a query resolves a KeyPath through (ADR 0111).
    static func queryPath(_ keyPath: PartialKeyPath<M>) throws(UnqueryableField<M>) -> String {
        guard let path = M.fieldPath(keyPath) else {
            throw UnqueryableField(keyPath: "\(keyPath)", reason: .notStored)
        }
        let valueType = type(of: keyPath).valueType
        if valueType == EncryptedString.self || valueType == EncryptedString?.self {
            throw UnqueryableField(keyPath: "\\\(M.self).\(path.string)", reason: .encrypted)
        }
        return path.string
    }

    /// The dotted BSON path of `keyPath`, or a trap: what a model's
    /// `indexes` resolve through. A debug build
    /// prints a message naming the model first; a release build stops without
    /// one (ADR 0021).
    static func path(_ keyPath: PartialKeyPath<M>) -> String {
        do {
            return try queryPath(keyPath)
        } catch {
            preconditionFailure(error.description)
        }
    }

    /// The condition `fragment` builds from the path of `keyPath`, or one
    /// that carries why there is no such path.
    private static func at(_ keyPath: PartialKeyPath<M>, _ fragment: (String) throws -> Document) -> Condition
    {
        do {
            return Condition(try fragment(try queryPath(keyPath)))
        } catch {
            return Condition(problem: error)
        }
    }

    /// `value` as BSON, or a thrown ``InvalidQuery`` when it does not encode
    /// (ADR 0112); a value that encodes nothing is `null`.
    static func bson(_ value: some Encodable, at path: String) throws(InvalidQuery<M>) -> Primitive {
        do {
            return try BSONEncoder().encodePrimitive(value) ?? Null()
        } catch {
            throw InvalidQuery(.unencodableValue(FieldPath(path), message: "\(error)"))
        }
    }

    /// `documents` as a BSON array, for `$and` and `$or`.
    static func array(_ documents: [Document]) -> Document {
        Document(array: documents)
    }

    /// `{path: value}` for a KeyPath and an already-encoded value.
    static func field(_ keyPath: PartialKeyPath<M>, _ value: Primitive) -> Condition {
        at(keyPath) { [$0: value] }
    }

    /// `{path: value}`, encoding `value` at the path.
    static func equal(_ keyPath: PartialKeyPath<M>, _ value: some Encodable) -> Condition {
        at(keyPath) { [$0: try bson(value, at: $0)] }
    }

    /// `{path: {op: value}}`, encoding `value` at the path.
    static func field(_ keyPath: PartialKeyPath<M>, _ op: String, _ value: some Encodable) -> Condition {
        at(keyPath) { [$0: [op: try bson(value, at: $0)] as Document] }
    }

    /// `{path: {op: [values]}}`, encoding each value at the path. Not
    /// ``field(_:_:_:)`` with the whole array, whose encoding slows down with
    /// the square of the count (#701). It sends what that encoding sends,
    /// which leaves out a `nil` among the values.
    static func list(_ keyPath: PartialKeyPath<M>, _ op: String, _ values: [some Encodable]) -> Condition {
        at(keyPath) { path in
            let encoded = try values.compactMap { value -> (any Primitive)? in
                let primitive = try bson(value, at: path)
                return primitive is Null && !(value is Null) ? nil : primitive
            }
            return [path: [op: Document(array: encoded)] as Document]
        }
    }
}

// MARK: - Factories

extension Condition {
    /// The field's value is one of `values`. Rails analogue:
    /// `where(status: [:published, :scheduled])`.
    public static func `in`<V: Encodable>(_ keyPath: KeyPath<M, V>, _ values: [V]) -> Condition {
        list(keyPath, "$in", values)
    }

    /// The optional field's value is one of `values`; a missing or `nil`
    /// field is never in the list.
    public static func `in`<V: Encodable>(_ keyPath: KeyPath<M, V?>, _ values: [V]) -> Condition {
        list(keyPath, "$in", values)
    }

    /// The field's value is none of `values`. Rails analogue:
    /// `where.not(status: [...])`. Like every Mongo negation, a document
    /// lacking the field matches.
    public static func notIn<V: Encodable>(_ keyPath: KeyPath<M, V>, _ values: [V]) -> Condition {
        list(keyPath, "$nin", values)
    }

    /// The optional field's value is none of `values`; a document lacking
    /// the field (or holding `nil`) matches.
    public static func notIn<V: Encodable>(_ keyPath: KeyPath<M, V?>, _ values: [V]) -> Condition {
        list(keyPath, "$nin", values)
    }

    /// The array field has `element` among its elements. Rails analogue: a
    /// join through `post_tags` (`joins(:tags).where(tags: {id: tag})`).
    public static func contains<E: Encodable>(_ keyPath: KeyPath<M, [E]>, _ element: E) -> Condition {
        equal(keyPath, element)
    }

    /// The array field shares at least one element with `values`. Rails
    /// analogue: `joins(:tags).where(tags: {id: ids}).distinct` — the
    /// candidate set of `Post#related_posts` (ADR 0013 §9).
    public static func containsAny<E: Encodable>(_ keyPath: KeyPath<M, [E]>, _ values: [E]) -> Condition {
        list(keyPath, "$in", values)
    }

    /// The array field shares no element with `values` (`$nin`). A document
    /// whose array is empty or missing matches, and an empty `values`
    /// matches every document. Rails analogue: `where.not(id:
    /// SubscriberLabeling.where(subscriber_label_id: ids).select(:subscriber_id))`
    /// — Prose's `none_of` segment criterion (ADR 0054 §2).
    public static func containsNone<E: Encodable>(_ keyPath: KeyPath<M, [E]>, _ values: [E]) -> Condition {
        list(keyPath, "$nin", values)
    }

    /// The string field has `substring` somewhere in it. Rails analogue:
    /// `where("title LIKE ?", "%#{sanitize_sql_like(q)}%")` (ADR 0059).
    ///
    /// ```swift
    /// newsletters = newsletters.where(.contains(\.title, search, caseSensitive: false))
    /// ```
    ///
    /// `substring` is literal: every regular-expression metacharacter in it
    /// is escaped, so `%`, `.` or `(` typed into a search box match
    /// themselves. `caseSensitive: false` folds case as Mongo's `i` option
    /// does: ASCII, as SQLite's `LIKE`, and the Unicode letters Mongo's
    /// PCRE folds. An empty `substring` matches every document whose field
    /// is a string. No index serves the match; it is for admin lists, and
    /// public search is `Query.text` (ADR 0016). The server refuses a
    /// pattern over 32,764 bytes, and escaping can double the length, so a
    /// caller taking unbounded input should cap it first.
    public static func contains(
        _ keyPath: KeyPath<M, String>, _ substring: String, caseSensitive: Bool = true
    ) -> Condition {
        substringMatch(keyPath, substring, caseSensitive: caseSensitive)
    }

    /// The optional string field has `substring` somewhere in it; a `nil` or
    /// missing field never matches. See the non-optional overload.
    public static func contains(
        _ keyPath: KeyPath<M, String?>, _ substring: String, caseSensitive: Bool = true
    ) -> Condition {
        substringMatch(keyPath, substring, caseSensitive: caseSensitive)
    }

    /// `{path: {$regex: <escaped>}}`, with `$options: "i"` when case is folded.
    private static func substringMatch(
        _ keyPath: PartialKeyPath<M>, _ substring: String, caseSensitive: Bool
    ) -> Condition {
        var match: Document = ["$regex": literalPattern(substring)]
        if !caseSensitive { match["$options"] = "i" }
        return field(keyPath, match)
    }

    /// `text` as a PCRE pattern matching exactly that text: each
    /// metacharacter gets a backslash. Walks Unicode scalars, not
    /// `Character`s: a metacharacter with a combining mark or emoji
    /// selector after it (`*️⃣`, `.` + U+0301) is one `Character` that
    /// equals no metacharacter, yet the server reads its first scalar as one.
    static func literalPattern(_ text: String) -> String {
        var pattern = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            // The server refuses a pattern holding a NUL byte; PCRE's `\x00`
            // escape matches one without putting it in the pattern.
            if scalar == "\0" {
                pattern.append(contentsOf: "\\x00".unicodeScalars)
                continue
            }
            if "\\^$.|?*+()[]{}-/#".unicodeScalars.contains(scalar) { pattern.append("\\") }
            pattern.append(scalar)
        }
        return String(pattern)
    }

    /// The document has the field at all (a stored `nil` counts, a missing
    /// key does not). Rails has no analogue — a SQL column always exists;
    /// Mongo's `$exists`.
    public static func exists(_ keyPath: PartialKeyPath<M>) -> Condition {
        field(keyPath, "$exists", true)
    }

    /// Any one of `conditions` holds. Rails analogue: `a.or(b)`
    /// (`published.where(...).or(scheduled.where(...))`).
    public static func or(_ conditions: Condition...) -> Condition {
        if let problem = conditions.firstProblem() { return Condition(problem: problem) }
        return Condition(["$or": array(conditions.map(\.document))])
    }
}

extension Array {
    /// The first of these conditions that cannot run, by what is wrong.
    func firstProblem<M>() -> (any Error)? where Element == Condition<M> {
        lazy.compactMap(\.problem).first
    }
}

// MARK: - Equality

/// The field equals `value`. Rails analogue: `where(title: value)`.
public func == <M: Model, V: Encodable>(keyPath: KeyPath<M, V>, value: V) -> Condition<M> {
    Condition.equal(keyPath, value)
}

/// The optional field holds `value`; a missing or `nil` field never does.
/// Rails analogue: `where(published_at: value)`.
public func == <M: Model, V: Encodable>(keyPath: KeyPath<M, V?>, value: V) -> Condition<M> {
    Condition.equal(keyPath, value)
}

/// The optional field is `nil` or absent — `@Model` stores `nil` as an
/// absent key, and `{field: null}` matches both. Rails analogue:
/// `where(category_id: nil)`.
public func == <M: Model, V>(keyPath: KeyPath<M, V?>, _: _OptionalNilComparisonType) -> Condition<M> {
    Condition.field(keyPath, Null())
}

/// The field equals an optional value; a `nil` value matches nothing. The
/// shape of a hand-written reference accessor (`var category:
/// Query<Category> { Category.where(\.id == categoryID) }`, ADR 0013 §5).
/// Rails analogue: `belongs_to :category, optional: true`.
public func == <M: Model, V: Encodable>(keyPath: KeyPath<M, V>, value: V?) -> Condition<M> {
    guard let value else {
        return Condition.field(keyPath, "$in", [V]())
    }
    return Condition.equal(keyPath, value)
}

/// The field does not equal `value`. Rails analogue: `where.not(title:
/// value)`. Mongo's `$ne` also matches a document that lacks the field, so
/// on an optional field `\.handle != ""` matches a missing handle too —
/// write `\.handle != nil, \.handle != ""` for Rails' `where.not(handle:
/// [nil, ""])`.
public func != <M: Model, V: Encodable>(keyPath: KeyPath<M, V>, value: V) -> Condition<M> {
    Condition.field(keyPath, "$ne", value)
}

/// The optional field does not hold `value`; a missing or `nil` field
/// matches (see the non-optional overload).
public func != <M: Model, V: Encodable>(keyPath: KeyPath<M, V?>, value: V) -> Condition<M> {
    Condition.field(keyPath, "$ne", value)
}

/// The optional field is present and not `nil`. Rails analogue:
/// `where.not(category_id: nil)`.
public func != <M: Model, V>(keyPath: KeyPath<M, V?>, _: _OptionalNilComparisonType) -> Condition<M> {
    Condition.field(keyPath, "$ne", Null())
}

// MARK: - Ordering

/// The field is less than `value`. Rails analogue: `where(position:
/// ...value)`.
public func < <M: Model, V: Encodable & Comparable>(keyPath: KeyPath<M, V>, value: V) -> Condition<M> {
    Condition.field(keyPath, "$lt", value)
}

/// The optional field is less than `value`; a missing or `nil` field never
/// is (Mongo's range semantics, the same as SQL's `NULL`).
public func < <M: Model, V: Encodable & Comparable>(keyPath: KeyPath<M, V?>, value: V) -> Condition<M> {
    Condition.field(keyPath, "$lt", value)
}

/// The field is at most `value`. Rails analogue: `where(published_at:
/// ..Time.current)`.
public func <= <M: Model, V: Encodable & Comparable>(keyPath: KeyPath<M, V>, value: V) -> Condition<M> {
    Condition.field(keyPath, "$lte", value)
}

/// The optional field is at most `value`; a missing or `nil` field never
/// is — `\.publishedAt <= .now` excludes unpublished drafts, as Rails'
/// `where(published_at: ..Time.current)` does.
public func <= <M: Model, V: Encodable & Comparable>(keyPath: KeyPath<M, V?>, value: V) -> Condition<M> {
    Condition.field(keyPath, "$lte", value)
}

/// The field is greater than `value`. Rails analogue: `where(position:
/// (value + 1)..)` / `where("published_at > ?", value)`.
public func > <M: Model, V: Encodable & Comparable>(keyPath: KeyPath<M, V>, value: V) -> Condition<M> {
    Condition.field(keyPath, "$gt", value)
}

/// The optional field is greater than `value`; a missing or `nil` field
/// never is.
public func > <M: Model, V: Encodable & Comparable>(keyPath: KeyPath<M, V?>, value: V) -> Condition<M> {
    Condition.field(keyPath, "$gt", value)
}

/// The field is at least `value`. Rails analogue: `where(position:
/// value..)`.
public func >= <M: Model, V: Encodable & Comparable>(keyPath: KeyPath<M, V>, value: V) -> Condition<M> {
    Condition.field(keyPath, "$gte", value)
}

/// The optional field is at least `value`; a missing or `nil` field never
/// is.
public func >= <M: Model, V: Encodable & Comparable>(keyPath: KeyPath<M, V?>, value: V) -> Condition<M> {
    Condition.field(keyPath, "$gte", value)
}
