import CumulusData
import CumulusTestSubprocess
import CumulusTesting
import Foundation
import Testing

@testable import cumulus_cli

/// Helpers the `cumulus g` suites share: temp apps, snapshots, child
/// processes, the generated app's database and the golden files.
enum GeneratorTestSupport {
    /// The repo root, used as a generated app's `--path` dependency.
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // GeneratorTestSupport.swift -> CumulusCLITests
        .deletingLastPathComponent()  // CumulusCLITests -> Tests
        .deletingLastPathComponent()  // Tests -> repo root

    /// `Tests/CumulusCLITests/Goldens`, read from the source tree so update
    /// mode can write back.
    static let goldensRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Goldens")

    /// Every file's bytes under the app's `app/` and `Tests/`, by path.
    static func snapshot(_ app: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        for directory in ["app", "Tests"] {
            let root = app.appendingPathComponent(directory)
            let enumerator = try #require(
                FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            for case let url as URL in enumerator where !url.hasDirectoryPath {
                files[url.path] = try Data(contentsOf: url)
            }
        }
        return files
    }

    /// The test server's URL with its database replaced by `name`, so a
    /// generated app's tests never delete from a shared database.
    static func generatedDatabaseURL(named name: String) throws -> String {
        var components = try #require(
            URLComponents(string: TestDatabase.url),
            "CUMULUS_TEST_MONGO_URL is not a single-host URL; cannot derive the generated app's database")
        components.path = "/\(name)"
        return try #require(components.string)
    }

    /// Drops the database at `url` through the framework's own connect.
    static func dropDatabase(_ url: String) async {
        guard let database = try? await TestDatabase.connect(to: url) else { return }
        try? await database.mongo.drop()
        await database.close()
    }

    /// Runs `arguments` via `/usr/bin/env`, inheriting the environment plus
    /// `environment`, and captures combined stdout and stderr. Suspends,
    /// rather than blocks, until the child exits (#379).
    static func run(
        _ arguments: [String], in directory: URL? = nil, environment: [String: String] = [:]
    ) async throws -> (status: Int32, output: String) {
        let merged =
            environment.isEmpty ? nil : ProcessInfo.processInfo.environment.merging(environment) { $1 }
        return try await TestSubprocess.run(arguments, in: directory, environment: merged)
    }

    /// A fresh `cumulus new` app named `hello` under `directory`.
    static func makeApp(in directory: URL, dependency: CumulusDependency = .path("../cumulus")) throws -> URL
    {
        let app = directory.appendingPathComponent("hello")
        _ = try AppGenerator(destination: app, appName: "hello", cumulusDependency: dependency).generate()
        return app
    }

    /// Runs `body` with a fresh `cumulus new` app.
    static func withApp(_ body: (URL) throws -> Void) throws {
        try withTemporaryDirectory { directory in try body(try makeApp(in: directory)) }
    }

    /// Runs `body` with a fresh, empty temporary directory, removed after.
    static func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-generate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    /// Runs `body` with a fresh `cumulus new` app, for a body that awaits.
    static func withApp(_ body: (URL) async throws -> Void) async throws {
        try await withTemporaryDirectory { directory in try await body(try makeApp(in: directory)) }
    }

    /// Runs `body` with a fresh, empty temporary directory, removed after,
    /// for a body that awaits.
    static func withTemporaryDirectory(_ body: (URL) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-generate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(directory)
    }

    /// Parses `arguments` as the CLI does and runs the command.
    static func runCommand(_ arguments: [String]) throws {
        var command = try CumulusCLI.parseAsRoot(arguments)
        try command.run()
    }

    /// The generated app's `Package.swift`, with or without the
    /// CumulusTesting line apps made before #211 lack.
    static func manifest(withTesting: Bool) throws -> String {
        let text = try String(
            contentsOf: AppGenerator.templateRoot().appendingPathComponent("Package.swift"), encoding: .utf8)
        let line = #".product(name: "CumulusTesting", package: "cumulus"),"#
        try #require(text.contains(line))
        return withTesting ? text : text.replacingOccurrences(of: line, with: "")
    }

    /// The `cumulus new` template's `configure.swift`.
    static func configureSource() throws -> String {
        try String(
            contentsOf: AppGenerator.templateRoot().appendingPathComponent("app/config/configure.swift"),
            encoding: .utf8)
    }

    // MARK: Goldens

    /// Compares `files` and `stdout` with `Goldens/<set>/`: every planned
    /// file at its app-relative path, plus `stdout.txt`. A planned file with
    /// no golden and a golden with no planned file both fail, and a
    /// difference reports its first differing line. With
    /// `CUMULUS_UPDATE_GOLDENS=1` the set is rewritten instead (`bin/check`
    /// refuses that variable, so the gate never blesses).
    static func expectGolden(
        _ set: String, files: [GeneratedFile], stdout: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let root = goldensRoot.appendingPathComponent(set)
        var expected = files
        expected.append(GeneratedFile(path: "stdout.txt", text: stdout))
        let fileManager = FileManager.default
        if ProcessInfo.processInfo.environment["CUMULUS_UPDATE_GOLDENS"] == "1" {
            try? fileManager.removeItem(at: root)
            for file in expected {
                let url = root.appendingPathComponent(file.path)
                try fileManager.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.contents.write(to: url)
            }
            return
        }
        let onDisk = try goldenPaths(in: root)
        let planned = Set(expected.map(\.path))
        for missing in planned.subtracting(onDisk).sorted() {
            Issue.record("\(set): no golden for \(missing)", sourceLocation: sourceLocation)
        }
        for extra in onDisk.subtracting(planned).sorted() {
            Issue.record("\(set): golden \(extra) is not planned", sourceLocation: sourceLocation)
        }
        for file in expected where onDisk.contains(file.path) {
            let golden = try Data(contentsOf: root.appendingPathComponent(file.path))
            guard golden != file.contents else { continue }
            Issue.record(
                "\(set)/\(file.path) differs: \(firstDifference(golden, file.contents))",
                sourceLocation: sourceLocation)
        }
    }

    /// Every file under `root`, relative to it.
    private static func goldenPaths(in root: URL) throws -> Set<String> {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        else { return [] }
        var paths: Set<String> = []
        for case let url as URL in enumerator where !url.hasDirectoryPath {
            if let relative = AppGenerator.relativePath(of: url, under: root) { paths.insert(relative) }
        }
        return paths
    }

    /// The first line where `golden` and `actual` differ, both shown.
    private static func firstDifference(_ golden: Data, _ actual: Data) -> String {
        let goldenLines = String(decoding: golden, as: UTF8.self).components(separatedBy: "\n")
        let actualLines = String(decoding: actual, as: UTF8.self).components(separatedBy: "\n")
        for index in 0..<max(goldenLines.count, actualLines.count) {
            let expected = index < goldenLines.count ? goldenLines[index] : "<end of file>"
            let got = index < actualLines.count ? actualLines[index] : "<end of file>"
            if expected != got {
                return "line \(index + 1)\n  golden: \(expected)\n  actual: \(got)"
            }
        }
        return "same lines, different bytes"
    }
}

/// Runs `body` on a dedicated thread and suspends until it returns (#379):
/// for tests whose subject is production code that blocks by design
/// (`runToCompletion`, `ChildProcess.stop`, `DevRunner.loop`), so the wait
/// holds that thread and not a cooperative-pool one. A `Thread`, not
/// `DispatchQueue.global()`: on Linux Swift's default executor is built on
/// libdispatch's global queues, so a global-queue thread is not provably
/// outside the pool. Keep every `#expect` and `#require` out of `body`: on
/// Swift 6.2 an expectation that fails on a detached thread is not
/// attributed to the test. Return values and assert in the test.
func onBlockingThread<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        Thread.detachNewThread {
            continuation.resume(with: Result { try body() })
        }
    }
}
