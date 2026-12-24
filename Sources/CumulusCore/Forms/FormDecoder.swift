import Foundation
import Vapor

/// Decodes a URL-encoded form into a flat `Decodable` Draft with the rules of
/// ADR 0027 decision 3 and ADR 0028 decisions 5 and 7. `req.form` calls it.
///
/// It wraps Vapor's `URLEncodedFormDecoder` in a forwarding `Decoder` that
/// applies the rules at each key and each array element:
///
/// - A blank value is nil for an optional field only; a required `String`
///   keeps `""`.
/// - Every string, in an array too, has `\r\n` turned into `\n`.
/// - `Bool`, `Date` and the standard numeric types go to Vapor's own
///   container: an absent `Bool` is false only there, and a `Date` reaches
///   the date strategy there (`datetime-local` or `date`, ADR 0058).
/// - A `Decimal` is read here, strictly (``parseDecimal(_:)``): Vapor's
///   `Decimal(string:)` stops at the first character it can't read, so
///   `12abc` would be saved as 12.
/// - Any other type (an enum, an `ObjectID`, a single-value wrapper, an
///   array) is decoded from Vapor's `superDecoder`, rewrapped, so a string
///   inside it is normalized too.
///
/// A multipart body (ADR 0069 decision 5) goes through the same path: its
/// text parts are re-encoded as one URL-encoded form, so every rule above is
/// the same code, and its file parts travel beside it. Only a top-level
/// ``UploadedFile`` field reads a file part; a file part under any other
/// field, or a text value under an `UploadedFile` field, is a type mismatch.
/// A blank one of either is a blank value: an empty file input under an
/// optional field of any type, or a blank text value under an
/// `UploadedFile?` field, is nil.
///
/// `package` so CumulusTesting's `RenderedForm.decode` calls this same
/// function (ADR 0028 decision 2).
package enum FormDecoder {
    /// Decodes `body` — the URL-encoded form, as sent — as a `T`, with
    /// `files` the file parts a multipart body carried beside it (none for a
    /// URL-encoded body).
    ///
    /// Every failure is a ``FormError``; no underlying error, whose text can
    /// echo the submitted input, escapes.
    package static func decode<T: Decodable>(
        _: T.Type, fromURLEncoded body: String, files: [String: MultipartBody.FileField] = [:]
    ) throws(FormError) -> T {
        // No separators: Vapor's default also splits an array's values on `,`
        // and `|`, so one `key[]` field could become two elements (#575).
        let decoder = URLEncodedFormDecoder(
            configuration: .init(
                arraySeparators: [], dateDecodingStrategy: .custom(Self.datetimeLocal)))
        do {
            let userInfo: [CodingUserInfoKey: any Sendable] = files.isEmpty ? [:] : [filesKey: files]
            return try decoder.decode(Envelope<T>.self, from: body, userInfo: userInfo).value
        } catch let error as DecodingError {
            throw Self.formError(for: error)
        } catch {
            // `URLEncodedFormError`: a malformed key, or nesting too deep.
            throw .unreadable
        }
    }

    /// Decodes a multipart `body` an upload route read as a `T`, under the
    /// same rules as a URL-encoded one.
    package static func decode<T: Decodable>(_: T.Type, from body: MultipartBody) throws(FormError) -> T {
        try decode(T.self, fromURLEncoded: body.urlEncodedText, files: body.files)
    }

    /// Where the file parts ride into the forwarding decoder.
    fileprivate static let filesKey = CodingUserInfoKey(rawValue: "cumulus.formFiles")!

    /// The field a `DecodingError` names, as the Draft's own property name:
    /// only the first element of the coding path, so nothing beneath it —
    /// which could be input-derived — is ever reported.
    private static func formError(for error: DecodingError) -> FormError {
        let context: DecodingError.Context
        let missing: Bool
        switch error {
        case .keyNotFound(let key, let found):
            // A key that is absent at the top level has an empty path.
            guard let field = (found.codingPath.first ?? key).stringValue.nonEmpty else { return .unreadable }
            return .missing(field: field)
        case .valueNotFound(_, let found): (context, missing) = (found, true)
        case .typeMismatch(_, let found): (context, missing) = (found, false)
        case .dataCorrupted(let found): (context, missing) = (found, false)
        @unknown default: return .unreadable
        }
        guard let field = context.codingPath.first?.stringValue else { return .unreadable }
        return missing ? .missing(field: field) : .invalid(field: field)
    }

    /// `\r\n` → `\n` (ADR 0028 decision 7). A lone `\r` or `\n` is kept.
    static func normalize(_ value: String) -> String {
        value.replacingOccurrences(of: "\r\n", with: "\n")
    }

    // MARK: Decimals

    /// A plain decimal number, the whole value: an optional sign, digits with
    /// at most one `.`, and an optional exponent — `-12.50`, `.5`, `1.5e2`.
    /// `nil` for anything else, such as `12abc`, `1,5`, a leading space,
    /// `NaN`, or a value `Decimal` cannot hold.
    static func parseDecimal(_ value: String) -> Decimal? {
        var bytes = Substring(value).utf8[...]
        func digits() -> Int {
            let count = bytes.prefix { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }.count
            bytes = bytes.dropFirst(count)
            return count
        }
        func skip(_ allowed: String) {
            if let first = bytes.first, allowed.utf8.contains(first) { bytes = bytes.dropFirst() }
        }
        skip("+-")
        var mantissa = digits()
        if bytes.first == UInt8(ascii: ".") {
            bytes = bytes.dropFirst()
            mantissa += digits()
        }
        guard mantissa > 0 else { return nil }
        if let first = bytes.first, first == UInt8(ascii: "e") || first == UInt8(ascii: "E") {
            bytes = bytes.dropFirst()
            skip("+-")
            guard digits() > 0 else { return nil }
        }
        guard bytes.isEmpty,
            let decimal = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")),
            !decimal.isNaN
        else { return nil }
        return decimal
    }

    /// Reads a `Decimal` with ``parseDecimal(_:)``.
    fileprivate static func decimal(from value: String, codingPath: [any CodingKey]) throws -> Decimal {
        guard let decimal = parseDecimal(value) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: codingPath, debugDescription: "Not a decimal number."))
        }
        return decimal
    }

    // MARK: Dates

    /// Reads a `datetime-local` value as UTC (ADR 0028 decision 5), or a
    /// `date` value as midnight UTC on that day (ADR 0058).
    @Sendable private static func datetimeLocal(_ decoder: any Decoder) throws -> Date {
        let value = try decoder.singleValueContainer().decode(String.self)
        guard let date = parseDatetimeLocal(value) ?? parseDateValue(value) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Not a datetime-local or date value.")
            )
        }
        return date
    }

    /// The UTC Gregorian calendar `datetime-local` values are read with;
    /// `Date.datetimeLocal` writes with it too, so the two cannot disagree.
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// Exactly `yyyy-MM-ddTHH:mm` or `yyyy-MM-ddTHH:mm:ss`, ASCII digits
    /// only, as a UTC instant; `nil` for anything else — a `Z`, an offset, a
    /// fraction, or a day the month does not have.
    static func parseDatetimeLocal(_ value: String) -> Date? {
        let bytes = Array(value.utf8)
        guard bytes.count == 16 || bytes.count == 19 else { return nil }
        let separators: [Int: UInt8] = [
            4: UInt8(ascii: "-"), 7: UInt8(ascii: "-"), 10: UInt8(ascii: "T"), 13: UInt8(ascii: ":"),
            16: UInt8(ascii: ":"),
        ]
        for (index, byte) in bytes.enumerated() {
            if let separator = separators[index] {
                guard byte == separator else { return nil }
            } else {
                guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
            }
        }
        func number(_ range: Range<Int>) -> Int {
            bytes[range].reduce(0) { $0 * 10 + Int($1 - UInt8(ascii: "0")) }
        }
        let components = DateComponents(
            calendar: utc, timeZone: utc.timeZone, year: number(0..<4), month: number(5..<7),
            day: number(8..<10), hour: number(11..<13), minute: number(14..<16),
            second: bytes.count == 19 ? number(17..<19) : 0, nanosecond: 0)
        guard components.isValidDate(in: utc) else { return nil }
        return utc.date(from: components)
    }
}

