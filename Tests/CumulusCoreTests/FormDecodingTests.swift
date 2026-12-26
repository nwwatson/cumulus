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
                "Form requests must be application/x-www-form-urlencoded, or multipart/form-data on a route that accepts uploads."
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

    /// An element of an array field, read through its own keyed container.
    struct Link: Decodable, Equatable, Sendable {
        var title: String
    }

    var title: String
    var subtitle: String?
    var status: Status
    var publishedAt: Date?
    var featured: Bool
    var pinned: Bool
    var count: Int?
    var slug: Slug
    var price: Decimal
    var discount: Decimal?
    var tags: [String]
    var aliases: [String]?
    var links: [Link]?

    /// What ``FormDecodingTests/base`` decodes to. An absent `[String]` is
    /// empty in Vapor's decoder.
    static let base = DecodingDraft(
        title: "T", subtitle: nil, status: .draft, publishedAt: nil, featured: false, pinned: false,
        count: nil, slug: Slug("s"), price: 0, discount: nil, tags: [], aliases: nil, links: nil)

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
    static let base = "title=T&status=draft&slug=s&price=0"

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
        // A bare day is an `<input type="date">` value, read as midnight UTC
        // (ADR 0058); a day the month lacks still fails.
        fails("&publishedAt=2026-02-30", .invalid(field: "publishedAt")),
        fails("", .invalid(field: "status"), base: "title=T&slug=s&status=bogus"),
        fails("", .invalid(field: "status"), base: "title=T&slug=s&status="),
        fails("", .missing(field: "status"), base: "title=T&slug=s"),
        decodes("&count=") { $0.count = nil },
        decodes("&count=42") { $0.count = 42 },
        fails("&count=x", .invalid(field: "count")),
        fails("", .missing(field: "title"), base: "status=draft&slug=s"),
        DecodeCase(
            body: "title=&status=draft&slug=s&price=0",
            expected: .value(DecodingDraft.base.with { $0.title = "" })),
        decodes("&subtitle=") { $0.subtitle = nil },
        decodes("&subtitle=a+b%2Bc") { $0.subtitle = "a b+c" },
        decodes("&subtitle=a,b%7Cc") { $0.subtitle = "a,b|c" },
        fails("&subtitle=%zz", .invalid(field: "subtitle")),
        fails("&%zz=1", .unreadable),
        fails("&" + "a" + String(repeating: "[b]", count: 200) + "=1", .unreadable),
        fails("", .missing(field: "title"), base: ""),
        fails("", .missing(field: "slug"), base: "title=T&status=draft"),
        decodes("&role=admin"),
        decodes("&price=1.5") { $0.price = Decimal(string: "1.5")! },
        fails("&price=abc", .invalid(field: "price")),
        decodes("&price=-12.50") { $0.price = Decimal(string: "-12.5")! },
        decodes("&price=.5") { $0.price = Decimal(string: "0.5")! },
        decodes("&price=1.5e2") { $0.price = 150 },
        fails("&price=12abc", .invalid(field: "price")),
        fails("&price=1,5", .invalid(field: "price")),
        fails("&price=1.5.0", .invalid(field: "price")),
        fails("&price=+1", .invalid(field: "price")),
        decodes("&price=%2B1") { $0.price = 1 },
        fails("&price=NaN", .invalid(field: "price")),
        fails("&price=", .invalid(field: "price")),
        fails("&price=1e999", .invalid(field: "price")),
        fails("&discount=12abc", .invalid(field: "discount")),
        fails("", .missing(field: "price"), base: "title=T&status=draft&slug=s"),
        decodes("&discount=1.5") { $0.discount = Decimal(string: "1.5")! },
        decodes("&discount="),
        fails("&discount=abc", .invalid(field: "discount")),
        decodes("&tags[]=a%0D%0Ab&tags[]=c") { $0.tags = ["a\nb", "c"] },
        // One element per field (#575): Vapor's default also splits a value on
        // a raw `,` or `|`, which only a hand-built body sends unencoded.
        decodes("&tags[]=a,b&tags[]=c|d") { $0.tags = ["a,b", "c|d"] },
        decodes("&tags=a,b&tags=c") { $0.tags = ["a,b", "c"] },
        decodes("&tags[]=,&tags[]=") { $0.tags = [",", ""] },
        decodes("&aliases[]=a%0D%0Ab") { $0.aliases = ["a\nb"] },
        decodes("&links[0][title]=x%0D%0Ay&links[1][title]=z") {
            $0.links = [DecodingDraft.Link(title: "x\ny"), DecodingDraft.Link(title: "z")]
        },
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
            fromURLEncoded: "title=a%0D%0Ab%0D%0A&subtitle=a%0Ab%0Dc&status=draft&slug=x%0D%0Ay&price=0")
        #expect(Array(draft.title.utf8) == Array("a\nb\n".utf8))
        #expect(Array(draft.subtitle!.utf8) == [97, 10, 98, 13, 99])
        #expect(Array(draft.slug.value.utf8) == Array("x\ny".utf8))
    }

    /// Every row must throw, so none can pass by decoding. The last row puts
    /// a submitted key beneath a field: the reason names the field only.
    @Test(
        "no reason contains the submitted value",
        arguments: [
            "&featured=MARKER", "&publishedAt=MARKER", "&count=MARKER", "&subtitle=%zzMARKER",
            "&status=MARKER", "&MARKER%zz=1", "&links[0][MARKER]=1",
        ])
    func reasonsDoNotEchoInput(fragment: String) {
        let error = #expect(throws: FormError.self) {
            try FormDecoder.decode(DecodingDraft.self, fromURLEncoded: Self.base + fragment)
        }
        guard let error else { return }
        #expect(!error.reason.contains("MARKER"))
        #expect(!String(describing: error).contains("MARKER"))
    }
}
