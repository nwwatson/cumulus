import CumulusView
import Foundation
import Testing

@testable import CumulusAssets

private let adrMap: Importmap = [
    .pin("application"),
    .pin("@hotwired/turbo", to: "turbo.min.js"),
    .pin("@hotwired/stimulus", to: "stimulus.min.js"),
    .pin("@hotwired/stimulus-loading", to: "stimulus-loading.js"),
    .pinAll(from: "app/javascript/controllers", under: "controllers"),
    .pin("highlight.js", url: "https://cdn.jsdelivr.net/npm/highlight.js@11/+esm", preload: false),
]

private let candidates = [
    "application.js", "turbo.min.js", "stimulus.min.js", "stimulus-loading.js",
    "controllers/index.js", "controllers/application.js", "controllers/toc_controller.js",
    "controllers/nested/x_controller.js", "controllers/notes.txt",
]

private func plain(_ logicalPath: String) -> String { "/assets/" + logicalPath }

@Suite("Importmap")
struct ImportmapTests {
    @Test("the array literal keeps six pins and defaults")
    func literal() {
        #expect(adrMap.pins.count == 6)
        let application = adrMap.pins[0]
        #expect(application.target == .asset(logicalPath: "application.js"))
        #expect(application.preload)
        #expect(!adrMap.pins[5].preload)
    }

    @Test("validate requires an application pin")
    func validation() throws {
        try adrMap.validate()
        #expect(throws: AssetError.missingApplicationPin) {
            try Importmap([.pin("@hotwired/turbo", to: "turbo.min.js")]).validate()
        }
        try Importmap([.pin("application", url: "https://example.com/a.js")]).validate()
    }

    @Test("resolves in declaration order, controllers sorted, CDN verbatim")
    func resolves() {
        let resolution = adrMap.resolve(logicalPaths: candidates, servedPath: plain)
        #expect(
            resolution.imports.map(\.name) == [
                "application", "@hotwired/turbo", "@hotwired/stimulus", "@hotwired/stimulus-loading",
                "controllers", "controllers/application", "controllers/nested/x_controller",
                "controllers/toc_controller", "highlight.js",
            ])
        #expect(resolution.imports.first { $0.name == "controllers" }?.path == "/assets/controllers/index.js")
        let cdn = resolution.imports.last
        #expect(cdn?.path == "https://cdn.jsdelivr.net/npm/highlight.js@11/+esm")
        #expect(cdn?.preload == false)
        #expect(resolution.problems.isEmpty)
    }

    @Test("a new *_controller.js file appears in the map")
    func autoload() {
        let before = adrMap.resolve(logicalPaths: candidates, servedPath: plain)
        #expect(!before.imports.contains { $0.name == "controllers/theme_toggle_controller" })
        let after = adrMap.resolve(
            logicalPaths: candidates + ["controllers/theme_toggle_controller.js"], servedPath: plain)
        #expect(
            after.imports.first { $0.name == "controllers/theme_toggle_controller" }?.path
                == "/assets/controllers/theme_toggle_controller.js")
    }

    @Test("served paths come from the closure; the CDN pin is not digested")
    func digested() {
        let manifest = [
            "application.js": "application-0123456789abcdef.js",
            "turbo.min.js": "turbo.min-0123456789abcdef.js",
        ]
        let map: Importmap = [
            .pin("application"), .pin("@hotwired/turbo", to: "turbo.min.js"),
            .pin("cdn", url: "https://cdn.example/x.js"),
        ]
        let resolution = map.resolve(logicalPaths: manifest.keys) { "/assets/" + manifest[$0]! }
        #expect(
            resolution.imports.map(\.path) == [
                "/assets/application-0123456789abcdef.js", "/assets/turbo.min-0123456789abcdef.js",
                "https://cdn.example/x.js",
            ])
    }

    @Test("problems are reported and the rest still resolves")
    func problems() {
        let map: Importmap = [
            .pin("application"), .pin("missing"),
            .pinAll(from: "public/js", under: "x"),
            .pinAll(from: "app/javascript/empty", under: "e"),
        ]
        let resolution = map.resolve(logicalPaths: ["application.js"], servedPath: plain)
        #expect(resolution.imports.map(\.name) == ["application"])
        #expect(
            resolution.problems == [
                .unresolvedPin(name: "missing", logicalPath: "missing.js"),
                .pinAllOutsideLoadPaths(directory: "public/js"),
                .unresolvedDirectory(directory: "app/javascript/empty"),
            ])
        let description = resolution.problems[0].description
        #expect(description.contains("missing") && description.contains("missing.js"))
    }

    @Test("the later pin of a name wins")
    func laterWins() {
        let map: Importmap = [.pin("application"), .pin("application", to: "other.js")]
        let resolution = map.resolve(logicalPaths: ["application.js", "other.js"], servedPath: plain)
        #expect(resolution.imports.map(\.path) == ["/assets/other.js"])
    }

    @Test("pinAll works from vendor/javascript and app/assets/<sub>")
    func otherRoots() {
        let map: Importmap = [
            .pinAll(from: "vendor/javascript", under: "vendor"),
            .pinAll(from: "app/assets/scripts/lib", under: "lib"),
        ]
        let resolution = map.resolve(
            logicalPaths: ["a.js", "lib/b.js", "lib/c.css", "other/d.js"], servedPath: plain)
        #expect(resolution.imports.map(\.name) == ["vendor/a", "vendor/lib/b", "vendor/other/d", "lib/b"])
    }

    @Test("an index.js names its directory at any depth")
    func nestedIndex() {
        let map: Importmap = [.pinAll(from: "app/javascript/controllers", under: "controllers")]
        let resolution = map.resolve(
            logicalPaths: [
                "controllers/index.js", "controllers/nested/index.js", "controllers/nested/deep/index.js",
                "controllers/nested/x_controller.js", "controllers/reindex.js",
                "controllers/nested/reindex.js", "controllers/index/y.js",
            ], servedPath: plain)
        #expect(
            resolution.imports.map(\.name) == [
                "controllers", "controllers/index/y", "controllers/nested", "controllers/nested/deep",
                "controllers/nested/reindex", "controllers/nested/x_controller", "controllers/reindex",
            ])
        #expect(
            resolution.imports.first { $0.name == "controllers/nested" }?.path
                == "/assets/controllers/nested/index.js")
        #expect(
            resolution.imports.first { $0.name == "controllers/nested/deep" }?.path
                == "/assets/controllers/nested/deep/index.js")
        #expect(resolution.problems.isEmpty)
    }

    /// Eight pairs, because `resolve` iterates a `Set` whose order changes per
    /// process: with one pair a missing tie-break passes half the time.
    @Test("nested/index.js wins over nested.js, as in importmap-rails")
    func indexBeatsSibling() {
        let map: Importmap = [.pinAll(from: "app/javascript/controllers", under: "controllers")]
        let letters = ["a", "b", "c", "d", "e", "f", "g", "h"]
        let resolution = map.resolve(
            logicalPaths: letters.flatMap { ["controllers/\($0).js", "controllers/\($0)/index.js"] },
            servedPath: plain)
        #expect(resolution.imports.map(\.name) == letters.map { "controllers/\($0)" })
        #expect(resolution.imports.map(\.path) == letters.map { "/assets/controllers/\($0)/index.js" })
    }
}

