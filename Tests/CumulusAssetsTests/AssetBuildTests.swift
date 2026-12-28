import CumulusTestSubprocess
import Foundation
import Testing

@testable import CumulusAssets

/// A fresh app root under the temporary directory, removed afterwards.
private func withAppRoot(_ body: (URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("cumulus-assets-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try body(root)
}

private func withAppRoot(_ body: (URL) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("cumulus-assets-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try await body(root)
}

private func write(_ contents: String, to relativePath: String, in root: URL) throws {
    let url = root.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(contents.utf8).write(to: url)
}

private func makeDirectory(_ relativePath: String, in root: URL) throws {
    try FileManager.default.createDirectory(
        at: root.appendingPathComponent(relativePath), withIntermediateDirectories: true)
}

private func digest(_ contents: String) -> String {
    AssetDigest.fingerprint(Array(contents.utf8))
}

@Suite("Asset load paths")
struct AssetLoadPathsTests {
    @Test("app/assets subdirectories except tailwind, sorted, then javascript dirs; never public")
    func rootsInOrder() throws {
        try withAppRoot { root in
            for directory in [
                "app/assets/stylesheets", "app/assets/images", "app/assets/tailwind", "app/assets/builds",
                "app/assets/.hidden", "app/javascript", "vendor/javascript", "public",
            ] {
                try makeDirectory(directory, in: root)
            }
            try write("x", to: "app/assets/loose.css", in: root)

            let roots = AssetLoadPaths.roots(in: root)
            #expect(
                roots.map(\.relativePath) == [
                    "app/assets/builds", "app/assets/images", "app/assets/stylesheets", "app/javascript",
                    "vendor/javascript",
                ])
            #expect(roots.allSatisfy { $0.url == root.appendingPathComponent($0.relativePath) })
        }
    }

    @Test("a missing vendor/ is simply absent")
    func missingVendorIsAbsent() throws {
        try withAppRoot { root in
            try makeDirectory("app/assets/stylesheets", in: root)
            try makeDirectory("app/javascript", in: root)
            #expect(
                AssetLoadPaths.roots(in: root).map(\.relativePath) == [
                    "app/assets/stylesheets", "app/javascript",
                ])
        }
    }

    @Test("an empty root has no load paths")
    func emptyRootHasNone() throws {
        try withAppRoot { root in
            #expect(AssetLoadPaths.roots(in: root) == [])
        }
    }
}

@Suite("Asset load path prefixes")
struct AssetLoadPathPrefixTests {
    @Test(
        "logicalPrefix(of:) is the string twin of the load paths",
        arguments: [
            ("app/javascript", ""), ("app/javascript/", ""),
            ("app/javascript/controllers", "controllers/"),
            ("app/javascript/controllers/admin", "controllers/admin/"),
            ("vendor/javascript", ""), ("app/assets/stylesheets", ""),
            ("app/assets/scripts/lib", "lib/"),
        ] as [(String, String?)] + [
            ("app/assets", nil), ("app/assets/tailwind", nil), ("app/assets/tailwind/x", nil),
            ("public/js", nil), ("app", nil),
        ])
    func prefixTable(directory: String, prefix: String?) {
        #expect(AssetLoadPaths.logicalPrefix(of: directory) == prefix)
    }

    @Test("every real load path has the empty prefix")
    func realRootsHaveEmptyPrefix() throws {
        try withAppRoot { root in
            for directory in [
                "app/assets/stylesheets", "app/assets/tailwind", "app/javascript", "vendor/javascript",
            ] {
                try makeDirectory(directory, in: root)
            }
            let roots = AssetLoadPaths.roots(in: root)
            #expect(!roots.isEmpty)
            for loadPath in roots {
                #expect(AssetLoadPaths.logicalPrefix(of: loadPath.relativePath) == "")
            }
        }
    }
}

@Suite("Asset scan")
struct AssetScanTests {
    @Test("logical paths are relative to their load path; dotfiles skipped")
    func logicalPaths() throws {
        try withAppRoot { root in
            try write("a", to: "app/assets/stylesheets/application.css", in: root)
            try write("", to: "app/assets/stylesheets/.keep", in: root)
            try write("", to: "app/assets/stylesheets/.DS_Store", in: root)
            try write("x", to: "app/assets/stylesheets/.cache/x.css", in: root)
            try write("t", to: "app/javascript/controllers/toc_controller.js", in: root)
            try write("@import", to: "app/assets/tailwind/application.css", in: root)
            try write("r", to: "public/robots.txt", in: root)

            let files = try AssetScan.scan(root)
            #expect(files.map(\.logicalPath) == ["application.css", "controllers/toc_controller.js"])
            #expect(
                files.map(\.loadPath.relativePath) == ["app/assets/stylesheets", "app/javascript"])
            #expect(
                files.map(\.url) == [
                    root.appendingPathComponent("app/assets/stylesheets/application.css"),
                    root.appendingPathComponent("app/javascript/controllers/toc_controller.js"),
                ])
        }
    }

    @Test("two files with one logical path is an error naming both")
    func duplicateLogicalPathThrows() throws {
        try withAppRoot { root in
            try write("a", to: "app/assets/stylesheets/x.css", in: root)
            try write("b", to: "vendor/javascript/x.css", in: root)

            let error = #expect(throws: AssetError.self) { try AssetScan.scan(root) }
            #expect(
                error
                    == .duplicateLogicalPath(
                        logicalPath: "x.css", first: "app/assets/stylesheets/x.css",
                        second: "vendor/javascript/x.css"))
            #expect(error?.description.contains("app/assets/stylesheets/x.css") == true)
            #expect(error?.description.contains("vendor/javascript/x.css") == true)
        }
    }
}

