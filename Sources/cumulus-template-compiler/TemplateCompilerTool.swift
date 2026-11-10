import CumulusTemplates
import Foundation

/// The executable `CumulusTemplatePlugin` runs once per template: compiles one
/// `.html`, `.xml`, `.rss` or `.txt` file to one Swift file.
///
/// ```
/// cumulus-template-compiler <input.html|.xml|.rss|.txt> <output.swift> <view-path>
/// ```
///
/// `input` is the template's real path and `view-path` its path relative to
/// the views root (`posts/show.html`, `feeds/index.rss`), which names the
/// generated type and, by its extension, fixes the format (ADR 0012). The
/// generated Swift is written to `output.swift` — parent directories created —
/// only when the template compiles; every diagnostic, warnings included, goes
/// to standard error as `Diagnostic.render` prints it, and any error (or a
/// file that cannot be read or written) exits 1, which fails the build.
///
/// Rails analogue: `ActionView::Template#compile!`, invoked by the resolver
/// on first render; here it is invoked by the build system, once per changed
/// template, before the app is compiled.
///
/// One template is named two ways on purpose. The tool's own diagnostics carry
/// `input` — the real absolute path SwiftPM hands the plugin, the same
/// spelling swiftc uses for ordinary sources — so a build log's
/// `file:line:col: error:` line is editor-clickable. The generated
/// `#sourceLocation(file:)` pragmas carry `PragmaFileName.derive(fromViewPath:)`
/// (`posts.show.html`) instead, because any real path would make swiftc warn
/// about a conflicting `#fileID` for every pair of views that share a file
/// name; `PragmaFileName` records why.
///
/// The command line is hand-parsed: every app build builds this tool before
/// its first template compiles, and swift-argument-parser would add its build
/// time to every consumer's clean build for three positionals.
@main
struct TemplateCompilerTool {
    static func main() {
        exit(run(arguments: Array(CommandLine.arguments.dropFirst()), standardError: .standardError))
    }

    static let usage =
        "usage: cumulus-template-compiler <input\(TemplateFormat.extensions.joined(separator: "|"))> <output.swift> <view-path>"

    /// Runs one compilation and returns the process exit status: 0 when the
    /// Swift was written, 1 otherwise.
    static func run(arguments: [String], standardError: FileHandle) -> Int32 {
        guard arguments.count == 3 else {
            print(usage, to: standardError)
            return 1
        }
        let input = arguments[0]
        let output = URL(fileURLWithPath: arguments[1])
        let viewPath = arguments[2]

        let source: String
        do {
            source = try String(contentsOf: URL(fileURLWithPath: input), encoding: .utf8)
        } catch {
            print("error: cannot read \(input): \(error.localizedDescription)", to: standardError)
            return 1
        }

        let result = TemplateCompiler(
            source: source,
            path: viewPath,
            pragmaFile: PragmaFileName.derive(fromViewPath: viewPath),
            diagnosticsFile: input
        ).compile()

        if !result.diagnostics.isEmpty {
            print(Diagnostic.render(result.diagnostics), to: standardError)
        }
        guard let swift = result.swift else { return 1 }

        do {
            try FileManager.default.createDirectory(
                at: output.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try swift.write(to: output, atomically: true, encoding: .utf8)
        } catch {
            print("error: cannot write \(output.path): \(error.localizedDescription)", to: standardError)
            return 1
        }
        return 0
    }

    /// Writes `line` and a newline to `handle`.
    private static func print(_ line: String, to handle: FileHandle) {
        handle.write(Data((line + "\n").utf8))
    }
}
