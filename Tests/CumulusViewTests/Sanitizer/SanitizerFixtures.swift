import Foundation

/// Paths to the sanitizer's fixtures, read from the source tree through
/// `#filePath` (the directory is excluded from the target in `Package.swift`,
/// like `CumulusTemplatesTests`' goldens).
enum SanitizerFixtures {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // Sanitizer
        .appendingPathComponent("Fixtures")

    static func url(_ relativePath: String) -> URL {
        root.appendingPathComponent(relativePath)
    }

    static func data(_ relativePath: String) throws -> Data {
        try Data(contentsOf: url(relativePath))
    }

    static func text(_ relativePath: String) throws -> String {
        String(decoding: try data(relativePath), as: UTF8.self)
    }
}
