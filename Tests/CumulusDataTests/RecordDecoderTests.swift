import CumulusData
import Foundation
import MongoKitten
import Testing

/// `RecordDecoder` must be indistinguishable from the library's decoder, so
/// each test decodes the same document through both and compares the value or
/// the error.
@Suite("RecordDecoder")
struct RecordDecoderTests {
    private func agree<T: Decodable>(_ type: T.Type, _ document: Document, _ note: Comment) {
        func outcome(_ decode: () throws -> T) -> String {
            do { return "value: \(text(try decode()))" } catch { return "error: \(error)" }
        }
        let expected = outcome { try BSONDecoder().decode(type, from: document) }
        #expect(outcome { try RecordDecoder().decode(type, from: document) } == expected, note)
    }

    private static let id = ObjectID("65a0000000000000000000aa")!

    /// A `Decimal128`, which has no public initializer: `{"d": …}` from bytes.
    private static let decimal: any Primitive = Document(
        data: Data([24, 0, 0, 0, 0x13, 0x64, 0, 1] + [UInt8](repeating: 0, count: 16)))["d"]!

    /// One value of every kind a document can hold.
    private static let samples: [(String, any Primitive)] = [
        ("string", "words"), ("empty string", ""), ("digits", "42"), ("hex id", id.hexString),
        ("int64", 7), ("large int64", Int(Int32.max) + 1), ("negative", -3), ("int32", Int32(9)),
        ("double", 2.5), ("whole double", 4.0), ("true", true), ("false", false),
        ("date", Date(timeIntervalSince1970: 1_700_000_000.123)), ("id", id), ("null", Null()),
        ("document", ["a": "x", "n": 1] as Document), ("array", ["x", "y"] as Document),
        ("ids", [id, id] as Document), ("binary", Binary(buffer: ByteBuffer(bytes: [1, 2, 3]))),
        ("decimal", decimal), ("regex", RegularExpression(pattern: "a", options: "i")),
    ]

    private func agreeOnEverySample<T: Codable & Sendable>(_ type: T.Type) {
        for (name, value) in Self.samples {
            agree(Holder<T>.self, ["v": value], "\(type) from \(name)")
            agree(Holder<T?>.self, ["v": value], "\(type)? from \(name)")
            agree(OptionalHolder<T>.self, ["v": value], "optional \(type) from \(name)")
            agree(Concrete.self, ["string": value], "concrete string from \(name)")
        }
        agree(Holder<T>.self, [:], "\(type) from a missing key")
        agree(OptionalHolder<T>.self, [:], "optional \(type) from a missing key")
    }

    @Test("every type from every kind of value: the library's value or the library's error")
    func everyPair() {
        agreeOnEverySample(String.self)
        agreeOnEverySample(Int.self)
        agreeOnEverySample(Int32.self)
        agreeOnEverySample(Int64.self)
        agreeOnEverySample(UInt8.self)
        agreeOnEverySample(Bool.self)
        agreeOnEverySample(Double.self)
        agreeOnEverySample(Float.self)
        agreeOnEverySample(Date.self)
        agreeOnEverySample(ObjectID.self)
        agreeOnEverySample(Data.self)
        agreeOnEverySample(URL.self)
        agreeOnEverySample(Decimal.self)
        agreeOnEverySample([String].self)
        agreeOnEverySample([ObjectID].self)
        agreeOnEverySample([String: String].self)
        agreeOnEverySample(Color.self)
        agreeOnEverySample(Level.self)
        agreeOnEverySample(Inner.self)
        agreeOnEverySample([Inner].self)
    }

    @Test("the containers' concrete methods, which synthesized Codable calls, agree too")
    func concrete() {
        for key in Concrete.CodingKeys.allCases {
            for (name, value) in Self.samples {
                var document: Document = [
                    "string": "a", "int": 1, "bool": true, "double": 1.5, "float": 1.5, "int8": 1, "uint": 1,
                ]
                document[key.rawValue] = value
                agree(Concrete.self, document, "\(key) from \(name)")
                document[key.rawValue] = nil
                agree(Concrete.self, document, "\(key) missing")
            }
        }
    }

