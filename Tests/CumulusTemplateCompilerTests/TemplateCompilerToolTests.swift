import CumulusTemplates
import Foundation
import Testing

@testable import cumulus_template_compiler

/// The build plugin's tool (#10), run in process: one template file in, one
/// Swift file out, diagnostics on standard error, non-zero on any error.
@Suite("Template compiler tool")
struct TemplateCompilerToolTests {
    /// The golden corpus, whose inputs double as realistic templates here.
    static let goldens = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // CumulusTemplateCompilerTests
        .deletingLastPathComponent()  // Tests
        .appendingPathComponent("CumulusTemplatesTests/Goldens")

    @Test("compiles a valid template")
    func compilesAValidTemplate() throws {
        try Self.withTemporaryDirectory { directory in
            let source = try Self.golden("codegen-props")
            let input = directory.appendingPathComponent("input.html")
            try source.write(to: input, atomically: true, encoding: .utf8)
            let output = directory.appendingPathComponent("out/nested/dir/PostsShow.swift")

            let run = Self.run([input.path, output.path, "posts/show.html"])

            #expect(run.status == 0)
            #expect(run.stderr.isEmpty)
            let expected = try #require(
                TemplateCompiler(
                    source: source,
                    path: "posts/show.html",
                    pragmaFile: "posts.show.html",
                    diagnosticsFile: input.path
                ).compile().swift
            )
            #expect(try String(contentsOf: output, encoding: .utf8) == expected)
        }
    }

    /// The format comes from the view path, not the input's file name: the
    /// plugin passes both, and the view path is what an app's type is named
    /// from (ADR 0012).
    @Test("compiles a text template through the tool")
    func compilesATextTemplateThroughTheTool() throws {
        try Self.withTemporaryDirectory { directory in
            let input = directory.appendingPathComponent("index.txt")
            try Self.golden("text-trim", input: "input.txt").write(
                to: input, atomically: true, encoding: .utf8)
            let output = directory.appendingPathComponent("RobotsIndex.swift")

            let run = Self.run([input.path, output.path, "robots/index.txt"])

            #expect(run.status == 0)
            #expect(run.stderr.isEmpty)
            let swift = try String(contentsOf: output, encoding: .utf8)
            #expect(swift.contains("struct RobotsIndex: TextTemplate {"))
            #expect(swift.contains("func render(into buffer: inout TextBuffer, context: RenderContext) {"))
            #expect(swift.contains(#"#sourceLocation(file: "robots.index.txt", line: 1)"#))
        }
    }

    @Test("the usage names every template extension")
    func usageNamesEveryTemplateExtension() {
        #expect(
            TemplateCompilerTool.usage
                == "usage: cumulus-template-compiler <input.html|.xml|.rss|.txt> <output.swift> <view-path>"
        )
    }

    @Test("fails and writes nothing on a compile error")
    func failsAndWritesNothingOnACompileError() throws {
        try Self.withTemporaryDirectory { directory in
            let input = directory.appendingPathComponent("input.html")
            try "<h1>{ post.title".write(to: input, atomically: true, encoding: .utf8)
            let output = directory.appendingPathComponent("out/PostsShow.swift")

            let run = Self.run([input.path, output.path, "posts/show.html"])

            #expect(run.status == 1)
            #expect(!FileManager.default.fileExists(atPath: output.path))
            let first = try #require(run.stderr.split(separator: "\n").first)
            #expect(first.hasPrefix("\(input.path):1:5: error: "))
        }
    }

    @Test("does not clobber a previous output on error")
    func doesNotClobberAPreviousOutputOnError() throws {
        try Self.withTemporaryDirectory { directory in
            let input = directory.appendingPathComponent("input.html")
            try "<h1>{ post.title".write(to: input, atomically: true, encoding: .utf8)
            let output = directory.appendingPathComponent("PostsShow.swift")
            try "// sentinel".write(to: output, atomically: true, encoding: .utf8)

            let run = Self.run([input.path, output.path, "posts/show.html"])

            #expect(run.status == 1)
            #expect(try String(contentsOf: output, encoding: .utf8) == "// sentinel")
        }
    }

    @Test("prints warnings and still succeeds")
    func printsWarningsAndStillSucceeds() throws {
        try Self.withTemporaryDirectory { directory in
            let input = directory.appendingPathComponent("input.html")
            try Self.golden("warning-unused-children").write(to: input, atomically: true, encoding: .utf8)
            let output = directory.appendingPathComponent("LayoutsPublic.swift")

            let run = Self.run([input.path, output.path, "layouts/public.html"])

            #expect(run.status == 0)
            #expect(FileManager.default.fileExists(atPath: output.path))
            #expect(run.stderr.contains(": warning: "))
            #expect(run.stderr.hasPrefix("\(input.path):"))
            // A `layouts/` view path names a type inside `Layouts` (#47).
            let swift = try String(contentsOf: output, encoding: .utf8)
            #expect(swift.contains("extension Layouts {\n    struct Public: Layout {"))
        }
    }

    @Test("reports an unreadable input")
    func reportsAnUnreadableInput() throws {
        try Self.withTemporaryDirectory { directory in
            let input = directory.appendingPathComponent("missing.html")
            let output = directory.appendingPathComponent("Missing.swift")

            let run = Self.run([input.path, output.path, "missing.html"])

            #expect(run.status == 1)
            #expect(run.stderr.contains("error: cannot read"))
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }
    }

    @Test("rejects a wrong argument count", arguments: [[], ["a.html"], ["a", "b", "c", "d"]])
    func rejectsAWrongArgumentCount(arguments: [String]) {
        let run = Self.run(arguments)

        #expect(run.status == 1)
        #expect(run.stderr.contains("usage: cumulus-template-compiler"))
    }

    // MARK: Helpers

    private static func golden(_ name: String, input: String = "input.html") throws -> String {
        try String(
            contentsOf: goldens.appendingPathComponent(name).appendingPathComponent(input),
            encoding: .utf8
        )
    }

    /// Runs the tool with a pipe as standard error and returns its status and
    /// everything it wrote there.
    private static func run(_ arguments: [String]) -> (status: Int32, stderr: String) {
        let pipe = Pipe()
        let status = TemplateCompilerTool.run(
            arguments: arguments,
            standardError: pipe.fileHandleForWriting
        )
        try? pipe.fileHandleForWriting.close()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (status, String(decoding: data, as: UTF8.self))
    }

    private static func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-template-tool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}
