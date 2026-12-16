import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// An update body declared outside CumulusCore, as an app declares one: the
/// synthesized `init(from:)` must pick `Patch`'s keyed overload across the
/// module boundary (ADR 0070 decision 3's named check).
private struct PatchTestBody: Decodable, Sendable {
    var title: Patch<String>
    var subtitle: Patch<String?>
}

/// What a `Patch` decoded to, for comparing without an `Equatable`
/// conformance `Patch` does not declare.
private enum Decoded<Value: Equatable & Decodable & Sendable>: Equatable {
    case unchanged
    case set(Value)

    init(_ patch: Patch<Value>) {
        switch patch {
        case .unchanged: self = .unchanged
        case .set(let value): self = .set(value)
        }
    }
}

/// Decodes `json` with Vapor's global JSON decoder, as `req.json` does.
private func decodePatch(_ json: String) throws -> PatchTestBody {
    let decoder = try ContentConfiguration.global.requireDecoder(for: .json)
    return try decoder.decode(PatchTestBody.self, from: ByteBuffer(string: json), headers: [:])
}

@Suite("Patch (ADR 0070 decision 3)")
struct PatchTests {
    @Test("an absent key is .unchanged")
    func absentKeyIsUnchanged() throws {
        let body = try decodePatch("{}")
        #expect(Decoded(body.title) == .unchanged)
        #expect(Decoded(body.subtitle) == .unchanged)
    }

    @Test("a value is .set")
    func valueIsSet() throws {
        let body = try decodePatch(#"{"title":"A","subtitle":"B"}"#)
        #expect(Decoded(body.title) == .set("A"))
        #expect(Decoded(body.subtitle) == .set("B"))
    }

    @Test("null clears an optional and is refused for a non-optional")
    func nullClearsOnlyAnOptional() throws {
        let body = try decodePatch(#"{"subtitle":null}"#)
        #expect(Decoded(body.title) == .unchanged)
        #expect(Decoded(body.subtitle) == .set(nil))
        #expect(throws: DecodingError.self) { try decodePatch(#"{"title":null}"#) }
    }

    @Test("through req.json, null for a non-optional Patch is invalid, naming the key")
    func nullForNonOptionalIsInvalid() async throws {
        try await withApp { app in
            let request = Request(
                application: app, method: .PATCH, url: "/", headers: ["Content-Type": "application/json"],
                collectedBody: ByteBuffer(string: #"{"title":null}"#), on: app.eventLoopGroup.next())
            #expect(throws: JSONBodyError.invalid(key: "title")) { try request.json(PatchTestBody.self) }
        }
    }

    @Test("apply(to:) writes a set value and leaves the field alone otherwise")
    func applyWritesOnlyASetValue() throws {
        var title = "Old"
        var subtitle: String? = "Kept"
        let untouched = try decodePatch("{}")
        untouched.title.apply(to: &title)
        untouched.subtitle.apply(to: &subtitle)
        #expect(title == "Old")
        #expect(subtitle == "Kept")

        let changed = try decodePatch(#"{"title":"New","subtitle":null}"#)
        changed.title.apply(to: &title)
        changed.subtitle.apply(to: &subtitle)
        #expect(title == "New")
        #expect(subtitle == nil)
    }
}
