import Foundation
import Testing

@testable import CumulusCore

/// `<input type="date">` values (ADR 0058): `Date.dateValue` writes the UTC
/// day, and the decoder `req.form` uses reads `yyyy-MM-dd` as midnight UTC.
/// The process time zone is not set, so a helper that used it would fail on
/// any machine not in UTC.
@Suite("Date input values")
struct DateValueTests {
    /// 2026-12-04T00:00:00Z.
    static let midnight = Date(timeIntervalSince1970: 1_796_342_400)

    @Test(
        "dateValue writes the UTC day",
        arguments: [
            (0.0, "1970-01-01"),
            (1_796_380_215, "2026-12-04"),
            (1_796_342_400, "2026-12-04"),
            (1_796_428_799.9, "2026-12-04"),
            (-0.5, "1969-12-31"),
        ])
    func writesTheUTCDay(seconds: TimeInterval, expected: String) {
        #expect(Date(timeIntervalSince1970: seconds).dateValue == expected)
    }

    @Test("a three-digit year is padded to four digits")
    func padsTheYear() throws {
        let date = try #require(FormDecoder.parseDateValue("0999-06-01"))
        #expect(date.dateValue == "0999-06-01")
    }

    @Test(
        "reads yyyy-MM-dd as midnight UTC",
        arguments: [
            ("2026-12-04", 1_796_342_400.0),
            ("2024-02-29", 1_709_164_800.0),
            ("1970-01-01", 0.0),
        ])
    func readsMidnightUTC(value: String, seconds: Double) {
        #expect(FormDecoder.parseDateValue(value) == Date(timeIntervalSince1970: seconds))
    }

    @Test(
        "refuses anything but a real day in exactly ten ASCII characters",
        arguments: [
            "", "2026-02-30", "2025-02-29", "2026-13-01", "2026-00-10", "2026-12-4", "26-12-04",
            "2026/12/04", "2026-12-04Z", "2026-12-04T00:00", "+2026-12-04", "２０２６-12-04", " 2026-12-04",
        ])
    func refuses(value: String) {
        #expect(FormDecoder.parseDateValue(value) == nil)
    }

    @Test(
        "reads back through the parser",
        arguments: ["1970-01-01", "2026-12-04", "2024-02-29", "1066-10-14", "0001-01-01"])
    func readsBack(value: String) throws {
        let date = try #require(FormDecoder.parseDateValue(value))
        #expect(date.dateValue == value)
        #expect(date.datetimeLocal == value + "T00:00:00")
    }

    private struct Draft: Decodable, Equatable {
        var at: Date?
    }

    @Test(
        "req.form's decoder reads a date or a datetime-local value into one Date field",
        arguments: [
            ("at=2026-12-04", Optional(Self.midnight)),
            ("at=", nil),
            ("at=2026-12-04T00%3A00", Optional(Self.midnight)),
            ("at=2026-12-04T10%3A30%3A15", Optional(Date(timeIntervalSince1970: 1_796_380_215))),
        ])
    func decoderReadsBothForms(body: String, expected: Date?) throws {
        #expect(try FormDecoder.decode(Draft.self, fromURLEncoded: body) == Draft(at: expected))
    }

    @Test("a day the month does not have is an invalid field")
    func invalidDayIsInvalid() {
        #expect(throws: FormError.invalid(field: "at")) {
            try FormDecoder.decode(Draft.self, fromURLEncoded: "at=2026-02-30")
        }
    }
}
