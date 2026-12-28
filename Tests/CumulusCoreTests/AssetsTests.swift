import CumulusAssets
import CumulusTestSubprocess
import CumulusView
import Foundation
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: - Support

/// Every message logged through a ``CapturingLogHandler``.
final class LogRecorder: Sendable {
    private let recorded = Mutex<[(Logger.Level, String)]>([])

    func append(_ level: Logger.Level, _ message: String) {
        recorded.withLock { $0.append((level, message)) }
    }

    /// The messages logged at `.warning`.
    var warnings: [String] {
        recorded.withLock { $0.filter { $0.0 == .warning }.map(\.1) }
    }

    /// The messages logged at `.error`.
    var errors: [String] {
        recorded.withLock { $0.filter { $0.0 == .error }.map(\.1) }
    }
}

/// A `LogHandler` that records into a ``LogRecorder``. Requests log through
/// the application's logger, so this sees what the asset middleware logs.
struct CapturingLogHandler: LogHandler {
    let recorder: LogRecorder
    var metadata: Logger.Metadata = [:]
    var metadataProvider: Logger.MetadataProvider?
    var logLevel: Logger.Level = .info

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        recorder.append(event.level, event.message.description)
    }
}

/// A temporary app root with `app/assets/stylesheets/app.css` and
/// `public/robots.txt`, removed afterwards.
func withAssetRoot(_ body: (URL) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("cumulus-core-assets-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try writeAsset(AssetFixture.css, to: "app/assets/stylesheets/app.css", in: root)
    try writeAsset(AssetFixture.robots, to: "public/robots.txt", in: root)
    try await body(root)
}

func writeAsset(_ contents: String, to relativePath: String, in root: URL) throws {
    let url = root.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(contents.utf8).write(to: url)
}

enum AssetFixture {
    static let css = "body { color: red; }\n"
    static let robots = "User-agent: *\n"
    static var digested: String { "app-\(AssetDigest.fingerprint(Array(css.utf8))).css" }
}

/// An app in `environment` whose working directory is `root`, logging into
/// `logs`. `configure` defaults to `app.cumulus.assets.configure()` plus the
/// template's `FileMiddleware`.
func withAssetsApp(
    _ environment: Environment, root: URL, logs: LogRecorder = LogRecorder(),
    configure: (Application) async throws -> Void = { app in
        app.cumulus.assets.configure()
        app.middleware.use(
            FileMiddleware(publicDirectory: app.directory.workingDirectory + "public/", cachePolicy: .noCache)
        )
    },
    _ test: (Application) async throws -> Void
) async throws {
    let app = try await Application.make(
        environment, logger: Logger(label: "cumulus.assets.test") { _ in CapturingLogHandler(recorder: logs) }
    )
    app.directory = DirectoryConfiguration(workingDirectory: root.path + "/")
    do {
        try await configure(app)
        try await test(app)
    } catch {
        try? await app.asyncShutdown()
        throw error
    }
    try await app.asyncShutdown()
}

extension Environment {
    /// Production with an explicit command line: the default `.production`
    /// carries the test runner's process arguments.
    static func production(_ arguments: [String] = ["App"]) -> Environment {
        Environment(name: "production", arguments: arguments)
    }

    static let developmentApp = Environment(name: "development", arguments: ["App"])
}

/// A template that links `app.css` through `context.assetPath`.
struct AssetProbe: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<link rel=\"stylesheet\" href=\"")
        buffer.text(context.assetPath("app.css"))
        buffer.raw("\">")
    }
}

struct AssetProbeController: Controller {
    func show(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(AssetProbe())
    }
}

// MARK: - Development