extension FormDecoder {
    /// Exactly `yyyy-MM-dd`, ASCII digits only, as 00:00:00 UTC on that day
    /// (ADR 0058 decision 1); `nil` for anything else, or a day the month
    /// does not have.
    static func parseDateValue(_ value: String) -> Date? {
        guard value.utf8.count == 10 else { return nil }
        return parseDatetimeLocal(value + "T00:00:00")
    }
}

extension String {
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: The forwarding decoder

/// The value Vapor decodes; it hands `T` the forwarding decoder.
private struct Envelope<T: Decodable>: Decodable {
    let value: T

    init(from decoder: any Decoder) throws {
        let files = decoder.userInfo[FormDecoder.filesKey] as? [String: MultipartBody.FileField] ?? [:]
        value = try T(from: Wrapped(base: decoder, files: files))
    }
}

/// Forwards to Vapor's decoder, wrapping every container it hands out, so
/// a string reached through a nested struct or an array is normalized too.
private struct Wrapped: Decoder {
    let base: any Decoder
    /// The multipart file parts, by name: set only on the Draft's own
    /// decoder, so only a top-level field can read one.
    var files: [String: MultipartBody.FileField] = [:]

    var codingPath: [any CodingKey] { base.codingPath }
    var userInfo: [CodingUserInfoKey: Any] { base.userInfo }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        KeyedDecodingContainer(Keyed(base: try base.container(keyedBy: type), files: files))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        Unkeyed(base: try base.unkeyedContainer())
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer {
        Single(base: try base.singleValueContainer())
    }
}

/// Whether `T` goes straight to Vapor's keyed or unkeyed container.
private func isScalar<T>(_: T.Type) -> Bool {
    T.self == Bool.self || T.self == Date.self || T.self is any BinaryInteger.Type
        || T.self is any BinaryFloatingPoint.Type
}

private struct Keyed<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let base: KeyedDecodingContainer<Key>
    /// The multipart file parts, by name; empty below the top level.
    var files: [String: MultipartBody.FileField] = [:]

