import Foundation
import PackagePlugin

/// Compiles every template in a target to Swift, one build command per
/// template, by running `cumulus-template-compiler` (ADR 0002).
///
/// A template is a `.html`, `.xml`, `.rss` or `.txt` file (ADR 0012), matched
/// by its exact lower-case extension — `index.RSS` is not a template of any
/// format. The extension picks what the file compiles to (`Template`,
/// `XMLTemplate` or `TextTemplate`); the compiler reads it from the view path.
///
/// An app opts a target in with one line —
/// `plugins: [.plugin(name: "CumulusTemplatePlugin", package: "cumulus")]` —
/// and never registers a view by hand.
///
/// Rails analogue: `ActionView::Resolver` finding `app/views/**` and compiling
/// each template on first render. Here discovery and compilation happen at
/// build time, and the build system owns incrementality: each command's only
/// input is its template and its only output is one generated file, so editing
/// a template re-runs exactly that template's command, and adding or deleting
/// one is picked up by the next build.
///
/// The views root is the first `views` directory beneath the target's
/// directory; a template's view path is everything after it
/// (`app/views/posts/show.html` → `posts/show.html` → `PostsShow`). The same
/// sentence lives in `TemplateTypeName`'s doc: plugins cannot import package
/// targets, so the rule is restated here rather than shared. An `.html` with
/// no `views` ancestor is an error, not a skip — in a target that uses this
/// plugin, every `.html` is a template. An `.xml`, `.rss` or `.txt` with no
/// `views` ancestor is skipped silently: those extensions are routinely
/// fixtures and resources (ADR 0012).
///
/// The generated file is named for the type, and the type is the view path
/// minus its template extension, so `feeds/index.html` and `feeds/index.rss`
/// both name `FeedsIndex` — a stem collision the plugin refuses, naming both
/// files, with the same check that refuses two views whose type names differ
/// only by case (ADR 0012, 0020).
@main
struct CumulusTemplatePlugin: BuildToolPlugin {
    /// The template extensions, without the dot. Restates
    /// `TemplateFormat.extensions` (plugins cannot import package targets);
    /// change both together.
    private static let extensions = ["html", "xml", "rss", "txt"]

    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        guard let module = target as? SourceModuleTarget else { return [] }
        let tool = try context.tool(named: "cumulus-template-compiler").url
        let generated = context.pluginWorkDirectoryURL.appendingPathComponent("Generated", isDirectory: true)
        let root = module.directoryURL.standardizedFileURL.pathComponents

        // `pathExtension ==` pins the match to the exact lower-case extension
        // whatever `sourceFiles(withSuffix:)`'s case rule is, so `index.RSS`
        // is never compiled (and never compiled as HTML).
        let templates = Self.extensions.flatMap { ext in
            module.sourceFiles(withSuffix: "." + ext).map(\.url).filter { $0.pathExtension == ext }
        }
        .sorted { $0.path < $1.path }

        var commands: [Command] = []
        var claimed: [String: (viewPath: String, fileName: String)] = [:]
        for template in templates {
            guard let viewPath = Self.viewPath(of: template, under: root) else {
                if template.pathExtension == "html" {
                    Diagnostics.error(
                        "\(template.path): not under a views/ directory; every .html in a target that uses "
                            + "CumulusTemplatePlugin is a template"
                    )
                }
                continue
            }
            guard let fileName = Self.fileName(forViewPath: viewPath) else {
                Diagnostics.error("\(template.path): nothing nameable remains of the view path \(viewPath)")
                continue
            }
            let key = fileName.lowercased()
            if let previous = claimed[key] {
                Diagnostics.error(
                    "\(template.path): compiles to \(fileName) (\(fileName).swift), the same type ignoring "
                        + "case as \(previous.fileName) from \(previous.viewPath) — two views may not name "
                        + "one type, and names must also differ ignoring case (ADR 0007, 0012, 0020)"
                )
                continue
            }
            claimed[key] = (viewPath, fileName)
            let output = generated.appendingPathComponent(fileName + ".swift")
            commands.append(
                .buildCommand(
                    displayName: "Compiling template \(viewPath)",
                    executable: tool,
                    arguments: [template.path, output.path, viewPath],
                    inputFiles: [template],
                    outputFiles: [output]
                )
            )
        }
        return commands
    }

    /// The components after the first `views` directory beneath the target
    /// directory, joined by `/`; `nil` when there is no such directory.
    private static func viewPath(of template: URL, under root: [String]) -> String? {
        let components = template.standardizedFileURL.pathComponents
        guard components.count > root.count, Array(components.prefix(root.count)) == root else { return nil }
        let relative = components.dropFirst(root.count)
        guard let views = relative.dropLast().firstIndex(of: "views") else { return nil }
        return relative[(views + 1)...].joined(separator: "/")
    }

    /// The generated file's name without extension: the qualified name of the
    /// type the template compiles to (`posts/show.html` → `PostsShow`,
    /// `feeds/index.rss` → `FeedsIndex`, `layouts/public.html` →
    /// `Layouts.Public`).
    ///
    /// SwiftPM compiles every output of this plugin into the target's one
    /// module and requires every source's *basename* to be unique, so mirroring
    /// the views tree (`authors/show.swift`, `categories/show.swift`) fails the
    /// build. Two views share a file name iff their type names are equal
    /// ignoring case — type names are case-sensitive, macOS's default
    /// filesystem is not — so the caller refuses case-folded duplicates with a
    /// diagnostic naming both views (ADR 0020).
    ///
    /// Restates `TemplateTypeName.derive(fromViewPath:)` (ADR 0007) because
    /// plugins cannot import package targets: drop one trailing template
    /// extension (`.html`, `.xml`, `.rss` or `.txt` — only the last, ADR
    /// 0012); a leading `components/` is dropped and a leading `layouts/` is
    /// dropped and prefixes `Layouts.`; split on `/`, `-`, `_`, `.` and
    /// whitespace; keep `[A-Za-z0-9_]`; capitalise each piece's first
    /// character; concatenate; a leading digit gains `_`. `nil` when nothing
    /// nameable remains. Change both together.
    private static func fileName(forViewPath path: String) -> String? {
        var body = Substring(path)
        var prefix = ""
        if let ext = extensions.first(where: { body.hasSuffix("." + $0) }) {
            body = body.dropLast(ext.count + 1)
        }
        if body.hasPrefix("components/") {
            body = body.dropFirst("components/".count)
        } else if body.hasPrefix("layouts/") {
            body = body.dropFirst("layouts/".count)
            prefix = "Layouts."
        }

        var name = ""
        for piece in body.split(whereSeparator: {
            $0 == "/" || $0 == "-" || $0 == "_" || $0 == "." || $0.isWhitespace
        }) {
            let cleaned = piece.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
            guard let first = cleaned.first else { continue }
            name += first.uppercased() + String(cleaned.dropFirst())
        }
        guard let first = name.first else { return nil }
        return prefix + (first.isNumber ? "_" + name : name)
    }
}
