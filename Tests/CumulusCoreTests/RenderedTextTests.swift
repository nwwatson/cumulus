import CumulusView
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// A minimal `.txt` probe: one verbatim interpolation, the path any compiled
/// text template goes through.
private struct RobotsProbe: TextTemplate {
    let line: String

    func render(into buffer: inout TextBuffer, context: RenderContext) {
        buffer.raw("User-agent: *\n")
        buffer.text(line)
        buffer.raw("\n")
    }
}

private struct RobotsProbeController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(RobotsProbe(line: "Disallow: /"))
    }
}

/// Proves the `render(_:status:)` → `RenderedText<Document>` bridge (ADR
/// 0012) — `Rendered`'s ADR 0006 contract, for plain text.
@Suite("RenderedText")
struct RenderedTextTests {
    @Test("a .txt document is text/plain")
    func textDocumentIsTextPlain() async throws {
        try await withApp { app in
            let response = try await RobotsProbeController().render(RobotsProbe(line: "Allow: /"))
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))

            #expect(response.status == .ok)
            #expect(response.headers.first(name: .contentType) == "text/plain; charset=utf-8")
            #expect(response.body.string == "User-agent: *\nAllow: /\n")
        }
    }

    @Test("the body is not escaped")
    func bodyIsNotEscaped() async throws {
        try await withApp { app in
            let response = try await RobotsProbeController().render(RobotsProbe(line: "a<b & c"))
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))

            #expect(response.body.string == "User-agent: *\na<b & c\n")
        }
    }

    @Test("body bytes are exactly renderedText's UTF-8")
    func bodyBytesAreExactlyRenderedTextsUTF8() async throws {
        try await withApp { app in
            let response = try await RobotsProbeController().render(RobotsProbe(line: "a<b naïve 日本"))
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))
            let expected = RobotsProbe(line: "a<b naïve 日本").renderedText()

            #expect(Array(response.body.buffer!.readableBytesView) == Array(expected.utf8))
            #expect(response.body.count == expected.utf8.count)
        }
    }

    @Test("status is carried from render")
    func statusIsCarriedFromRender() async throws {
        try await withApp { app in
            let response = try await RobotsProbeController().render(RobotsProbe(line: "x"), status: .notFound)
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))

            #expect(response.status == .notFound)
            #expect(response.headers.first(name: .contentType) == "text/plain; charset=utf-8")
        }
    }
}
