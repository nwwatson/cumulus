import PackagePlugin

/// Build-tool plugin that will compile app/views/**/*.html into Swift via
/// CumulusTemplates (M0). Currently a no-op so the package builds while the
/// compiler grows behind golden tests; it is not yet attached to any target.
@main
struct CumulusTemplatePlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        []
    }
}
