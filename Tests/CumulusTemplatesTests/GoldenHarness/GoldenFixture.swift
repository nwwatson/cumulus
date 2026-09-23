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

/// One golden case: a template in a fixture directory and the expectation
/// files for whichever compiler stages are checked in.
///
/// A directory's `input.html` is its primary fixture, named after the
/// directory. Any other `.html` beside it is a *companion* template the
/// primary needs — `GoldenHarnessFixtures/companion/part.html` — and is a
/// fixture of its own, named `<directory>/<stem>`, whose expectations carry
/// its stem as a prefix (`part.expected.swift`). An `.html` one directory
/// further down is a companion too — `layout-basic/layouts/public.html`,
/// named `layout-basic/layouts/public`, with its expectations beside it
/// (`layouts/public.expected.swift`) — compiled by its fixture-relative view
/// path, so `layouts/` derives `Layouts.Public` as it does in an app (and
/// `components/` derives the bare `Card`, `Panel`, `Badge`). Primary and
/// companions share the directory's `PENDING` marker.
struct GoldenFixture: Sendable, CustomTestStringConvertible {
    let name: String
    let directory: URL
    /// The template file this fixture compiles, relative to `directory`.
    let inputFileName: String
    /// Prepended to every expectation's file name: empty for the primary,
    /// `"<stem>."` for a companion, `"<dir>/<stem>."` for one in a
    /// subdirectory.
    let expectationPrefix: String

    init(
        name: String,
        directory: URL,
        inputFileName: String = "input.html",
        expectationPrefix: String = ""
    ) {
        self.name = name
        self.directory = directory
        self.inputFileName = inputFileName
        self.expectationPrefix = expectationPrefix
    }

    var testDescription: String { name }

    /// The view path the template is compiled under, which names its type:
    /// `"<dir>/<stem>.html"` for a companion in a subdirectory
    /// (`layouts/public.html` → `Layouts.Public`), `"<name>.html"` otherwise
    /// (`companion/part.html` → `CompanionPart`).
    var viewPath: String {
        inputFileName.contains("/") ? inputFileName : "\(name).html"
    }

    var inputURL: URL { directory.appendingPathComponent(inputFileName) }

    func url(for stage: GoldenStage) -> URL {
        directory.appendingPathComponent(expectationPrefix + stage.filename)
    }

    var diagnosticsURL: URL {
        directory.appendingPathComponent(expectationPrefix + GoldenStage.diagnosticsFilename)
    }

    /// Every expectation file name this fixture could pin, in stage order.
    var expectationFileNames: [String] {
        (GoldenStage.allCases.map(\.filename) + [GoldenStage.diagnosticsFilename])
            .map { expectationPrefix + $0 }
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

    /// One fixture per template under `directory`: each subdirectory's
    /// primary, then its companions, sorted by name so test ordering and
    /// failure output are stable.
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
            .flatMap { fixtures(in: $0) }
            .sorted { $0.name < $1.name }
    }

    private static func fixtures(in directory: URL) -> [GoldenFixture] {
        let name = directory.lastPathComponent
        let entries = contents(of: directory)
        let companions =
            entries
            .filter { $0.pathExtension == "html" && $0.lastPathComponent != "input.html" }
            .map { url in
                let stem = url.deletingPathExtension().lastPathComponent
                return GoldenFixture(
                    name: "\(name)/\(stem)",
                    directory: directory,
                    inputFileName: url.lastPathComponent,
                    expectationPrefix: "\(stem)."
                )
            }
        let nestedCompanions =
            entries
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .flatMap { subdirectory in
                let dir = subdirectory.lastPathComponent
                return contents(of: subdirectory)
                    .filter { $0.pathExtension == "html" }
                    .map { url in
                        let stem = url.deletingPathExtension().lastPathComponent
                        return GoldenFixture(
                            name: "\(name)/\(dir)/\(stem)",
                            directory: directory,
                            inputFileName: "\(dir)/\(stem).html",
                            expectationPrefix: "\(dir)/\(stem)."
                        )
                    }
            }
        return [GoldenFixture(name: name, directory: directory)] + companions + nestedCompanions
    }

    private static func contents(of directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
    }

    /// The corpus every compiler change is measured against.
    static let all = discover(in: GoldenCorpus.goldens)
}
