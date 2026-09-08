import Foundation
import Testing

/// Locations the harness reads fixtures from.
///
/// Resolved from `#filePath` rather than `Bundle.module` on purpose: update
/// mode rewrites expectations *in the source tree*, which a copied resource
/// bundle cannot do.
enum GoldenCorpus {
    /// `Tests/CumulusTemplatesTests`.
    static let root =
        URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // GoldenHarness
        .deletingLastPathComponent()  // CumulusTemplatesTests

    /// The real corpus — every directory here is a compiler contract.
    static let goldens = root.appendingPathComponent("Goldens", isDirectory: true)

    /// Fixtures that exist to test the harness itself, including deliberately
    /// wrong ones. Kept out of `Goldens/` so the corpus stays all-passing.
    static let harnessFixtures = root.appendingPathComponent(
        "GoldenHarnessFixtures",
        isDirectory: true
    )
}

/// One golden case: a directory holding `input.html` and the expectation files
/// for whichever compiler stages are checked in.
struct GoldenFixture: Sendable, CustomTestStringConvertible {
    let name: String
    let directory: URL

    var testDescription: String { name }

    var inputURL: URL { directory.appendingPathComponent("input.html") }

    func url(for stage: GoldenStage) -> URL {
        directory.appendingPathComponent(stage.filename)
    }

    var diagnosticsURL: URL {
        directory.appendingPathComponent(GoldenStage.diagnosticsFilename)
    }

    /// A `PENDING` file marks a fixture whose input is agreed but whose
    /// compiler stage does not exist yet — ADR 0004 pins slot syntax this way
    /// so #6 and #7 cannot drift from it. Its contents name the blocking
    /// issue, and the harness requires such a fixture to hold no expectations.
    var pendingURL: URL { directory.appendingPathComponent("PENDING") }

    var pendingReason: String? {
        guard let contents = try? String(contentsOf: pendingURL, encoding: .utf8) else {
            return nil
        }
        let reason = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        return reason.isEmpty ? "no reason given" : reason
    }

    func source() throws -> String {
        try String(contentsOf: inputURL, encoding: .utf8)
    }

    /// Fixture directories directly under `directory`, sorted by name so test
    /// ordering and failure output are stable.
    static func discover(in directory: URL) -> [GoldenFixture] {
        let contents =
            (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []

        return
            contents
            .filter { url in
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
                return values?.isDirectory == true
            }
            .map { GoldenFixture(name: $0.lastPathComponent, directory: $0) }
            .sorted { $0.name < $1.name }
    }

    /// The corpus every compiler change is measured against.
    static let all = discover(in: GoldenCorpus.goldens)
}
