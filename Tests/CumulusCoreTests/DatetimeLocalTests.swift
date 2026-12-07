import Foundation
import Testing

@testable import CumulusCore

/// `Date.datetimeLocal` (ADR 0028 decision 5): UTC, `yyyy-MM-dd'T'HH:mm:ss`,
/// and read back by the decoder `req.form` uses. The expected strings are
/// UTC, so the process time zone is not set: a helper that used it would
/// fail here on any machine not in UTC.
@Suite("Date.datetimeLocal")
struct DatetimeLocalTests {
    @Test(
        "writes UTC with seconds, fractions dropped",
        arguments: [
            (0.0, "1970-01-01T00:00:00"),
            (1_796_380_215, "2026-12-04T10:30:15"),
            (1_796_380_200, "2026-12-04T10:30:00"),
            (1_796_380_215.9, "2026-12-04T10:30:15"),
            (-0.5, "1969-12-31T23:59:59"),
        ])
    func writesUTC(seconds: TimeInterval, expected: String) {
        #expect(Date(timeIntervalSince1970: seconds).datetimeLocal == expected)
    }

    @Test("a three-digit year is padded to four digits")
    func padsTheYear() throws {
        let date = try #require(FormDecoder.parseDatetimeLocal("0999-06-01T08:05:09"))
        #expect(date.datetimeLocal == "0999-06-01T08:05:09")
    }

    @Test(
        "reads back through the decoder's parser",
        arguments: [
            "1970-01-01T00:00:00", "2026-12-04T10:30:15", "2024-02-29T23:59:59",
            // Before 1582 the calendar is Julian: the helper and the parser
            // must share one calendar to agree here.
            "1066-10-14T09:00:00", "0001-01-01T00:00:00",
        ])
    func readsBackThroughTheParser(value: String) throws {
        let date = try #require(FormDecoder.parseDatetimeLocal(value))
        #expect(date.datetimeLocal == value)
        #expect(FormDecoder.parseDatetimeLocal(date.datetimeLocal) == date)
    }

    private struct Draft: Decodable {
        var at: Date?
    }

    @Test("req.form's decoder reads the value back")
    func decoderReadsTheValueBack() throws {
        let date = Date(timeIntervalSince1970: 1_796_380_215)
        let encoded = try #require(
            date.datetimeLocal.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        let draft = try FormDecoder.decode(Draft.self, fromURLEncoded: "at=\(encoded)")
        #expect(draft.at == date)
    }
}