@Suite("Assets: development serving")
struct AssetsDevelopmentTests {
    @Test("a logical path is served from its load path, no-cache, with an ETag that revalidates")
    func servesLogicalPath() async throws {
        try await withAssetRoot { root in
            try await withAssetsApp(.developmentApp, root: root) { app in
                var etag: String?
                try await app.testing().test(.GET, "/assets/app.css") { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == AssetFixture.css)
                    #expect(response.headers.first(name: .cacheControl) == "no-cache")
                    etag = response.headers.first(name: .eTag)
                    #expect(etag != nil)
                }
                let tag = try #require(etag)
                try await app.testing().test(.GET, "/assets/app.css", headers: ["If-None-Match": tag]) {
                    response in
                    #expect(response.status == .notModified)
                }
            }
        }
    }

    @Test("a digested name is not a development path")
    func digestedNameIs404() async throws {
        try await withAssetRoot { root in
            _ = try AssetBuild.run(appRoot: root)
            try await withAssetsApp(.developmentApp, root: root) { app in
                try await app.testing().test(.GET, "/assets/\(AssetFixture.digested)") { response in
                    #expect(response.status == .notFound)
                }
            }
        }
    }

    @Test("a missing asset is a 404 that logs the load paths searched")
    func missingAssetLogsSearchedPaths() async throws {
        try await withAssetRoot { root in
            let logs = LogRecorder()
            try await withAssetsApp(.developmentApp, root: root, logs: logs) { app in
                let message =
                    "asset \"missing.css\" not found in any asset load path (searched: app/assets/stylesheets)"
                try await app.testing().test(.GET, "/assets/missing.css") { response in
                    #expect(response.status == .notFound)
                    #expect(response.body.string == message)
                    #expect(response.headers.contentType == .plainText)
                }
                #expect(logs.warnings == [message])
            }
        }
    }

    @Test("with no load path at all the 404 says so")
    func noLoadPathsMessage() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-core-assets-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let logs = LogRecorder()
        try await withAssetsApp(.developmentApp, root: root, logs: logs) { app in
            try await app.testing().test(.GET, "/assets/missing.css") { response in
                #expect(response.status == .notFound)
            }
            #expect(
                logs.warnings == [
                    "asset \"missing.css\" not found in any asset load path (searched: none — no app/assets/*, "
                        + "app/javascript or vendor/javascript directory under \(root.path)/)"
                ])
        }
    }

    @Test("a path that climbs out of /assets/ and an empty name are 404s, never logged")
    func traversalAndEmptyNameAre404() async throws {
        try await withAssetRoot { root in
            let logs = LogRecorder()
            try await withAssetsApp(.developmentApp, root: root, logs: logs) { app in
                for path in ["/assets/../robots.txt", "/assets/%2E%2E/robots.txt", "/assets/"] {
                    try await app.testing().test(.GET, path) { response in
                        #expect(response.status == .notFound, "\(path)")
                    }
                }
                #expect(logs.warnings == [])
            }
        }
    }

    @Test("other public/ files are served no-cache by FileMiddleware")
    func publicFilesAreNoCache() async throws {
        try await withAssetRoot { root in
            try await withAssetsApp(.developmentApp, root: root) { app in
                try await app.testing().test(.GET, "/robots.txt") { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == AssetFixture.robots)
                    #expect(response.headers.first(name: .cacheControl) == "no-cache")
                }
            }
        }
    }

    @Test("configure() twice mounts one middleware")
    func configureTwiceIsHarmless() async throws {
        try await withAssetRoot { root in
            let logs = LogRecorder()
            try await withAssetsApp(
                .developmentApp, root: root, logs: logs,
                configure: { app in
                    app.cumulus.assets.configure()
                    app.cumulus.assets.configure()
                }
            ) { app in
                try await app.testing().test(.GET, "/assets/missing.css") { response in
                    #expect(response.status == .notFound)
                }
                #expect(logs.warnings.count == 1)
            }
        }
    }
}

// MARK: - Production