    var codingPath: [any CodingKey] { base.codingPath }
    var allKeys: [Key] { base.allKeys }

    func contains(_ key: Key) -> Bool { base.contains(key) || files[key.stringValue] != nil }

    /// A blank value is nil. The synthesized `decodeIfPresent` asks this, so
    /// only an optional field reads a blank as nil; a required field calls
    /// `decode` directly. An empty file input is nil too, for an optional
    /// field of any type, and a blank text value is nil for `UploadedFile?`
    /// as for any other; a file sent under the same name as a text value is
    /// not, so `decode` refuses the pair.
    func decodeNil(forKey key: Key) throws -> Bool {
        if let file = files[key.stringValue] {
            guard !base.contains(key), case .emptyInput = file else { return false }
            return true
        }
        if try base.decodeNil(forKey: key) { return true }
        return (try? base.decode(String.self, forKey: key)) == ""
    }

    /// Witnesses every `decode` requirement, as Vapor's own container does.
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        if T.self == UploadedFile.self || files[key.stringValue] != nil {
            return try decodeFile(T.self, forKey: key)
        }
        do {
            return try decodeValue(
                T.self, codingPath: codingPath + [key], string: { try base.decode(String.self, forKey: key) },
                scalar: { try base.decode(T.self, forKey: key) },
                decoder: { try base.superDecoder(forKey: key) })
        } catch let error as DecodingError {
            throw error
        } catch {
            // Such as BSON's `InvalidObjectIdString`, whose text echoes the
            // input: replaced, so the field is still named.
            throw DecodingError.dataCorrupted(
                .init(codingPath: codingPath + [key], debugDescription: "The value could not be read."))
        }
    }

    /// An ``UploadedFile`` field, or any field a file part was sent under
    /// (ADR 0069 decision 5): a file reads only into `UploadedFile`, and an
    /// `UploadedFile` only from a file, never from text.
    private func decodeFile<T: Decodable>(_: T.Type, forKey key: Key) throws -> T {
        let path = codingPath + [key]
        let mismatch = DecodingError.typeMismatch(
            T.self, .init(codingPath: path, debugDescription: "A file part and a text field do not mix."))
        guard T.self == UploadedFile.self, !base.contains(key) else { throw mismatch }
        switch files[key.stringValue] {
        case .file(let file)?:
            guard let value = file as? T else { throw mismatch }
            return value
        case .emptyInput?:
            throw DecodingError.valueNotFound(
                T.self, .init(codingPath: path, debugDescription: "The file input was left empty."))
        case nil:
            throw DecodingError.keyNotFound(
                key, .init(codingPath: codingPath, debugDescription: "No file was sent."))
        }
    }

    func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type, forKey key: Key
    ) throws -> KeyedDecodingContainer<NestedKey> {
        KeyedDecodingContainer(Keyed<NestedKey>(base: try base.nestedContainer(keyedBy: type, forKey: key)))
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        Unkeyed(base: try base.nestedUnkeyedContainer(forKey: key))
    }

    func superDecoder() throws -> any Decoder {
        Wrapped(base: try base.superDecoder())
    }

    func superDecoder(forKey key: Key) throws -> any Decoder {
        Wrapped(base: try base.superDecoder(forKey: key))
    }
}

