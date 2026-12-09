import CumulusAssets
import Foundation
import Vapor

/// `App assets …` — the asset pipeline's commands, registered by
/// ``Application/Assets-swift.struct/configure()``.
struct AssetsCommandGroup: AsyncCommandGroup {
    let commands: [String: any AnyAsyncCommand] = ["build": AssetsBuildCommand()]

    let help = "Asset pipeline commands."
}

/// `App assets build` — builds Tailwind when the app has an entry
/// stylesheet, digests every load-path asset into `public/assets/`
/// and writes `public/assets/.manifest.json` (ADR 0011 decision 2). Rails
/// analogue: `bin/rails assets:precompile`. Runs in any environment; a
/// second run with unchanged inputs writes nothing and says so.
struct AssetsBuildCommand: AsyncCommand {
    struct Signature: CommandSignature {
        init() {}
    }

    let help =
        "Build Tailwind (if app/assets/tailwind/application.css exists), then digest app/assets/*, app/javascript and vendor/javascript into public/assets/ and write its .manifest.json."

    /// Where to look for `tailwindcss` after `bin/tailwindcss`; tests override it.
    var path = ProcessInfo.processInfo.environment["PATH"] ?? ""

    func run(using context: CommandContext, signature: Signature) async throws {
        let report = try AssetBuild.run(
            appRoot: URL(fileURLWithPath: context.application.directory.workingDirectory),
            path: path)
        for line in report.lines {
            context.console.print(line)
        }
    }
}
