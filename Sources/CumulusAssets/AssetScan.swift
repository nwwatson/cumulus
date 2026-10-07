import Foundation

/// One asset found under a load path.
public struct AssetFile: Sendable, Equatable {
    /// The path relative to its load path (`application.css`,
    /// `controllers/toc_controller.js`) — what a template passes to
    /// `context.assetPath(_:)`.
    public let logicalPath: String

    /// The file itself.
    public let url: URL

    /// The load path it was found under.
    public let loadPath: AssetLoadPath

    public init(logicalPath: String, url: URL, loadPath: AssetLoadPath) {
        self.logicalPath = logicalPath
        self.url = url
        self.loadPath = loadPath
    }
}

/// Walks the load paths (ADR 0011 decision 2, step 2).
///
/// Rails analogue: Propshaft's `LoadPath#assets`.
public enum AssetScan {
    /// Every regular file under every load path of `appRoot`, sorted by
    /// logical path. Any path component that starts with `.` (`.keep`,
    /// `.DS_Store`) is skipped. Two files with one logical path throw
    /// ``AssetError/duplicateLogicalPath(logicalPath:first:second:)``.
    public static func scan(_ appRoot: URL) throws -> [AssetFile] {
        let fileManager = FileManager.default
        var files: [String: AssetFile] = [:]
        for root in AssetLoadPaths.roots(in: appRoot) {
            // Relative strings, not `enumerator(at:)`: Darwin realpaths URL
            // entries under a symlinked ancestor (`/tmp`, `/var/folders`).
            guard let enumerator = fileManager.enumerator(atPath: root.url.path) else { continue }
            while let relative = enumerator.nextObject() as? String {
                let url = root.url.appendingPathComponent(relative)
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
                if relative.split(separator: "/").contains(where: { $0.hasPrefix(".") }) {
                    if isDirectory.boolValue { enumerator.skipDescendants() }
                    continue
                }
                guard !isDirectory.boolValue else { continue }
                if let existing = files[relative] {
                    throw AssetError.duplicateLogicalPath(
                        logicalPath: relative,
                        first: existing.loadPath.relativePath + "/" + relative,
                        second: root.relativePath + "/" + relative)
                }
                files[relative] = AssetFile(logicalPath: relative, url: url, loadPath: root)
            }
        }
        return files.values.sorted { $0.logicalPath < $1.logicalPath }
    }
}
