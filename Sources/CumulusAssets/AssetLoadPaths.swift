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

    /// The logical-path prefix a load-path-relative `directory` contributes,
    /// or `nil` when it is not under a load path: `app/javascript` → `""`,
    /// `app/javascript/controllers` → `"controllers/"`, likewise for
    /// `vendor/javascript` and `app/assets/<sub>` (any `<sub>` but
    /// `tailwind`). The string twin of ``roots(in:)``, kept in step with it by
    /// a test, so `Importmap.pinAll` needs no filesystem in production.
    public static func logicalPrefix(of directory: String) -> String? {
        var trimmed = directory
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)

        let rest: ArraySlice<String>
        if parts.starts(with: ["app", "javascript"]) || parts.starts(with: ["vendor", "javascript"]) {
            rest = parts.dropFirst(2)
        } else if parts.count >= 3, parts[0] == "app", parts[1] == "assets", parts[2] != "tailwind",
            !parts[2].isEmpty, !parts[2].hasPrefix(".")
        {
            rest = parts.dropFirst(3)
        } else {
            return nil
        }
        return rest.isEmpty ? "" : rest.joined(separator: "/") + "/"
    }
}