@Suite("Importmap tags")
struct ImportmapTagsTests {
    private static func render(_ map: Importmap = adrMap, paths: [String] = candidates) -> String {
        ImportmapTags.render(map.resolve(logicalPaths: paths, servedPath: plain)).value
    }

    @Test("shape: importmap script, modulepreload links, module entry")
    func shape() {
        let lines = Self.render().split(separator: "\n").map(String.init)
        #expect(lines.first?.hasPrefix("<script type=\"importmap\" data-turbo-track=\"reload\">") == true)
        #expect(lines.last == "<script type=\"module\">import \"application\"</script>")
        let links = lines.filter { $0.hasPrefix("<link rel=\"modulepreload\"") }
        #expect(links.count == 8)
        #expect(links.first == "<link rel=\"modulepreload\" href=\"/assets/application.js\">")
        #expect(!links.contains { $0.contains("cdn.jsdelivr") })
    }

    @Test("the JSON is valid, complete and in declaration order")
    func json() throws {
        let html = Self.render()
        let open = try #require(html.range(of: "reload\">"))
        let close = try #require(html.range(of: "</script>"))
        let text = String(html[open.upperBound..<close.lowerBound])
        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: [String: String]])
        let imports = try #require(object["imports"])
        #expect(imports.count == 9)
        #expect(imports["application"] == "/assets/application.js")
        #expect(imports["controllers/toc_controller"] == "/assets/controllers/toc_controller.js")
        #expect(imports["highlight.js"] == "https://cdn.jsdelivr.net/npm/highlight.js@11/+esm")
        let application = try #require(text.range(of: "\"application\""))
        let turbo = try #require(text.range(of: "\"@hotwired/turbo\""))
        #expect(application.lowerBound < turbo.lowerBound)
    }

    @Test("pins cannot close the script; hrefs are attribute-escaped")
    func escaping() throws {
        let map: Importmap = [
            .pin("application"), .pin("</script><script>alert(1)", to: "x.js"),
            .pin("cdn", url: "https://cdn.example/a?b=1&c=2"),
        ]
        let html = Self.render(map, paths: ["application.js", "x.js"])
        let firstClose = try #require(html.range(of: "</script>"))
        let jsonPart = String(html[..<firstClose.lowerBound])
        #expect(jsonPart.contains("\\u003c/script\\u003e"))
        #expect(!jsonPart.contains("</script"))
        #expect(html.contains("href=\"https://cdn.example/a?b=1&amp;c=2\""))
        #expect(jsonPart.contains("a?b=1\\u0026c=2"))

        let open = try #require(html.range(of: "reload\">"))
        let text = String(html[open.upperBound..<firstClose.lowerBound])
        let decoded = try #require(
            try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: [String: String]])
        #expect(decoded["imports"]?["</script><script>alert(1)"] == "/assets/x.js")
    }
}