    @Test("a model with defaults, optionals, an enum and an @Embedded value, whatever its keys' order")
    func model() throws {
        let full: [(String, any Primitive)] = [
            ("_id", Self.id), ("title", "T"), ("count", Int32(3)), ("color", "red"),
            ("inner", ["a": "x", "n": 2] as Document), ("tagIDs", [Self.id] as Document),
            ("at", Date(timeIntervalSince1970: 1)), ("unknown", "kept out"),
        ]
        func document(_ pairs: [(String, any Primitive)]) -> Document {
            var document = Document()
            for (key, value) in pairs { document[key] = value }
            return document
        }
        agree(DecodedRecord.self, document(full), "declared order")
        agree(DecodedRecord.self, document(full.reversed()), "reversed")
        for index in full.indices {
            var fewer = full
            fewer.remove(at: index)
            agree(DecodedRecord.self, document(fewer), "without \(full[index].0)")
            var nulled = full
            nulled[index].1 = Null()
            agree(DecodedRecord.self, document(nulled), "null \(full[index].0)")
        }
        let decoded = try RecordDecoder().decode(DecodedRecord.self, from: document(full))
        #expect(decoded.count == 3 && decoded.color == .red && decoded.inner.n == 2 && decoded.note == nil)
    }

    @Test("of two values under one key the first counts, and a key outside ASCII is matched by its bytes")
    func oddKeys() throws {
        // {"v": "first", "v": "second"}: no Document API writes this.
        func entry(_ key: [UInt8], _ value: String) -> [UInt8] {
            [2] + key + [0, UInt8(value.utf8.count + 1), 0, 0, 0] + Array(value.utf8) + [0]
        }
        func raw(_ entries: [[UInt8]]) -> Document {
            let body: [UInt8] = Array(entries.joined()) + [0]
            return Document(data: Data([UInt8(body.count + 4), 0, 0, 0] as [UInt8] + body))
        }
        let twice = raw([entry(Array("v".utf8), "first"), entry(Array("v".utf8), "second")])
        agree(Holder<String>.self, twice, "a repeated key")
        #expect(try RecordDecoder().decode(Holder<String>.self, from: twice).v == "first")

        let composed: [UInt8] = [0xC3, 0xA9]
        let decomposed: [UInt8] = [0x65, 0xCC, 0x81]
        let accents = raw([entry(decomposed, "decomposed"), entry(composed, "composed")])
        agree(Accented.self, accents, "é in two spellings")
    }

    @Test("a type that asks for another container, or for all the keys, gets the library's")
    func otherContainers() {
        let document: Document = ["a": "x", "b": "y"]
        agree([String: String].self, document, "a dictionary")
        agree(Keys.self, document, "allKeys")
        agree([String].self, ["x", "y"] as Document, "an array")
        agree(String.self, document, "a single value")
        agree(
            Nested.self, ["inner": ["a": "x"] as Document, "list": ["p", "q"] as Document],
            "nested containers")
    }
}

/// `value` printed, a dictionary by its sorted keys: two equal dictionaries
/// can print their keys in different orders.
private func text(_ value: Any) -> String {
    guard let pairs = value as? [String: String] else { return "\(value)" }
    return "\(pairs.sorted { $0.key < $1.key })"
}

private struct Holder<T: Codable & Sendable>: Codable, CustomStringConvertible {
    var v: T
    var description: String { text(v) }
}
private struct OptionalHolder<T: Codable & Sendable>: Codable, CustomStringConvertible {
    var v: T?
    var description: String { text(v as Any) }
}
private enum Color: String, Codable { case red, blue, words }
private enum Level: Int, Codable { case low = 7, high = 9 }
private struct Accented: Codable { var é: String }

private struct Concrete: Codable {
    var string: String
    var int: Int
    var bool: Bool
    var double: Double
    var float: Float
    var int8: Int8
    var uint: UInt
    var maybe: String?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case string, int, bool, double, float, int8, uint, maybe
    }
}

private struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

private struct Keys: Decodable {
    var names: [String]
    init(from decoder: any Decoder) throws {
        names = try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue)
    }
}

private struct Nested: Decodable {
    var a: String
    var first: String
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        a = try c.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey(stringValue: "inner"))
            .decode(String.self, forKey: AnyKey(stringValue: "a"))
        var list = try c.nestedUnkeyedContainer(forKey: AnyKey(stringValue: "list"))
        first = try list.decode(String.self)
    }
}

@Embedded
private struct Inner: Equatable {
    var a: String
    var n: Int = 5
}

@Model("record_decoder_records")
private struct DecodedRecord {
    var id: ObjectID
    var title: String
    var count: Int = 1
    var color: Color = .blue
    var inner: Inner
    var tagIDs: [ObjectID] = []
    var at: Date
    var note: String?
}
