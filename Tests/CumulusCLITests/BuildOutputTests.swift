import CumulusTemplates
import CumulusTestSubprocess
import Foundation
import Testing

@testable import cumulus_cli

/// The filter between `swift build`'s stderr and the terminal (#662). The
/// samples are real output of Swift 6.4.4, with the paths and the several
/// thousand characters of flags shortened.
@Suite("Build output")
struct BuildOutputTests {
    private static let views = ["layouts.application.html": "/code/blog/app/views/layouts/application.html"]

    /// What the terminal shows for `output`, colors removed.
    private static func shown(_ output: String, failed: Bool = true) -> String {
        var filter = BuildOutput(views: views)
        var lines = output.components(separatedBy: "\n").compactMap { filter.filter($0) }
        lines += filter.finish(failed: failed)
        return lines.joined(separator: "\n").replacing(/\u{1B}\[[0-9;]*m/, with: "")
    }

    @Test("a template error shows the view's path, without the compile command")
    func templateError() {
        let output = """
            error: SwiftCompile normal arm64 /code/blog/.build/PostsShow.swift failed with a nonzero exit code. \
            Command line:     cd /code/blog
                builtin-SwiftPerFileCompile PostsShow.swift
            layouts.application.html:12:35: \u{1B}[1;31merror: \u{1B}[1;39mtype 'Routes' has no member 'root'\u{1B}[0;0m
            \u{1B}[0;36m 3 |\u{1B}[0;0m         var out = ""
               |                       `- error: type 'Routes' has no member 'root'
            Failed frontend command:
            /usr/bin/swift-frontend -frontend -c /code/blog/app/Entrypoint.swift -module-name App
            error: Build failed
            """
        #expect(
            Self.shown(output) == """
                /code/blog/app/views/layouts/application.html:12:35: error: type 'Routes' has no member 'root'
                 3 |         var out = ""
                   |                       `- error: type 'Routes' has no member 'root'
                error: Build failed
                """)
    }

    @Test("colors reach the terminal unchanged")
    func keepsColors() {
        var filter = BuildOutput(views: Self.views)
        #expect(
            filter.filter("layouts.application.html:1:2: \u{1B}[1;31merror: \u{1B}[0;0mno")
                == "/code/blog/app/views/layouts/application.html:1:2: \u{1B}[1;31merror: \u{1B}[0;0mno")
    }

    @Test("several Swift errors under one command all show; warnings and unknown files are untouched")
    func swiftErrors() {
        let kept = """
            /code/blog/app/A.swift:1:20: error: cannot convert value of type 'String' to specified type 'Int'
            1 | let a: Int = "x"
              |                    `- error: cannot convert value of type 'String' to specified type 'Int'

            /code/blog/app/B.swift:2:9: warning: 'unused' was never used
            other.html:1:1: error: not one of this app's views
            """
        let output = """
            error: SwiftCompile normal arm64 failed with a nonzero exit code. Command line:     cd /code/blog
               \u{20}
            \(kept)
            """
        #expect(Self.shown(output) == kept)
        #expect(Self.shown(kept, failed: false) == kept)
    }

    @Test("a compile that failed with no located error keeps its heading, so the failure is never silent")
    func unexplainedFailure() {
        let output = """
            error: SwiftCompile normal arm64 /code/blog/app/A.swift failed with a nonzero exit code. Command line:     cd /x
                builtin-SwiftPerFileCompile A.swift
            Stack dump:
            """
        #expect(
            Self.shown(output) == """
                Stack dump:
                error: SwiftCompile normal arm64 /code/blog/app/A.swift failed with a nonzero exit code
                """)
        #expect(Self.shown(output, failed: false) == "Stack dump:")
    }

    @Test("a failed command that is not a compile keeps its heading and its own output")
    func otherCommands() {
        let output = """
            error: Ld /code/blog/.build/App normal failed with a nonzero exit code. Command line:     cd /code/blog
                /usr/bin/clang -o App
            Undefined symbols for architecture arm64:
            """
        #expect(
            Self.shown(output) == """
                error: Ld /code/blog/.build/App normal failed with a nonzero exit code
                Undefined symbols for architecture arm64:
                """)
    }

    @Test("every view's key is the name the build tool gives swiftc")
    func viewPathsMatchThePragmas() throws {
        let app = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-build-output-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: app) }
        let views = ["layouts/application.html", "admin/posts/show.html", "pages/sitemap.xml", "home.html"]
        for view in views {
            let url = app.appendingPathComponent("app/views/" + view)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        let paths = BuildOutput.viewPaths(app: app)
        for view in views {
            let path = try #require(paths[PragmaFileName.derive(fromViewPath: view)], "\(view)")
            #expect(path.hasSuffix("/app/views/" + view))
            #expect(FileManager.default.fileExists(atPath: path))
        }
        #expect(BuildOutput.viewPaths(app: app.appendingPathComponent("absent")).isEmpty)
    }

    @Test("Builder sends a failing swift build's errors through the filter", .timeLimit(.minutes(5)))
    func builderFilters() async throws {
        let app = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-build-output-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: app) }
        let view = app.appendingPathComponent("app/views/layouts/application.html")
        try FileManager.default.createDirectory(
            at: view.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: view)
        try Data(
            """
            // swift-tools-version: 6.2
            import PackageDescription
            let package = Package(
                name: "Tiny", targets: [.executableTarget(name: "App", path: "app", exclude: ["views"])])
            """.utf8
        ).write(to: app.appendingPathComponent("Package.swift"))
        try Data(
            """
            enum Routes {}
            #sourceLocation(file: "layouts.application.html", line: 12)
            print(Routes.root)
            """.utf8
        ).write(to: app.appendingPathComponent("app/main.swift"))
        let log = app.appendingPathComponent("errors.txt")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let errors = try FileHandle(forWritingTo: log)

        let result = try await onBlockingThread { try Builder(app: app).build(errors: errors) }

        #expect(!result.succeeded)
        let shown = try String(contentsOf: log, encoding: .utf8).replacing(/\u{1B}\[[0-9;]*m/, with: "")
        // The `native` build system writes errors to stdout, which is not
        // filtered; only then is the log without them.
        withKnownIssue("a build system that writes errors to stdout", isIntermittent: true) {
            #expect(shown.contains("app/views/layouts/application.html:12:"), "\(shown)")
        } when: {
            shown.isEmpty
        }
        #expect(!shown.contains("swift-frontend"), "\(shown)")
        #expect(!shown.contains("Command line:"), "\(shown)")
    }
}
