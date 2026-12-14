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

            let run = try Self.run([input.path, output.path, "posts/show.html"])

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

            let run = try Self.run([input.path, output.path, "robots/index.txt"])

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

            let run = try Self.run([input.path, output.path, "posts/show.html"])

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

            let run = try Self.run([input.path, output.path, "posts/show.html"])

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

            let run = try Self.run([input.path, output.path, "layouts/public.html"])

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

            let run = try Self.run([input.path, output.path, "missing.html"])

            #expect(run.status == 1)
            #expect(run.stderr.contains("error: cannot read"))
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }
    }

    @Test("rejects a wrong argument count", arguments: [[], ["a.html"], ["a", "b", "c", "d"]])
    func rejectsAWrongArgumentCount(arguments: [String]) throws {
        let run = try Self.run(arguments)

        #expect(run.status == 1)
        #expect(run.stderr.contains("usage: cumulus-template-compiler"))
    }

    /// More standard error than a pipe holds (64 KB): the snippet echoes the
    /// 200 KB source line. With a pipe nobody drains, the tool's write never
    /// returns (#382).
    @Test("diagnostics larger than a pipe buffer are captured whole")
    func capturesDiagnosticsLargerThanAPipeBuffer() throws {
        try Self.withTemporaryDirectory { directory in
            let input = directory.appendingPathComponent("input.html")
            let output = directory.appendingPathComponent("Show.swift")
            try Data(("<h1>{ post.title" + String(repeating: "x", count: 200_000)).utf8).write(to: input)

            let run = try Self.run([input.path, output.path, "posts/show.html"])

            #expect(run.status == 1)
            #expect(run.stderr.utf8.count > 200_000)
            #expect(run.stderr.split(separator: "\n").first?.hasPrefix("\(input.path):1:5: error: ") == true)
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }
    }

    // MARK: Helpers

    private static func golden(_ name: String, input: String = "input.html") throws -> String {
        try String(
            contentsOf: goldens.appendingPathComponent(name).appendingPathComponent(input),
            encoding: .utf8
        )
    }

    /// Runs the tool with a temporary file as standard error and returns its
    /// status and everything it wrote there. A file, not a pipe: the tool
    /// runs in this process and nothing drains a pipe while it writes (#382).
    private static func run(_ arguments: [String]) throws -> (status: Int32, stderr: String) {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-template-tool-stderr-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = try FileHandle(forWritingTo: file)
        let status = TemplateCompilerTool.run(arguments: arguments, standardError: handle)
        try handle.close()
        return (status, String(decoding: try Data(contentsOf: file), as: UTF8.self))
    }

    private static func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-template-tool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}