@Suite("Assets: production serving")
struct AssetsProductionTests {
    @Test("a manifest entry is served immutable for a year")
    func servesDigestedFileImmutable() async throws {
        try await withAssetRoot { root in
            _ = try AssetBuild.run(appRoot: root)
            try await withAssetsApp(.production(), root: root) { app in
                try await app.testing().test(.GET, "/assets/\(AssetFixture.digested)") { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == AssetFixture.css)
                    #expect(
                        response.headers.first(name: .cacheControl) == "public, max-age=31536000, immutable")
                }
                try await app.testing().test(.GET, "/robots.txt") { response in
                    #expect(response.status == .ok)
                    #expect(response.headers.first(name: .cacheControl) == "no-cache")
                }
            }
        }
    }

    @Test("a browser that accepts gzip gets the compressed copy; everyone else gets the file")
    func servesCompressedCopy() async throws {
        try await withAssetRoot { root in
            let script = String(repeating: "export const x = 1;\n", count: 205)
            try writeAsset(script, to: "app/javascript/large.js", in: root)
            _ = try AssetBuild.run(appRoot: root)
            let path = "/assets/large-\(AssetDigest.fingerprint(Array(script.utf8))).js"
            let copy = try Data(contentsOf: root.appendingPathComponent("public\(path).gz"))
            try await withAssetsApp(.production(), root: root) { app in
                // A running server, so Vapor's own response handling is in play.
                let server = try app.testing(method: .running(port: 0))
                var tag: String?
                for accept in ["gzip, deflate, br, zstd", "GZIP", "br;q=1.0, gzip;q=0.5", "*"] {
                    try await server.test(.GET, path, headers: ["Accept-Encoding": accept]) { response in
                        #expect(response.status == .ok)
                        #expect(response.headers[.contentEncoding] == ["gzip"], "\(accept)")
                        #expect(response.headers[.vary] == ["Accept-Encoding"])
                        #expect(response.headers[.contentType] == ["application/javascript"])
                        #expect(response.headers[.contentLength] == ["\(copy.count)"])
                        #expect(response.headers[.cacheControl] == ["public, max-age=31536000, immutable"])
                        #expect(Data(buffer: response.body) == copy)
                        tag = response.headers.first(name: .eTag)
                    }
                }
                let match = try #require(tag)
                try await server.test(
                    .GET, path, headers: ["Accept-Encoding": "gzip", "If-None-Match": match]
                ) { response in
                    #expect(response.status == .notModified)
                    #expect(response.headers[.vary] == ["Accept-Encoding"])
                }
                for accept in ["identity", "br", "gzip;q=0", "gzip;q=0.0, *", "gzip;q=x", ""] {
                    try await server.test(.GET, path, headers: ["Accept-Encoding": accept]) { response in
                        #expect(response.headers[.contentEncoding] == [], "\(accept)")
                        #expect(response.headers[.vary] == ["Accept-Encoding"])
                        #expect(response.body.string == script)
                        #expect(response.headers.first(name: .eTag) != match)
                    }
                }
                try await server.test(
                    .GET, path, headers: ["Accept-Encoding": "gzip", "Range": "bytes=0-5"]
                ) { response in
                    #expect(response.status == .partialContent)
                    #expect(response.headers[.contentEncoding] == [])
                    #expect(response.body.string == "export")
                }
                // Too small for a copy.
                try await server.test(
                    .GET, "/assets/\(AssetFixture.digested)", headers: ["Accept-Encoding": "gzip"]
                ) { response in
                    #expect(response.headers[.contentEncoding] == [] && response.headers[.vary] == [])
                    #expect(response.body.string == AssetFixture.css)
                }
                try await server.test(.GET, path + ".gz") { response in
                    #expect(response.status == .notFound)
                }
            }
        }
    }

    @Test("an app that turned on Vapor's compression does not compress the copy twice")
    func notCompressedTwice() async throws {
        try await withAssetRoot { root in
            let script = String(repeating: "export const x = 1;\n", count: 205)
            try writeAsset(script, to: "app/javascript/large.js", in: root)
            _ = try AssetBuild.run(appRoot: root)
            let path = "/assets/large-\(AssetDigest.fingerprint(Array(script.utf8))).js"
            let copy = try Data(contentsOf: root.appendingPathComponent("public\(path).gz"))
            try await withAssetsApp(
                .production(), root: root,
                configure: { app in
                    app.cumulus.assets.configure()
                    app.http.server.configuration.responseCompression = .enabled
                }
            ) { app in
                try await app.testing(method: .running(port: 0)).test(
                    .GET, path, headers: ["Accept-Encoding": "gzip"]
                ) { response in
                    #expect(Data(buffer: response.body) == copy)
                    #expect(response.headers[.contentEncoding] == ["gzip"])
                }
            }
        }
    }

    @Test("a logical name is not in the manifest: 404 and the run-assets-build warning")
    func logicalNameIs404WithMessage() async throws {
        try await withAssetRoot { root in
            _ = try AssetBuild.run(appRoot: root)
            let logs = LogRecorder()
            try await withAssetsApp(.production(), root: root, logs: logs) { app in
                let message = "asset \"app.css\" is not in the manifest — run App assets build"
                try await app.testing().test(.GET, "/assets/app.css") { response in
                    #expect(response.status == .notFound)
                    #expect(response.body.string == message)
                }
                #expect(logs.warnings == [message])
            }
        }
    }

    @Test("the manifest itself is never served")
    func manifestIsNotServed() async throws {
        try await withAssetRoot { root in
            _ = try AssetBuild.run(appRoot: root)
            try await withAssetsApp(.production(), root: root) { app in
                try await app.testing().test(.GET, "/assets/.manifest.json") { response in
                    #expect(response.status == .notFound)
                }
            }
        }
    }

    @Test("a manifest entry whose file was deleted is not a 200 and not a crash")
    func deletedFileIsNotOK() async throws {
        try await withAssetRoot { root in
            _ = try AssetBuild.run(appRoot: root)
            try FileManager.default.removeItem(
                at: root.appendingPathComponent("public/assets/\(AssetFixture.digested)"))
            try await withAssetsApp(.production(), root: root) { app in
                try await app.testing().test(.GET, "/assets/\(AssetFixture.digested)") { response in
                    #expect(response.status != .ok)
                }
            }
        }
    }

    @Test("the manifest is loaded once at boot, not per request")
    func manifestLoadedOnce() async throws {
        try await withAssetRoot { root in
            _ = try AssetBuild.run(appRoot: root)
            try await withAssetsApp(
                .production(), root: root,
                configure: { app in
                    app.cumulus.assets.configure()
                    app.get("probe", use: AssetProbeController().show)
                }
            ) { app in
                for _ in 0..<3 {
                    try await app.testing().test(.GET, "/probe") { response in
                        #expect(response.status == .ok)
                        #expect(
                            response.body.string
                                == "<link rel=\"stylesheet\" href=\"/assets/\(AssetFixture.digested)\">")
                    }
                }
                #expect(app.cumulus.assets.manifestLoads == 1)
            }
        }
    }
}

