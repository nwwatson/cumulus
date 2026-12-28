import Foundation
import MongoKitten

extension Query {
    /// The value of one field of every matching document, in sort order,
    /// after `skip` and within `limit`, without loading the documents. Rails
    /// analogue: `relation.pluck(:id)`.
    ///
    /// ```swift
    /// let ids = try await Post.live.pluck(\.id, on: db)  // [ObjectID]
    /// ```
    ///
    /// One `find` with a projection of that field, so the server sends
    /// nothing else. Duplicates are kept. A field inside an `@Embedded` value
    /// works (`\.seo.title`).
    ///
    /// **A document that lacks the key reads as it does in `all(on:)`**: the
    /// field's declared default, else `nil` for an optional field, else a
    /// thrown error.
    ///
    /// A blank text search returns `[]` and sends nothing (ADR 0016 §3). A
    /// KeyPath that names no stored field, or an ``EncryptedString``, throws
    /// ``UnqueryableField``, as it does in `where`.
    ///
    /// The divergence from Rails (ADR 0102): fields are KeyPaths, so a
    /// misspelt one does not compile and each value has its field's type.
    /// There are no SQL fragments.
    ///
    /// - Throws: ``UnqueryableField`` for a KeyPath that cannot be queried,
    ///   and nothing is sent; ``PluckFailed`` when a document lacks a field that has no
    ///   default and is not optional; the decoder's error when a stored value
    ///   is not a `V`.
    public func pluck<V: Decodable & Sendable>(_ field: KeyPath<M, V>, on db: Database) async throws -> [V] {
        let field = try PluckedField(field)
        return try await pluckedRows([field.path], on: db).map { try field.value(in: $0) }
    }

    /// The values of two or more fields of every matching document, one tuple
    /// for each, without loading the documents. Rails analogue:
    /// `relation.pluck(:id, :loves_count)`.
    ///
    /// ```swift
    /// let rows = try await Post.live.pluck(\.id, \.lovesCount, on: db)  // [(ObjectID, Int)]
    /// for (id, loves) in rows { … }
    /// ```
    ///
    /// Everything else is as for one field: see ``pluck(_:on:)``.
    public func pluck<A: Decodable & Sendable, B: Decodable & Sendable, each V: Decodable & Sendable>(
        _ first: KeyPath<M, A>, _ second: KeyPath<M, B>, _ rest: repeat KeyPath<M, each V>, on db: Database
    ) async throws -> [(A, B, repeat each V)] {
        let first = try PluckedField(first)
        let second = try PluckedField(second)
        let rest = (repeat try PluckedField(each rest))
        var paths = [first.path, second.path]
        for field in repeat each rest { paths.append(field.path) }
        return try await pluckedRows(paths, on: db).map { row in
            (try first.value(in: row), try second.value(in: row), repeat try (each rest).value(in: row))
        }
    }

    /// Every matching document cut down to `paths`.
    private func pluckedRows(_ paths: [String], on db: Database) async throws -> [Document] {
        try checkRunnable()
        guard !isKnownEmpty else { return [] }
        return try await db.run { try await cursor(in: $0).project(Self.pluckProjection(paths)).drain() }
    }

    /// `{path: 1, …}`, with `_id: 0` unless it is asked for. A path inside
    /// another one is left out, since the outer one brings it and the server
    /// refuses a projection holding both.
    package static func pluckProjection(_ paths: [String]) -> Document {
        var projection: Document = [:]
        for path in paths where !paths.contains(where: { path.hasPrefix($0 + ".") }) {
            projection[path] = Int32(1)
        }
        if !paths.contains("_id") { projection["_id"] = Int32(0) }
        return projection
    }
}

/// A `pluck` that met a document without a field it cannot fill in: the field
/// has no declared default and is not optional, so `all(on:)` could not read
/// that document either.
///
/// Rails has no analogue: a SQL column always exists.
public struct PluckFailed<M: Model>: Error, Sendable, CustomStringConvertible {
    /// The dotted BSON path of the missing field.
    public let field: FieldPath

    package init(field: FieldPath) {
        self.field = field
    }

    /// Names the model and the field, and says what would fill it in.
    public var description: String {
        "pluck on \(M.self): a document in \"\(M.collection)\" has no \"\(field)\", which is not optional "
            + "and has no default. Give the property a default, or store the field."
    }
}

/// One field a `pluck` reads out of each projected document.
private struct PluckedField<M: Model, V: Decodable> {
    let keyPath: KeyPath<M, V>
    let path: String
    let keys: [String]

    init(_ keyPath: KeyPath<M, V>) throws {
        self.keyPath = keyPath
        path = try Condition<M>.queryPath(keyPath)
        keys = path.components(separatedBy: ".")
    }

    /// The field's value in `row`, or what a whole read would give when a key
    /// on the way to it is missing.
    func value(in row: Document) throws -> V {
        var current: Primitive = row
        for (index, key) in keys.enumerated() {
            // A stored null reads as a missing key, as the generated
            // `init(from:)` reads it for a defaulted or an optional property.
            guard let next = (current as? Document)?[key], !(next is Null) else {
                return try absentValue(keys[...index].joined(separator: "."))
            }
            current = next
        }
        return try BSONDecoder().decode(Plucked<V>.self, from: ["value": current]).value
    }

    /// The value when the key at `missing`, this field or an embedded value
    /// around it, is absent. Defaults are evaluated per document, as a whole
    /// read evaluates them, so `= Date()` is not one instant for every row.
    private func absentValue(_ missing: String) throws -> V {
        for fallback in M.fieldDefaults where fallback.path.string == missing {
            if let value = fallback.value(keyPath) as? V { return value }
        }
        if missing == path, let optional = V.self as? any AbsentAsNil.Type, let value = optional.absent as? V
        {
            return value
        }
        throw PluckFailed<M>(field: FieldPath(missing))
    }
}

/// One plucked value, wrapped because a decoder reads a document.
private struct Plucked<V: Decodable>: Decodable {
    let value: V
}

/// `Optional`, found at run time: a `V` that reads as `nil` when its key is
/// absent.
private protocol AbsentAsNil {
    static var absent: Self { get }
}

extension Optional: AbsentAsNil {
    static var absent: Self { nil }
}
