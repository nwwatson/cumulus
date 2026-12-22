import Foundation
import Vapor

/// What a `Range` request header asks of a file (RFC 9110 section 14), for
/// ``OpenedFile`` (ADR 0092 decision 4). One range is honored; anything
/// this cannot read is ignored, as the RFC allows, and gets the whole file.
enum ByteRange: Equatable {
    /// No range, several, a malformed one, or a unit other than bytes: 200.
    case whole
    /// The bytes to send, never empty and always inside the file: 206.
    case part(Range<Int>)
    /// A range that starts past the end of the file: 416.
    case unsatisfiable

    /// Reads the request's `Range` for a file of `size` bytes and `eTag`.
    /// `Range` means something only on a `GET`, and an `If-Range` that is
    /// not the current ETag asks for the whole file.
    init(request: Request, size: Int, eTag: String) {
        let values = request.headers[.range]
        guard request.method == .GET, values.count == 1,
            request.headers[.ifRange].allSatisfy({ $0 == eTag })
        else {
            self = .whole
            return
        }
        self.init(header: values[0], size: size)
    }

    init(header: String, size: Int) {
        self = .whole
        let halves = header.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard halves.count == 2, halves[0].lowercased() == "bytes" else { return }
        let ends = halves[1].trimmingCharacters(in: .whitespaces)
            .split(separator: "-", omittingEmptySubsequences: false)
        guard ends.count == 2 else { return }
        switch (ends[0].isEmpty, ends[1].isEmpty) {
        case (true, true):
            return
        case (true, false):
            guard let suffix = Self.number(ends[1]) else { return }
            self = suffix == 0 || size == 0 ? .unsatisfiable : .part(max(0, size - suffix)..<size)
        case (false, let isOpen):
            guard let first = Self.number(ends[0]), let last = isOpen ? Int.max : Self.number(ends[1]),
                first <= last
            else { return }
            self = first >= size ? .unsatisfiable : .part(first..<(min(last, size - 1) + 1))
        }
    }

    /// ASCII digits only; a number too large for `Int` is `Int.max`, which
    /// is past the end of any file.
    private static func number(_ digits: Substring) -> Int? {
        guard digits.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else {
            return nil
        }
        return Int(digits) ?? Int.max
    }
}
