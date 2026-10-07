import Foundation

/// One directory a logical asset path is relative to.
///
/// Rails analogue: one entry of Propshaft's `config.assets.paths`.
public struct AssetLoadPath: Sendable, Equatable {
    /// The directory relative to the app root, `/`-separated
    /// (`app/assets/stylesheets`).
    public let relativePath: String

    /// The directory itself.
    public let url: URL

    public init(relativePath: String, url: URL) {
        self.relativePath = relativePath
        self.url = url
    }
}

/// The load paths of ADR 0011 decision 3.
///
/// Rails analogue: Propshaft's load paths — each immediate subdirectory of
/// `app/assets` except `tailwind/` (the Tailwind *source*), then
/// `app/javascript`, then `vendor/javascript`. `public/` is never one.
public enum AssetLoadPaths {
    /// The load paths that exist under `appRoot`, in lookup order: the
    /// `app/assets` subdirectories sorted by name, then `app/javascript`,
    /// then `vendor/javascript`. Hidden entries are never roots.
    public static func roots(in appRoot: URL) -> [AssetLoadPath] {
        let fileManager = FileManager.default

        func isDirectory(_ relativePath: String) -> Bool {
            var isDirectory: ObjCBool = false
            return fileManager.fileExists(
                atPath: appRoot.appendingPathComponent(relativePath).path, isDirectory: &isDirectory)
                && isDirectory.boolValue
        }

        let assetDirectories =
            ((try? fileManager.contentsOfDirectory(atPath: appRoot.appendingPathComponent("app/assets").path))
            ?? [])
            .filter { !$0.hasPrefix(".") && $0 != "tailwind" && isDirectory("app/assets/" + $0) }
            .sorted()
            .map { "app/assets/" + $0 }

        return (assetDirectories + ["app/javascript", "vendor/javascript"].filter(isDirectory))
            .map { AssetLoadPath(relativePath: $0, url: appRoot.appendingPathComponent($0)) }
    }
}
