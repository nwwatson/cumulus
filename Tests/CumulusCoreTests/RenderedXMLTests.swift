import CumulusView
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// A minimal `.rss` probe: one escaped interpolation inside a prolog-led
/// document, the escaping path any compiled feed goes through.
private struct FeedProbe: XMLTemplate {
    static let mediaType: XMLMediaType = .rss

    let title: String

    func render(into buffer: inout XMLBuffer, context: RenderContext) {
        buffer.raw("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<rss><title>")
        buffer.text(title)
        buffer.raw("</title></rss>")
    }
}

/// A minimal `.xml` probe.
private struct SitemapProbe: XMLTemplate {
    static let mediaType: XMLMediaType = .xml

    let loc: String

    func render(into buffer: inout XMLBuffer, context: RenderContext) {
        buffer.raw("<urlset><url><loc>")
        buffer.text(loc)
        buffer.raw("</loc></url></urlset>")
    }
}

private struct FeedProbeController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(FeedProbe(title: "route & co"))
    }
}

/// Proves the `render(_:status:)` → `RenderedXML<Document>` bridge (ADR
/// 0012): the exact `Content-Type` per `XMLMediaType`, the body bytes, the
/// status, and method-reference registration — `Rendered`'s ADR 0006
/// contract, for XML.
@Suite("RenderedXML")
struct RenderedXMLTests {
    @Test("an .rss document is application/rss+xml")
    func rssDocumentIsApplicationRssXml() async throws {
        try await withApp { app in
            let response = try await FeedProbeController().render(FeedProbe(title: "a & <b>"))
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))

            #expect(response.status == .ok)
            #expect(response.headers.first(name: .contentType) == "application/rss+xml; charset=utf-8")
            #expect(response.body.string?.contains("<title>a &amp; &lt;b&gt;</title>") == true)
        }
    }

    @Test("an .xml document is application/xml")
    func xmlDocumentIsApplicationXml() async throws {
        try await withApp { app in
            let response = try await FeedProbeController().render(SitemapProbe(loc: "https://x.test/"))
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))

            #expect(response.status == .ok)
            #expect(response.headers.first(name: .contentType) == "application/xml; charset=utf-8")
            #expect(response.body.string == SitemapProbe(loc: "https://x.test/").renderedXML())
        }
    }

    @Test("body bytes are exactly renderedXML's UTF-8")
    func bodyBytesAreExactlyRenderedXMLsUTF8() async throws {
        try await withApp { app in
            let response = try await FeedProbeController().render(FeedProbe(title: "a<b naïve 日本"))
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))
            let expected = FeedProbe(title: "a<b naïve 日本").renderedXML()

            #expect(Array(response.body.buffer!.readableBytesView) == Array(expected.utf8))
            #expect(response.body.count == expected.utf8.count)
        }
    }

    @Test("status is carried from render")
    func statusIsCarriedFromRender() async throws {
        try await withApp { app in
            let response = try await FeedProbeController().render(FeedProbe(title: "hi"), status: .notFound)
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))

            #expect(response.status == .notFound)
            #expect(response.headers.first(name: .contentType) == "application/rss+xml; charset=utf-8")
        }
    }

    @Test("a method reference on a Controller registers as a route")
    func aMethodReferenceOnAControllerRegistersAsARoute() async throws {
        try await withApp(configure: { app in
            app.get("probe", use: FeedProbeController().index)
        }) { app in
            try await app.testing().test(
                .GET, "/probe",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(
                        response.headers.first(name: .contentType) == "application/rss+xml; charset=utf-8")
                    #expect(response.body.string == FeedProbe(title: "route & co").renderedXML())
                }
            )
        }
    }
}
