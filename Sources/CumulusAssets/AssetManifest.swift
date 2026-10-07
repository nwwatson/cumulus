import Foundation

/// `public/assets/.manifest.json`: logical path → digested name, relative to
/// `public/assets/` (`"app.css": "app-<digest>.css"`).
///
/// Rails analogue: Propshaft's `.manifest.json`, the same name and the same
/// flat JSON object. Written by `App assets build`, read once when a
/// production server boots (ADR 0011 decision 2).
public struct AssetManifest: Sendable, Equatable, Codable {
    /// Logical path → served name relative to ``directory``.
    public var entries: [String: String]

    /// The manifest's file name inside ``directory``.
    public static let fileName = ".manifest.json"

    /// Where digested files and the manifest live, relative to the app root.
    public static let directory = "public/assets"

    public init(entries: [String: String] = [:]) {
        self.entries = entries
    }

    public init(from decoder: any Decoder) throws {
        entries = try decoder.singleValueContainer().decode([String: String].self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(entries)
    }

    /// Reads the manifest file at `url`. A missing file throws
    /// ``AssetError/manifestMissing(path:)``; anything that is not a JSON
    /// object of strings throws ``AssetError/manifestUnreadable(path:reason:)``.
    public static func read(from url: URL) throws -> AssetManifest {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AssetError.manifestMissing(path: url.path)
        }
        do {
            return try JSONDecoder().decode(AssetManifest.self, from: Data(contentsOf: url))
        } catch {
            throw AssetError.manifestUnreadable(path: url.path, reason: String(describing: error))
        }
    }

    /// The manifest's bytes: keys sorted so the output is stable.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Writes the manifest file to `url`.
    public func write(to url: URL) throws {
        try encoded().write(to: url, options: .atomic)
    }

    /// Logical path → the full path it is served at (`/assets/<name>`), the
    /// values `RenderContext.assetPaths` holds.
    public func servedPaths() -> [String: String] {
        entries.mapValues { "/assets/" + $0 }
    }
}
