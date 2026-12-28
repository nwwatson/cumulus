import CumulusAssets
import CumulusView
import Foundation
import Vapor

/// Loads `public/assets/.manifest.json` once when a production app boots
/// (ADR 0011 decision 3: "required when `serve` starts").
///
/// Vapor boots — running every lifecycle handler — *before* it dispatches
/// the command, so this cannot tell `serve` from `db prepare` or `routes`:
/// in production all of them require the manifest, and a missing one throws
/// ``AssetError/manifestMissing(path:)`` so the server does not start. The
/// one exception is `assets` itself: ADR 0011 says `App assets build` runs in
/// any environment, and on a fresh checkout (or the generated Dockerfile's
/// build stage) the manifest it is about to write cannot exist yet; the
/// same command also skips the database connect (ADR 0018). Every other
/// environment ignores the manifest even when present, so a stale local
/// build never shadows development edits.
///
/// With an importmap configured, this is also where its pins are resolved
/// against the manifest: an unresolved pin throws, so the server does not
/// start, and the error names the pin (ADR 0011 decision 3).
///
/// Only the sync `didBoot` is implemented: the async default forwards to it,
/// and `VaporTesting`'s `app.testing()` calls only the sync path.
package struct AssetBootHandler: LifecycleHandler {
    package func didBoot(_ application: Application) throws {
        guard application.environment == .production,
            !Self.isAssetsCommand(application.environment.arguments)
        else { return }
        let directory = URL(fileURLWithPath: application.directory.workingDirectory)
            .appendingPathComponent(AssetManifest.directory)
        let manifest = try AssetManifest.read(from: directory.appendingPathComponent(AssetManifest.fileName))
        let served = manifest.servedPaths()
        var importmapTags = SafeHTML(trusted: "")
        if let importmap = application.cumulus.assets.importmap {
            let resolution = importmap.resolve(
                logicalPaths: manifest.entries.keys, servedPath: { served[$0] ?? "/assets/" + $0 })
            if let problem = resolution.problems.first { throw problem }
            importmapTags = ImportmapTags.render(resolution)
        }
        let previous = application.cumulus.assets.state?.loads ?? 0
        let servedNames = Set(manifest.entries.values)
        let compressedNames = servedNames.filter {
            FileManager.default.fileExists(
                atPath: directory.appendingPathComponent($0 + AssetCompression.suffix).path)
        }
        application.cumulus.assets.state = AssetState(
            paths: served, servedNames: servedNames, compressedNames: compressedNames, loads: previous + 1,
            importmapTags: importmapTags)
    }

    /// Whether `arguments` (executable first, `--env` already stripped by
    /// `Environment.detect`) invoke the `assets` command group.
    ///
    /// The one definition of that question: this handler's manifest
    /// exemption and `app.cumulus.database.connect()`'s skip (CumulusData,
    /// ADR 0018) both call it, so the two exemptions cannot drift.
    package static func isAssetsCommand(_ arguments: [String]) -> Bool {
        arguments.dropFirst().first == "assets"
    }
}
