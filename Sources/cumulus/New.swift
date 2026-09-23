import ArgumentParser
import Foundation

/// `cumulus new <name> [--path <cumulus-checkout>]` — scaffolds a runnable
/// Cumulus application. Rails analogue: `rails new path/to/app`, with two
/// deliberate divergences: the generated `Package.swift` wires the build
/// plugin so templates compile on the very first build, and every generated
/// `.swift` file is typed (a `Controller`, compiled `Template`s) rather than
/// left as ERB-style placeholders to fill in.
struct New: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Create a new Cumulus application.")

    /// A path, like `rails new path/to/app`; the app name is its last
    /// component.
    @Argument(help: "Application directory to create; its last component is the app name.")
    var name: String

    @Option(name: .long, help: "Use a local Cumulus checkout as a path dependency.")
    var path: String?

    func run() throws {
        let appName = try AppGenerator.validate(name: name)
        let destination = URL(fileURLWithPath: name)

        let dependency: CumulusDependency
        if let path {
            let cumulusCheckout = try AppGenerator.validate(cumulusPath: path)
            dependency = .path(AppGenerator.relativePath(from: destination, to: cumulusCheckout))
        } else {
            dependency = .gitBranch
        }

        let generator = AppGenerator(
            destination: destination,
            appName: appName,
            cumulusDependency: dependency
        )

        let created = try generator.generate()
        for relativePath in created {
            print("create  \(relativePath)")
        }
    }
}