// MARK: - Boot

@Suite("Assets: boot")
struct AssetsBootTests {
    @Test("production without a manifest does not boot")
    func productionWithoutManifestThrows() async throws {
        try await withAssetRoot { root in
            try await withAssetsApp(.production(), root: root) { app in
                let error = #expect(throws: AssetError.self) { try app.testing() }
                #expect(
                    error
                        == .manifestMissing(
                            path: root.appendingPathComponent("public/assets/.manifest.json").path))
                #expect(error?.description.hasSuffix("— run App assets build") == true)
            }
        }
    }

    @Test("production running `assets build` boots without a manifest")
    func assetsCommandSkipsTheLoad() async throws {
        try await withAssetRoot { root in
            try await withAssetsApp(.production(["App", "assets", "build"]), root: root) { app in
                _ = try app.testing()
                #expect(app.cumulus.assets.state == nil)
                #expect(app.cumulus.assets.manifestLoads == 0)
            }
        }
    }

    @Test(
        "development and testing ignore a manifest that exists",
        arguments: [Environment.developmentApp, Environment.testing])
    func otherEnvironmentsIgnoreTheManifest(environment: Environment) async throws {
        try await withAssetRoot { root in
            _ = try AssetBuild.run(appRoot: root)
            try await withAssetsApp(environment, root: root) { app in
                _ = try app.testing()
                #expect(app.cumulus.assets.state == nil)
                let request = Request(application: app, on: app.eventLoopGroup.next())
                #expect(
                    try app.cumulus.assets.renderContext(for: request).assetPath("app.css")
                        == "/assets/app.css")
            }
        }
    }

    @Test("isAssetsCommand reads the first argument after the executable")
    func isAssetsCommandTable() {
        #expect(!AssetBootHandler.isAssetsCommand(["App"]))
        #expect(!AssetBootHandler.isAssetsCommand(["App", "serve", "--port", "8080"]))
        #expect(AssetBootHandler.isAssetsCommand(["App", "assets", "build"]))
        #expect(!AssetBootHandler.isAssetsCommand(["App", "routes"]))
        #expect(!AssetBootHandler.isAssetsCommand(["App", "serve", "assets"]))
    }
}

// MARK: - Command

@Suite("Assets: build command")
struct AssetsCommandTests {
    @Test("`assets` is registered by configure()")
    func registeredByConfigure() async throws {
        try await withAssetRoot { root in
            try await withAssetsApp(.developmentApp, root: root, configure: { _ in }) { app in
                #expect(app.asyncCommands.commands["assets"] == nil)
                app.cumulus.assets.configure()
                #expect(app.asyncCommands.commands["assets"] is AssetsCommandGroup)
            }
        }
    }

