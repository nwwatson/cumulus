import Foundation
import MongoKitten

/// Decodes stored documents, giving what `BSONDecoder` gives, faster.
///
/// The library's keyed container searches the document from its start for
/// every key, so its cost grows with the square of the number of fields: a
/// model of 30 fields took 32 µs, and takes 6 µs here. This
/// decoder walks the document once and answers from what it found.
///
/// It answers only what needs no judgement: a value stored in the very type
/// the property has, and a key that is absent or null. Everything else (a
/// conversion, an enum, an `@Embedded` value, an array, a missing required
/// key and every error) is the library's own answer, from its own decoder
/// over the same document.
///
/// Rails analogue: none; `ActiveModel::AttributeSet` reads a row's columns by
/// index.
package struct RecordDecoder: Sendable {
    private let library = BSONDecoder()

    package init() {}

    package func decode<T: Decodable>(_ type: T.Type, from document: Document) throws -> T {
        guard let values = Self.values(of: document) else { return try library.decode(type, from: document) }
        return try T(from: Record(values: values, document: document, library: library))
    }

    /// The document's values by key, or `nil` when a dictionary cannot stand
    /// in for the library's search: a value the library cannot read, and a
    /// key outside ASCII, which `String` compares by canonical equivalence
    /// and the library by its bytes. Of two values under one key the first
    /// counts, as in the library's search.
    private static func values(of document: Document) -> [String: any Primitive]? {
        var pairs = document.pairs
        var values: [String: any Primitive] = [:]
        values.reserveCapacity(pairs.count)
        while let pair = pairs.next() {
            guard pair.key.utf8.allSatisfy({ $0 < 0x80 }) else { return nil }
            if let first = values.updateValue(pair.value, forKey: pair.key) { values[pair.key] = first }
        }
        return pairs.isDrained ? values : nil
    }
}

extension QueryCursor where Element == Document {
    /// The cursor's documents as values of `type`: the library's
    /// `decode(_:)`, through ``RecordDecoder``.
    func decodeRecords<T: Decodable>(_ type: T.Type) -> MappedCursor<Self, T> {
        let decoder = RecordDecoder()
        return map { try decoder.decode(type, from: $0) }
    }
}

/// One document being decoded. Lives only inside ``RecordDecoder/decode(_:from:)``.
private final class Record: Decoder {
    let values: [String: any Primitive]
    private let document: Document
    private let library: BSONDecoder

    /// The library's decoder over the same document, made when first needed.
    private var fallback: (any Decoder)?

    init(values: [String: any Primitive], document: Document, library: BSONDecoder) {
        self.values = values
        self.document = document
        self.library = library
    }

    func libraryDecoder() throws -> any Decoder {
        if let fallback { return fallback }
        let made = try library.decode(LibraryDecoder.self, from: document).decoder
        fallback = made
        return made
    }

    var codingPath: [any CodingKey] { [] }
    var userInfo: [CodingUserInfoKey: Any] { library.userInfo }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        KeyedDecodingContainer(RecordContainer<Key>(record: self))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        try libraryDecoder().unkeyedContainer()
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer {
        try libraryDecoder().singleValueContainer()
    }
}

/// Takes hold of the decoder it is decoded from.
private struct LibraryDecoder: Decodable {
    let decoder: any Decoder

    init(from decoder: any Decoder) throws {
        self.decoder = decoder
    }
}

private struct RecordContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let record: Record

    var codingPath: [any CodingKey] { [] }

    private func library() throws -> KeyedDecodingContainer<Key> {
        try record.libraryDecoder().container(keyedBy: Key.self)
    }

    var allKeys: [Key] { (try? library().allKeys) ?? [] }

    /// `false` for a stored null too, as the library answers.
    func contains(_ key: Key) -> Bool {
        guard let value = record.values[key.stringValue] else { return false }
        return !(value is Null)
    }

    func decodeNil(forKey key: Key) throws -> Bool { !contains(key) }

    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool {
        try record.values[key.stringValue] as? Bool ?? library().decode(type, forKey: key)
    }

    func decode(_ type: String.Type, forKey key: Key) throws -> String {
        try record.values[key.stringValue] as? String ?? library().decode(type, forKey: key)
    }

    func decode(_ type: Double.Type, forKey key: Key) throws -> Double {
        try record.values[key.stringValue] as? Double ?? library().decode(type, forKey: key)
    }

    func decode(_ type: Int.Type, forKey key: Key) throws -> Int {
        switch record.values[key.stringValue] {
        case let value as Int: value
        case let value as Int32: Int(value)
        default: try library().decode(type, forKey: key)
        }
    }

    func decode(_ type: Float.Type, forKey key: Key) throws -> Float {
        try library().decode(type, forKey: key)
    }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try library().decode(type, forKey: key) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 {
        try library().decode(type, forKey: key)
    }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 {
        try library().decode(type, forKey: key)
    }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 {
        try library().decode(type, forKey: key)
    }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try library().decode(type, forKey: key) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 {
        try library().decode(type, forKey: key)
    }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 {
        try library().decode(type, forKey: key)
    }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 {
        try library().decode(type, forKey: key)
    }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 {
        try library().decode(type, forKey: key)
    }

    /// The generated `init(from:)` decodes every property through this one,
    /// so it tells the plain types apart itself.
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        try decode(type, record.values[key.stringValue], forKey: key)
    }

    func decodeIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        guard let value = record.values[key.stringValue], !(value is Null) else { return nil }
        return try decode(type, value, forKey: key)
    }

    /// `value`, stored under `key`, as a `T`.
    private func decode<T: Decodable>(_ type: T.Type, _ value: (any Primitive)?, forKey key: Key) throws -> T
    {
        if let value, Self.isPlain(type) {
            if let value = value as? T { return value }
            // MongoDB stores a small integer it computed, such as an
            // `$inc` from a 32-bit value, as an `Int32`.
            if let value = value as? Int32, let value = Int(value) as? T { return value }
        }
        return try library().decode(type, forKey: key)
    }

    /// Whether a stored value of this very type is the property's value.
    private static func isPlain<T>(_ type: T.Type) -> Bool {
        type == String.self || type == ObjectId.self || type == Date.self || type == Int.self
            || type == Bool.self || type == Double.self
    }

    func nestedContainer<Nested: CodingKey>(keyedBy type: Nested.Type, forKey key: Key) throws
        -> KeyedDecodingContainer<Nested>
    {
        try library().nestedContainer(keyedBy: type, forKey: key)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        try library().nestedUnkeyedContainer(forKey: key)
    }

    func superDecoder() throws -> any Decoder { try library().superDecoder() }

    func superDecoder(forKey key: Key) throws -> any Decoder { try library().superDecoder(forKey: key) }
}
