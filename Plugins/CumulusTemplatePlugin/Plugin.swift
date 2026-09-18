import Foundation
import PackagePlugin

/// Compiles every `.html` template in a target to Swift, one build command per
/// template, by running `cumulus-template-compiler` (ADR 0002).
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
/// plugin, every `.html` is a template.
@main
struct CumulusTemplatePlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        guard let module = target as? SourceModuleTarget else { return [] }
        let tool = try context.tool(named: "cumulus-template-compiler").url
        let generated = context.pluginWorkDirectoryURL.appendingPathComponent("Generated", isDirectory: true)
        let root = module.directoryURL.standardizedFileURL.pathComponents

        let templates = module.sourceFiles(withSuffix: ".html")
            .map(\.url)
            .sorted { $0.path < $1.path }

        var commands: [Command] = []
        for template in templates {
            guard let viewPath = Self.viewPath(of: template, under: root) else {
                Diagnostics.error(
                    "\(template.path) is not under a views/ directory; every .html in a target that uses "
                        + "CumulusTemplatePlugin is a template"
                )
                continue
            }
            let output = generated.appendingPathComponent(
                String(viewPath.dropLast(".html".count)) + ".swift"
            )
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
}