/// The rules for one value, shared by the keyed and unkeyed containers: a
/// `String` is normalized, a `Decimal` is parsed strictly, a scalar goes to
/// Vapor's own container, and any other type is decoded from Vapor's
/// `superDecoder`, rewrapped.
private func decodeValue<T: Decodable>(
    _: T.Type, codingPath: [any CodingKey], string: () throws -> String, scalar: () throws -> T,
    decoder: () throws -> any Decoder
) throws -> T {
    if T.self == String.self, let value = FormDecoder.normalize(try string()) as? T { return value }
    if T.self == Decimal.self,
        let value = try FormDecoder.decimal(from: try string(), codingPath: codingPath) as? T
    {
        return value
    }
    if isScalar(T.self) { return try scalar() }
    return try T(from: Wrapped(base: try decoder()))
}

/// An array field's elements. Blank stays blank here: only a keyed field
/// reads a blank as nil. A non-`DecodingError` an element throws is
/// replaced by the keyed container that holds the array, which names the
/// field.
private struct Unkeyed: UnkeyedDecodingContainer {
    var base: any UnkeyedDecodingContainer

    var codingPath: [any CodingKey] { base.codingPath }
    var count: Int? { base.count }
    var isAtEnd: Bool { base.isAtEnd }
    var currentIndex: Int { base.currentIndex }

    mutating func decodeNil() throws -> Bool { try base.decodeNil() }

    /// Witnesses every `decode` requirement, as Vapor's own container does.
    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
        // Vapor's `superDecoder()` does not check for the end; its `decode`
        // does, with this error.
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(
                T.self, .init(codingPath: codingPath, debugDescription: "Unkeyed container is at end."))
        }
        return try decodeValue(
            T.self, codingPath: codingPath, string: { try base.decode(String.self) },
            scalar: { try base.decode(T.self) },
            decoder: { try base.superDecoder() })
    }

    mutating func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type
    ) throws -> KeyedDecodingContainer<NestedKey> {
        KeyedDecodingContainer(Keyed<NestedKey>(base: try base.nestedContainer(keyedBy: type)))
    }

    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
        Unkeyed(base: try base.nestedUnkeyedContainer())
    }

    mutating func superDecoder() throws -> any Decoder {
        Wrapped(base: try base.superDecoder())
    }
}

private struct Single: SingleValueDecodingContainer {
    let base: any SingleValueDecodingContainer

    var codingPath: [any CodingKey] { base.codingPath }

    func decodeNil() -> Bool { base.decodeNil() }

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if T.self == String.self, let value = FormDecoder.normalize(try base.decode(String.self)) as? T {
            return value
        }
        if T.self == Decimal.self,
            let value = try FormDecoder.decimal(from: try base.decode(String.self), codingPath: codingPath)
                as? T
        {
            return value
        }
        return try base.decode(T.self)
    }
}