    @Test("App assets build writes, then reports up to date")
    func buildThenUpToDate() async throws {
        try await withAssetRoot { root in
            try await withAssetsApp(.developmentApp, root: root) { app in
                func run() async throws -> [String] {
                    let console = CapturingConsole()
                    var context = CommandContext(
                        console: console, input: CommandInput(arguments: ["App", "assets", "build"]))
                    context.application = app
                    try await app.asyncCommands.group().run(using: &context)
                    return console.lines
                }

                let first = try await run()
                #expect(first.last == "assets: 1 files, manifest written")
                #expect(first.first == "wrote public/assets/\(AssetFixture.digested)")
                #expect(
                    FileManager.default.fileExists(
                        atPath: root.appendingPathComponent("public/assets/\(AssetFixture.digested)").path))
                #expect(
                    FileManager.default.fileExists(
                        atPath: root.appendingPathComponent("public/assets/.manifest.json").path))

                #expect(try await run() == ["assets: 1 files, up to date — nothing written"])
            }
        }
    }
}

// MARK: - Importmap

/// A root with the JavaScript an importmap pins.
func withJavaScriptRoot(_ body: (URL) async throws -> Void) async throws {
    try await withAssetRoot { root in
        try writeAsset("import \"controllers\"\n", to: "app/javascript/application.js", in: root)
        try writeAsset("export {}\n", to: "app/javascript/controllers/index.js", in: root)
        try writeAsset("export {}\n", to: "app/javascript/controllers/application.js", in: root)
        try writeAsset("/* turbo */\n", to: "vendor/javascript/turbo.min.js", in: root)
        try await body(root)
    }
}

let jsImportmap: Importmap = [
    .pin("application"),
    .pin("@hotwired/turbo", to: "turbo.min.js"),
    .pinAll(from: "app/javascript/controllers", under: "controllers"),
    .pin("highlight.js", url: "https://cdn.example/highlight.js", preload: false),
]

struct ImportmapProbe: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.text(context.importmapTags)
    }
}

struct ImportmapProbeController: Controller {
    func show(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(ImportmapProbe())
    }
}

private func configureProbe(_ importmap: Importmap) -> (Application) async throws -> Void {
    { app in
        try app.cumulus.assets.configure(importmap: importmap)
        app.get("probe", use: ImportmapProbeController().show)
    }
}

