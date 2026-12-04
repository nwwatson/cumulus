import Foundation
import Testing
import Vapor

@testable import CumulusCore

// MARK: Error

/// The typed error `req.form` throws (ADR 0027 decision 3).
@Suite("FormError")
struct FormErrorTests {
    @Test(
        "each case has its status and a fixed reason",
        arguments: [
            (
                FormError.unsupportedContentType, HTTPStatus.unsupportedMediaType,
                "Form requests must be application/x-www-form-urlencoded."
            ),
            (.unreadable, .badRequest, "The form body could not be read."),
            (.missing(field: "title"), .badRequest, "The form field 'title' is missing."),
            (
                .invalid(field: "publishedAt"), .badRequest,
                "The form field 'publishedAt' has a value that could not be read."
            ),
        ])
    func statusAndReason(error: FormError, status: HTTPStatus, reason: String) {
        #expect(error.status == status)
        #expect(error.reason == reason)
    }
}

// MARK: Decoding

/// A Draft with one field of each kind the rules treat differently.
struct DecodingDraft: Decodable, Equatable, Sendable {
    enum Status: String, Decodable, Sendable { case draft, published }

    /// A single-value wrapper type, read through `singleValueContainer()`.
    struct Slug: Decodable, Equatable, Sendable {
        let value: String

        init(_ value: String) { self.value = value }

        init(from decoder: any Decoder) throws {
            value = try decoder.singleValueContainer().decode(String.self)
        }
    }

    var title: String
    var subtitle: String?
    var status: Status
    var publishedAt: Date?
    var featured: Bool
    var pinned: Bool
    var count: Int?
    var slug: Slug

    /// What ``FormDecodingTests/base`` decodes to.
    static let base = DecodingDraft(
        title: "T", subtitle: nil, status: .draft, publishedAt: nil, featured: false, pinned: false,
        count: nil, slug: Slug("s"))

    func with(_ change: (inout DecodingDraft) -> Void) -> DecodingDraft {
        var copy = self
        change(&copy)
        return copy
    }
}

/// One body and what decoding it must give.
struct DecodeCase: Sendable, CustomTestStringConvertible {
    enum Expected: Sendable {
        case value(DecodingDraft)
        case error(FormError)
    }

    let body: String
    let expected: Expected

    var testDescription: String { body.count > 60 ? String(body.prefix(60)) + "…" : body }
}

private func decodes(_ fragment: String, _ change: (inout DecodingDraft) -> Void = { _ in }) -> DecodeCase {
    DecodeCase(body: FormDecodingTests.base + fragment, expected: .value(DecodingDraft.base.with(change)))
}

private func fails(_ fragment: String, _ error: FormError, base: String = FormDecodingTests.base)
    -> DecodeCase
{
    DecodeCase(body: base + fragment, expected: .error(error))
}

/// `FormDecoder`, the code behind `req.form` (ADR 0027 decision 3, ADR 0028
/// decisions 5 and 7).
///
/// The table pins behaviour that lives in Vapor's `URLEncodedFormDecoder`,
/// not in Cumulus: an absent `Bool` is false only in Vapor's keyed
/// container, a repeated key keeps its last value, and the keyed
/// container's `superDecoder(forKey:)` reads the same data its `decode`
/// does. It is the tripwire for a Vapor upgrade.
@Suite("Form decoding")
struct FormDecodingTests {
    /// The required fields, so each row adds only what it is about.
    static let base = "title=T&status=draft&slug=s"