@Suite("Asset build")
struct AssetBuildTests {
    private static let css = "body { color: red; }\n"
    private static let js = "export default 1\n"

    /// Every file under `public/assets/` with its modification date.
    private static func snapshot(_ root: URL) throws -> [String: Date] {
        let directory = root.appendingPathComponent("public/assets")
        var result: [String: Date] = [:]
        let enumerator = try #require(FileManager.default.enumerator(atPath: directory.path))
        while let relative = enumerator.nextObject() as? String {
            let attributes = try FileManager.default.attributesOfItem(
                atPath: directory.appendingPathComponent(relative).path)
            result[relative] = attributes[.modificationDate] as? Date
        }
        return result
    }

    private static func seed(_ root: URL) throws {
        try write(css, to: "app/assets/stylesheets/app.css", in: root)
        try write(js, to: "app/javascript/controllers/toc_controller.js", in: root)
    }

    @Test("first run writes digested files and a sorted manifest")
    func firstRun() throws {
        try withAppRoot { root in
            try Self.seed(root)
            let report = try AssetBuild.run(appRoot: root)

            let appCSS = "app-\(digest(Self.css)).css"
            let toc = "controllers/toc_controller-\(digest(Self.js)).js"
            let assets = root.appendingPathComponent("public/assets")
            #expect(
                try String(contentsOf: assets.appendingPathComponent(appCSS), encoding: .utf8) == Self.css)
            #expect(try String(contentsOf: assets.appendingPathComponent(toc), encoding: .utf8) == Self.js)

            let entries = ["app.css": appCSS, "controllers/toc_controller.js": toc]
            let manifestURL = assets.appendingPathComponent(".manifest.json")
            #expect(try AssetManifest.read(from: manifestURL).entries == entries)

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
            #expect(try Data(contentsOf: manifestURL) == encoder.encode(entries))

            #expect(report.written == [appCSS, toc])
            #expect(report.pruned == [])
            #expect(report.manifestWritten)
            #expect(report.assetCount == 2)
            #expect(
                report.lines == [
                    "wrote public/assets/\(appCSS)", "wrote public/assets/\(toc)",
                    "assets: 2 files, manifest written",
                ])
        }
    }

    @Test("a second run with unchanged inputs writes nothing and says so")
    func secondRunIsIdempotent() throws {
        try withAppRoot { root in
            try Self.seed(root)
            _ = try AssetBuild.run(appRoot: root)
            let manifestURL = root.appendingPathComponent("public/assets/.manifest.json")
            let before = try Self.snapshot(root)
            let manifestBytes = try Data(contentsOf: manifestURL)

            let report = try AssetBuild.run(appRoot: root)

            #expect(try Self.snapshot(root) == before)
            #expect(try Data(contentsOf: manifestURL) == manifestBytes)
            #expect(report.written == [])
            #expect(report.pruned == [])
            #expect(!report.manifestWritten)
            #expect(report.lines == ["assets: 2 files, up to date — nothing written"])
        }
    }

    @Test("an edited source prunes its old digest and any stray file; the manifest survives")
    func pruneAfterEdit() throws {
        try withAppRoot { root in
            try Self.seed(root)
            _ = try AssetBuild.run(appRoot: root)
            try write("stray", to: "public/assets/old-deadbeef.css", in: root)
            let edited = "body { color: blue; }\n"
            try write(edited, to: "app/assets/stylesheets/app.css", in: root)

            let report = try AssetBuild.run(appRoot: root)

            let assets = root.appendingPathComponent("public/assets")
            let oldName = "app-\(digest(Self.css)).css"
            let newName = "app-\(digest(edited)).css"
            #expect(!FileManager.default.fileExists(atPath: assets.appendingPathComponent(oldName).path))
            #expect(
                !FileManager.default.fileExists(
                    atPath: assets.appendingPathComponent("old-deadbeef.css").path))
            #expect(FileManager.default.fileExists(atPath: assets.appendingPathComponent(newName).path))
            #expect(
                FileManager.default.fileExists(atPath: assets.appendingPathComponent(".manifest.json").path))
            #expect(report.written == [newName])
            #expect(report.pruned == [oldName, "old-deadbeef.css"].sorted())
            #expect(report.manifestWritten)
            #expect(report.lines.last == "assets: 2 files, manifest written")
            #expect(
                try AssetManifest.read(from: assets.appendingPathComponent(".manifest.json")).entries[
                    "app.css"]
                    == newName)
        }
    }

    @Test("pruning removes the directories it empties and keeps any still holding a file")
    func pruneRemovesEmptiedDirectories() throws {
        try withAppRoot { root in
            try write("x", to: "app/javascript/controllers/x.js", in: root)
            try write("z", to: "app/javascript/deep/nested/z.js", in: root)
            try write("a", to: "app/javascript/helpers/a.js", in: root)
            try write("b", to: "app/javascript/helpers/b.js", in: root)
            _ = try AssetBuild.run(appRoot: root)
            for source in ["controllers/x.js", "deep/nested/z.js", "helpers/a.js"] {
                try FileManager.default.removeItem(
                    at: root.appendingPathComponent("app/javascript/\(source)"))
            }

            let report = try AssetBuild.run(appRoot: root)

            let assets = root.appendingPathComponent("public/assets")
            let exists = { FileManager.default.fileExists(atPath: assets.appendingPathComponent($0).path) }
            #expect(!exists("controllers/x-\(digest("x")).js"))
            #expect(!exists("controllers"))
            #expect(!exists("deep/nested"))
            #expect(!exists("deep"))
            #expect(!exists("helpers/a-\(digest("a")).js"))
            #expect(exists("helpers/b-\(digest("b")).js"))
            #expect(exists("helpers"))
            #expect(exists(".manifest.json"))
            #expect(
                report.pruned
                    == [
                        "controllers/x-\(digest("x")).js", "deep/nested/z-\(digest("z")).js",
                        "helpers/a-\(digest("a")).js",
                    ])
            #expect(report.lines.last == "assets: 1 files, manifest written")

            let again = try AssetBuild.run(appRoot: root)
            #expect(again.lines == ["assets: 1 files, up to date — nothing written"])
        }
    }

    /// A script of 4 KB, big enough to be compressed.
    private static let large = String(repeating: "export const x = 1;\n", count: 205)

    @Test("text of 1 KB or more gets a compressed copy, which a second run keeps and an edit replaces")
    func compressedCopies() throws {
        try withAppRoot { root in
            try Self.seed(root)
            try write(Self.large, to: "app/javascript/large.js", in: root)
            try write(Self.large, to: "app/assets/images/large.png", in: root)
            let report = try AssetBuild.run(appRoot: root)

            let assets = root.appendingPathComponent("public/assets")
            let name = "large-\(digest(Self.large)).js"
            #expect(report.compressed == [name + ".gz"])
            #expect(
                report.lines.suffix(2) == [
                    "compressed 1 files with gzip", "assets: 4 files, manifest written",
                ])
            let copy = try Data(contentsOf: assets.appendingPathComponent(name + ".gz"))
            #expect(copy.starts(with: [0x1f, 0x8b]) && copy.count < Self.large.utf8.count / 10)
            #expect(
                try AssetManifest.read(from: assets.appendingPathComponent(".manifest.json")).entries.count
                    == 4)

            let before = try Self.snapshot(root)
            #expect(
                try AssetBuild.run(appRoot: root).lines == ["assets: 4 files, up to date — nothing written"])
            #expect(try Self.snapshot(root) == before)

            let edited = Self.large + "// edited"
            try write(edited, to: "app/javascript/large.js", in: root)
            let after = try AssetBuild.run(appRoot: root)
            #expect(after.pruned == [name, name + ".gz"])
            #expect(after.compressed == ["large-\(digest(edited)).js.gz"])
        }
    }

    @Test(
        "without gzip the build succeeds and says what is missing, and a later build with it adds the copies")
    func gzipMissing() throws {
        try withAppRoot { root in
            try write(Self.large, to: "app/javascript/large.js", in: root)
            let report = try AssetBuild.run(appRoot: root, path: "")
            #expect(report.gzipMissing && report.compressed == [])
            #expect(report.lines.contains("no gzip on PATH: browsers will download the assets uncompressed"))

            let later = try AssetBuild.run(appRoot: root)
            #expect(later.lines == ["compressed 1 files with gzip", "assets: 1 files, manifest unchanged"])
        }
    }

    @Test("a gzip that fails stops the build, and leaves no half-written copy")
    func gzipFails() throws {
        try withAppRoot { root in
            try write(Self.large, to: "app/javascript/large.js", in: root)
            try write("#!/bin/sh\necho partial\nexit 3\n", to: "tools/gzip", in: root)
            let tools = root.appendingPathComponent("tools")
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: tools.appendingPathComponent("gzip").path)
            #expect {
                try AssetBuild.run(appRoot: root, path: tools.path)
            } throws: { error in
                guard case .compressionFailed(_, status: 3)? = error as? AssetError else { return false }
                return true
            }
            #expect(try Self.snapshot(root).keys.allSatisfy { !$0.hasSuffix(".gz") })
        }
    }

    @Test("a tree with no load paths builds an empty manifest, then is up to date")
    func noLoadPaths() throws {
        try withAppRoot { root in
            let first = try AssetBuild.run(appRoot: root)
            #expect(first.lines == ["assets: 0 files, manifest written"])
            #expect(
                try AssetManifest.read(from: root.appendingPathComponent("public/assets/.manifest.json"))
                    .entries
                    == [:])

            let second = try AssetBuild.run(appRoot: root)
            #expect(second.lines == ["assets: 0 files, up to date — nothing written"])
        }
    }

    @Test("servedPaths prefixes /assets/")
    func servedPaths() {
        let manifest = AssetManifest(entries: ["app.css": "app-0123456789abcdef.css"])
        #expect(manifest.servedPaths() == ["app.css": "/assets/app-0123456789abcdef.css"])
    }

    @Test("a missing manifest and an unreadable one are typed errors")
    func manifestErrors() throws {
        try withAppRoot { root in
            let url = root.appendingPathComponent(".manifest.json")
            #expect(throws: AssetError.manifestMissing(path: url.path)) { try AssetManifest.read(from: url) }
            #expect(
                AssetError.manifestMissing(path: url.path).description
                    == "no asset manifest at \(url.path) — run App assets build")

            try Data("[1, 2]".utf8).write(to: url)
            let error = #expect(throws: AssetError.self) { try AssetManifest.read(from: url) }
            guard case .manifestUnreadable(let path, _) = error else {
                Issue.record("expected manifestUnreadable, got \(String(describing: error))")
                return
            }
            #expect(path == url.path)
        }
    }

    private static func tailwindStub(in root: URL) async throws {
        let url = root.appendingPathComponent("bin/tailwindcss")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await TestScript.write("#!/bin/sh\nprintf '/* tw */' > \"$4\"\n", to: url)
    }

    @Test("the build runs Tailwind first and digests its output")
    func buildsTailwindFirst() async throws {
        try await withAppRoot { root in
            try write("@import \"tailwindcss\";\n", to: Tailwind.entryPath, in: root)
            try await Self.tailwindStub(in: root)

            let report = try await onBlockingThread { try AssetBuild.run(appRoot: root, path: "") }

            #expect(report.tailwindBuilt)
            #expect(report.lines.first == "tailwind: built app/assets/builds/tailwind.css")
            let manifest = try AssetManifest.read(
                from: root.appendingPathComponent("public/assets/.manifest.json"))
            let served = try #require(manifest.entries["tailwind.css"])
            #expect(
                try String(
                    contentsOf: root.appendingPathComponent("public/assets/" + served), encoding: .utf8)
                    == "/* tw */")
        }
    }

    @Test("an entry stylesheet with no binary fails before writing public/assets")
    func missingBinaryWritesNothing() throws {
        try withAppRoot { root in
            try write("@import \"tailwindcss\";\n", to: Tailwind.entryPath, in: root)
            #expect(throws: AssetError.tailwindNotFound(path: "")) {
                try AssetBuild.run(appRoot: root, path: "")
            }
            #expect(
                !FileManager.default.fileExists(atPath: root.appendingPathComponent("public/assets").path))
        }
    }

    @Test("no entry stylesheet means no Tailwind line")
    func noEntryNoTailwind() throws {
        try withAppRoot { root in
            try Self.seed(root)
            let report = try AssetBuild.run(appRoot: root, path: "")
            #expect(!report.tailwindBuilt)
            #expect(report.lines.allSatisfy { !$0.hasPrefix("tailwind:") })
        }
    }
}