@Suite("Assets: importmap")
struct AssetsImportmapTests {
    @Test("configure(importmap:) without an application pin throws and mounts nothing")
    func missingApplicationPin() async throws {
        try await withJavaScriptRoot { root in
            let logs = LogRecorder()
            try await withAssetsApp(
                .developmentApp, root: root, logs: logs,
                configure: { app in
                    #expect(throws: AssetError.missingApplicationPin) {
                        try app.cumulus.assets.configure(importmap: [
                            .pin("@hotwired/turbo", to: "turbo.min.js")
                        ])
                    }
                }
            ) { app in
                try await app.testing().test(.GET, "/assets/x") { response in
                    #expect(response.status == .notFound)
                }
                #expect(logs.warnings.isEmpty)
            }
        }
    }

    @Test("development renders logical paths, then sees a new controller without a restart")
    func developmentRescansPerRequest() async throws {
        try await withJavaScriptRoot { root in
            try await withAssetsApp(.developmentApp, root: root, configure: configureProbe(jsImportmap)) {
                app in
                try await app.testing().test(.GET, "/probe") { response in
                    let body = response.body.string
                    #expect(body.contains("\"application\":\"/assets/application.js\""))
                    #expect(body.contains("\"controllers\":\"/assets/controllers/index.js\""))
                    #expect(
                        body.contains("\"controllers/application\":\"/assets/controllers/application.js\""))
                    #expect(body.contains("\"@hotwired/turbo\":\"/assets/turbo.min.js\""))
                    #expect(body.contains("<link rel=\"modulepreload\" href=\"/assets/application.js\">"))
                    #expect(body.contains("data-turbo-track=\"reload\""))
                    #expect(!body.contains("toc_controller"))
                }
                try writeAsset(
                    "export {}\n", to: "app/javascript/controllers/toc_controller.js", in: root)
                try await app.testing().test(.GET, "/probe") { response in
                    #expect(response.body.string.contains("\"controllers/toc_controller\""))
                }
            }
        }
    }

    @Test("development logs one warning per unresolved pin per request and still renders the rest")
    func developmentUnresolvedPin() async throws {
        try await withJavaScriptRoot { root in
            let logs = LogRecorder()
            let map: Importmap = [.pin("application"), .pin("missing")]
            try await withAssetsApp(
                .developmentApp, root: root, logs: logs, configure: configureProbe(map)
            ) { app in
                let expected = AssetError.unresolvedPin(name: "missing", logicalPath: "missing.js")
                    .description
                try await app.testing().test(.GET, "/probe") { response in
                    #expect(response.body.string.contains("\"application\":\"/assets/application.js\""))
                }
                #expect(logs.warnings == [expected])
                try await app.testing().test(.GET, "/probe") { _ in }
                #expect(logs.warnings == [expected, expected])
            }
        }
    }

    @Test("production resolves once at boot to digested paths; the CDN pin is verbatim")
    func productionDigested() async throws {
        try await withJavaScriptRoot { root in
            _ = try AssetBuild.run(appRoot: root, path: "")
            let digest = AssetDigest.fingerprint(Array("import \"controllers\"\n".utf8))
            try await withAssetsApp(.production(), root: root, configure: configureProbe(jsImportmap)) {
                app in
                for _ in 0..<3 {
                    try await app.testing().test(.GET, "/probe") { response in
                        let body = response.body.string
                        #expect(body.contains("\"application\":\"/assets/application-\(digest).js\""))
                        #expect(body.contains("\"highlight.js\":\"https://cdn.example/highlight.js\""))
                        #expect(!body.contains("/assets/application.js"))
                    }
                }
                #expect(app.cumulus.assets.manifestLoads == 1)
            }
        }
    }

    @Test("production with a pin the manifest lacks does not boot, and the error names the pin")
    func productionUnresolvedPinThrows() async throws {
        try await withJavaScriptRoot { root in
            _ = try AssetBuild.run(appRoot: root, path: "")
            let map: Importmap = [.pin("application"), .pin("missing")]
            try await withAssetsApp(.production(), root: root, configure: configureProbe(map)) { app in
                let error = #expect(throws: AssetError.self) { try app.testing() }
                #expect(error == .unresolvedPin(name: "missing", logicalPath: "missing.js"))
                #expect(error?.description.contains("\"missing\"") == true)
            }
        }
    }

    @Test("production running `assets build` boots with an unresolvable map")
    func assetsCommandSkipsResolution() async throws {
        try await withJavaScriptRoot { root in
            let map: Importmap = [.pin("application"), .pin("missing")]
            try await withAssetsApp(
                .production(["App", "assets", "build"]), root: root, configure: configureProbe(map)
            ) { app in
                _ = try app.testing()
                #expect(app.cumulus.assets.state == nil)
            }
        }
    }

    @Test("assets build runs the Tailwind stub first")
    func buildCommandRunsTailwind() async throws {
        try await withAssetRoot { root in
            try writeAsset("@import \"tailwindcss\";\n", to: Tailwind.entryPath, in: root)
            let stub = root.appendingPathComponent("bin/tailwindcss")
            try FileManager.default.createDirectory(
                at: stub.deletingLastPathComponent(), withIntermediateDirectories: true)
            try await TestScript.write("#!/bin/sh\nprintf '/* tw */' > \"$4\"\n", to: stub)
            try await withAssetsApp(.developmentApp, root: root) { app in
                let console = CapturingConsole()
                var context = CommandContext(
                    console: console, input: CommandInput(arguments: ["App", "assets", "build"]))
                context.application = app
                try await app.asyncCommands.group().run(using: &context)
                #expect(console.lines.first == "tailwind: built app/assets/builds/tailwind.css")
                let manifest = try AssetManifest.read(
                    from: root.appendingPathComponent("public/assets/.manifest.json"))
                #expect(manifest.entries["tailwind.css"] != nil)
            }
        }
    }

    @Test("an entry stylesheet and no binary is an error naming bin/tailwindcss and PATH")
    func buildCommandWithoutBinary() async throws {
        try await withAssetRoot { root in
            try writeAsset("@import \"tailwindcss\";\n", to: Tailwind.entryPath, in: root)
            var command = AssetsBuildCommand()
            command.path = ""
            try await withAssetsApp(.developmentApp, root: root) { app in
                let console = CapturingConsole()
                let context = CommandContext(
                    console: console, input: CommandInput(arguments: ["App", "assets", "build"]))
                var withApp = context
                withApp.application = app
                let error = await #expect(throws: AssetError.self) {
                    try await command.run(using: withApp, signature: .init())
                }
                #expect(error?.description.contains("bin/tailwindcss") == true)
                #expect(error?.description.contains("PATH") == true)
            }
        }
    }
}