    static let cases: [DecodeCase] = [
        decodes(""),
        decodes("&featured=0&featured=1") { $0.featured = true },
        decodes("&featured=1&featured=0"),
        decodes("&featured=on") { $0.featured = true },
        decodes("&featured") { $0.featured = true },
        fails("&featured=", .invalid(field: "featured")),
        fails("&featured=maybe", .invalid(field: "featured")),
        decodes("&publishedAt=2026-12-04T10%3A30%3A15") {
            $0.publishedAt = Date(timeIntervalSince1970: 1_796_380_215)
        },
        decodes("&publishedAt=2026-12-04T10%3A30") {
            $0.publishedAt = Date(timeIntervalSince1970: 1_796_380_200)
        },
        decodes("&publishedAt="),
        fails("&publishedAt=2026-12-04T10%3A00%3A00Z", .invalid(field: "publishedAt")),
        fails("&publishedAt=2026-12-04T10%3A00%3A00.5", .invalid(field: "publishedAt")),
        fails("&publishedAt=2026-02-30T10%3A00", .invalid(field: "publishedAt")),
        fails("&publishedAt=2026-12-04+10%3A00", .invalid(field: "publishedAt")),
        fails("&publishedAt=2026-12-04", .invalid(field: "publishedAt")),
        fails("", .invalid(field: "status"), base: "title=T&slug=s&status=bogus"),
        fails("", .invalid(field: "status"), base: "title=T&slug=s&status="),
        fails("", .missing(field: "status"), base: "title=T&slug=s"),
        decodes("&count=") { $0.count = nil },
        decodes("&count=42") { $0.count = 42 },
        fails("&count=x", .invalid(field: "count")),
        fails("", .missing(field: "title"), base: "status=draft&slug=s"),
        DecodeCase(
            body: "title=&status=draft&slug=s", expected: .value(DecodingDraft.base.with { $0.title = "" })),
        decodes("&subtitle=") { $0.subtitle = nil },
        decodes("&subtitle=a+b%2Bc") { $0.subtitle = "a b+c" },
        decodes("&subtitle=a,b%7Cc") { $0.subtitle = "a,b|c" },
        fails("&subtitle=%zz", .invalid(field: "subtitle")),
        fails("&%zz=1", .unreadable),
        fails("&" + "a" + String(repeating: "[b]", count: 200) + "=1", .unreadable),
        fails("", .missing(field: "title"), base: ""),
        fails("", .missing(field: "slug"), base: "title=T&status=draft"),
        decodes("&role=admin"),
    ]

    @Test("a body decodes to its Draft or to its FormError", arguments: cases)
    func decodesOrFails(row: DecodeCase) throws {
        switch row.expected {
        case .value(let expected):
            #expect(try FormDecoder.decode(DecodingDraft.self, fromURLEncoded: row.body) == expected)
        case .error(let error):
            #expect(throws: error) { try FormDecoder.decode(DecodingDraft.self, fromURLEncoded: row.body) }
        }
    }

    @Test(
        "a datetime-local value is read as UTC, with or without seconds",
        arguments: [
            ("2026-12-04T10%3A30%3A15", 1_796_380_215.0),
            ("2026-12-04T10%3A30", 1_796_380_200.0),
            ("2024-02-29T00%3A00", 1_709_164_800.0),
            ("1970-01-01T00%3A00%3A00", 0.0),
        ])
    func datesAreUTC(value: String, seconds: Double) throws {
        let draft = try FormDecoder.decode(
            DecodingDraft.self, fromURLEncoded: Self.base + "&publishedAt=" + value)
        #expect(draft.publishedAt == Date(timeIntervalSince1970: seconds))
    }

    /// Compared as UTF-8: `"\r\n"` is one `Character`, so `contains("\r")`
    /// is false for it and would pass for the wrong reason.
    @Test("every string has CRLF turned into LF, and nothing else")
    func crlfBecomesLF() throws {
        let draft = try FormDecoder.decode(
            DecodingDraft.self,
            fromURLEncoded: "title=a%0D%0Ab%0D%0A&subtitle=a%0Ab%0Dc&status=draft&slug=x%0D%0Ay")
        #expect(Array(draft.title.utf8) == Array("a\nb\n".utf8))
        #expect(Array(draft.subtitle!.utf8) == [97, 10, 98, 13, 99])
        #expect(Array(draft.slug.value.utf8) == Array("x\ny".utf8))
    }

    @Test(
        "no reason contains the submitted value",
        arguments: [
            "&featured=MARKER", "&publishedAt=MARKER", "&count=MARKER", "&subtitle=%zzMARKER",
            "&MARKER%zz=1", "&MARKER[b]=1&MARKER=2",
        ])
    func reasonsDoNotEchoInput(fragment: String) {
        for body in [Self.base + fragment, "title=T&slug=s&status=MARKER"] {
            do {
                _ = try FormDecoder.decode(DecodingDraft.self, fromURLEncoded: body)
            } catch {
                #expect(!error.reason.contains("MARKER"))
                #expect(!String(describing: error).contains("MARKER"))
            }
        }
    }
}
