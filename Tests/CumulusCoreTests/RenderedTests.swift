import CumulusAssets
import CumulusView
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// A minimal `Template` probe: wraps `body` in a `<p>` tag, exercising the
/// same escaping path any real template goes through.
private struct Probe: Template {
    let body: String

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<p>")
        buffer.text(body)
        buffer.raw("</p>")
    }
}

private struct ProbeController: Controller {
    func show(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(Probe(body: "route"))
    }
}

/// Proves the `render(_:status:)` → `Rendered<Page>` bridge (ADR 0006):
/// the response it produces, and the method-reference registration idiom
/// the ADR relies on (SE-0418).
@Suite("Rendered")
struct RenderedTests {
    @Test("encodes the template as text/html")
    func encodesTheTemplateAsTextHTML() async throws {
        try await withApp { app in
            let response = try await ProbeController().render(Probe(body: "hi"))
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))

            #expect(response.status == .ok)
            #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
            #expect(response.body.string == Probe(body: "hi").renderedHTML())
        }
    }

    @Test("body is the runtime's escaped output")
    func bodyIsTheRuntimesEscapedOutput() async throws {
        try await withApp { app in
            let response = try await ProbeController().render(Probe(body: "a<b"))
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))

            #expect(response.body.string?.contains("&lt;b") == true)
        }
    }

    @Test("status is carried from render")
    func statusIsCarriedFromRender() async throws {
        try await withApp { app in
            let response = try await ProbeController().render(Probe(body: "hi"), status: .notFound)
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))

            #expect(response.status == .notFound)
            #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
        }
    }

    @Test("body bytes are exactly renderedHTML's UTF-8")
    func bodyBytesAreExactlyRenderedHTMLsUTF8() async throws {
        try await withApp { app in
            let response = try await ProbeController().render(Probe(body: "a<b naïve 日本"))
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))
            let expected = Probe(body: "a<b naïve 日本").renderedHTML()

            #expect(Array(response.body.buffer!.readableBytesView) == Array(expected.utf8))
            #expect(response.body.count == expected.utf8.count)
        }
    }

    @Test("in production the context carries the manifest's asset paths")
    func productionContextCarriesManifestPaths() async throws {
        try await withAssetRoot { root in
            _ = try AssetBuild.run(appRoot: root)
            try await withAssetsApp(.production(), root: root) { app in
                try await app.asyncBoot()
                let response = try await AssetProbeController().render(AssetProbe())
                    .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))

                #expect(response.body.string?.contains("href=\"/assets/\(AssetFixture.digested)\"") == true)
            }
        }
    }

    @Test("in production the context carries the importmap tags, digested")
    func productionContextCarriesImportmapTags() async throws {
        try await withJavaScriptRoot { root in
            _ = try AssetBuild.run(appRoot: root, path: "")
            try await withAssetsApp(
                .production(), root: root,
                configure: { app in try app.cumulus.assets.configure(importmap: jsImportmap) }
            ) { app in
                try await app.asyncBoot()
                let response = try await ImportmapProbeController().render(ImportmapProbe())
                    .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))
                let body = try #require(response.body.string)
                #expect(body.contains("<script type=\"importmap\" data-turbo-track=\"reload\">"))
                #expect(body.contains("\"application\":\"/assets/application-"))
            }
        }
    }

    @Test("a method reference on a Controller registers as a route")
    func aMethodReferenceOnAControllerRegistersAsARoute() async throws {
        try await withApp(configure: { app in
            app.get("probe", use: ProbeController().show)
        }) { app in
            try await app.testing().test(
                .GET, "/probe",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
                    #expect(response.body.string == Probe(body: "route").renderedHTML())
                }
            )
        }
    }
}
