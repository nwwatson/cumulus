import CumulusTesting
import Foundation
import Testing

@testable import cumulus_cli

/// The generator-builds-output tests for `cumulus g job`, `g mailer` and
/// `g migration` (ADR 0033 decision 1): generate into a fresh `cumulus new` app, apply the
/// printed registration step, lint with the app's own configuration, build,
/// and run the generated tests. Both tests share one app, since a second cold
/// build would cost minutes for nothing; the build is gated like the
/// scaffold's (`CUMULUS_GENERATOR_BUILD=1`).
@Suite("generated job and mailer build")
struct GeneratedJobAndMailerBuildTests {
    /// What the one nested app's commands printed, by step.
    struct Outcome: Sendable {
        var lint: (status: Int32, output: String)
        var build: (status: Int32, output: String)
        var mailerTests: (status: Int32, output: String)
        /// `App db …` in turn, in a new database; empty when none was reachable.
        var migrations: [(status: Int32, output: String)] = []
        /// `nil` when no database was reachable.
        var appTests: (status: Int32, output: String)?
    }

    /// The nested app, built once for both tests.
    static let shared = Task { try await buildApp() }

    private static let gated = ProcessInfo.processInfo.environment["CUMULUS_GENERATOR_BUILD"] == "1"

    @Test(
        "generated mailers build, lint, and their tests pass",
        .enabled(if: gated, "set CUMULUS_GENERATOR_BUILD=1 to run the nested build (≈4 min)"),
        .timeLimit(.minutes(30))
    )
    func generatedMailerBuilds() async throws {
        let outcome = try await Self.shared.value
        #expect(outcome.lint.status == 0, "swift format lint failed:\n\(outcome.lint.output)")
        #expect(outcome.build.status == 0, "swift build failed:\n\(outcome.build.output)")
        #expect(outcome.mailerTests.status == 0, "swift test failed:\n\(outcome.mailerTests.output)")
        for suite in ["SubscriberMailer", "DigestMailer"] {
            #expect(outcome.mailerTests.output.contains("Suite \"\(suite)\" passed"), "\(suite) did not pass")
        }
    }

    @Test(
        "generated jobs build, lint, and their tests pass once registered",
        .enabled(if: gated, "set CUMULUS_GENERATOR_BUILD=1 to run the nested build (≈4 min)"),
        .timeLimit(.minutes(30))
    )
    func generatedJobBuilds() async throws {
        let outcome = try await Self.shared.value
        #expect(outcome.lint.status == 0, "swift format lint failed:\n\(outcome.lint.output)")
        #expect(outcome.build.status == 0, "swift build failed:\n\(outcome.build.output)")
        guard let appTests = outcome.appTests else { return }
        #expect(appTests.status == 0, "swift test failed:\n\(appTests.output)")
        for suite in ["SendNewsletterJob", "CleanupJob", "App"] {
            #expect(appTests.output.contains("Suite \"\(suite)\" passed"), "\(suite) did not pass")
        }
    }

    @Test(
        "a generated migration builds, and db prepare runs it once",
        .enabled(if: gated, "set CUMULUS_GENERATOR_BUILD=1 to run the nested build (≈4 min)"),
        .timeLimit(.minutes(30))
    )
    func generatedMigrationRuns() async throws {
        let outcome = try await Self.shared.value
        #expect(outcome.build.status == 0, "swift build failed:\n\(outcome.build.output)")
        guard !outcome.migrations.isEmpty else { return }
        // --check, db prepare, --check.
        #expect(outcome.migrations.map(\.status) == [1, 0, 0], "\(outcome.migrations)")
        #expect(outcome.migrations[0].output.contains("would migrate AddSlugs"))
        #expect(outcome.migrations[1].output.contains("ran 1 migration"))
        #expect(outcome.migrations[2].output.contains("nothing to do"))
    }

    /// Generates, registers, lints, builds and tests once.
    private static func buildApp() async throws -> Outcome {
        let databaseReachable = await TestDatabase.isReachable()
        let generatedDatabase = try GeneratorTestSupport.generatedDatabaseURL(named: "cumulus_generated_303")
        defer { if databaseReachable { Task { await GeneratorTestSupport.dropDatabase(generatedDatabase) } } }
        var outcome: Outcome?
        try await GeneratorTestSupport.withTemporaryDirectory { directory in
            let app = directory.appendingPathComponent("hello")
            let dependency = CumulusDependency.path(
                AppGenerator.relativePath(from: app, to: GeneratorTestSupport.repoRoot))
            _ = try AppGenerator(destination: app, appName: "hello", cumulusDependency: dependency)
                .generate()

            let commands = [
                [
                    "g", "job", "SendNewsletter", "newsletter:references", "subject", "body:text",
                    "count:int",
                    "ratio:double", "urgent:bool", "send_at:datetime?", "flag:bool?", "id",
                ],
                ["g", "job", "Cleanup"],
                ["g", "mailer", "Subscriber", "confirmation", "magicLink"],
                ["g", "mailer", "Digest", "weekly"],
                ["g", "migration", "AddSlugs"],
            ]
            for arguments in commands {
                try GeneratorTestSupport.runCommand(arguments + ["--directory", app.path])
            }
            try applyPrintedStep(
                to: app, jobs: ["SendNewsletterJob", "CleanupJob"], migration: "AddSlugs")

            let lint = try await GeneratorTestSupport.run(
                [
                    "swift", "format", "lint", "--strict", "--configuration",
                    app.appendingPathComponent(".swift-format").path, "--recursive", "app", "Tests",
                ], in: app)
            let build = try await GeneratorTestSupport.run(
                ["swift", "build", "--build-tests", "--package-path", app.path])
            var mailerTests = (status: Int32(1), output: "the build failed")
            var appTests: (status: Int32, output: String)?
            var migrations: [(status: Int32, output: String)] = []
            if build.status == 0 {
                mailerTests = try await GeneratorTestSupport.run(
                    [
                        "swift", "test", "--skip-build", "--package-path", app.path, "--filter",
                        "SubscriberMailerTests|DigestMailerTests",
                    ])
                if databaseReachable {
                    appTests = try await GeneratorTestSupport.run(
                        ["swift", "test", "--skip-build", "--package-path", app.path],
                        environment: ["CUMULUS_TEST_MONGO_URL": generatedDatabase])
                    let bin = try await GeneratorTestSupport.run(
                        ["swift", "build", "--show-bin-path", "--package-path", app.path])
                    let path = bin.output.split(separator: "\n").last.map(String.init) ?? ""
                    let database = try GeneratorTestSupport.generatedDatabaseURL(
                        named: "cumulus_generated_703")
                    await GeneratorTestSupport.dropDatabase(database)
                    for command in [["migrate", "--check"], ["prepare"], ["migrate", "--check"]] {
                        migrations.append(
                            try await GeneratorTestSupport.run(
                                [path.trimmingCharacters(in: .whitespaces) + "/App", "db"] + command,
                                in: app, environment: ["MONGO_URL": database]))
                    }
                    await GeneratorTestSupport.dropDatabase(database)
                }
            }
            outcome = Outcome(
                lint: strip(lint), build: strip(build), mailerTests: strip(mailerTests),
                migrations: migrations.map(strip),
                appTests: appTests.map(strip))
        }
        return try #require(outcome)
    }

    /// Applies the printed step from the command's own strings: the import
    /// before `import Vapor` (so the generated app's import order lints) and
    /// the jobs line before the routes.
    private static func applyPrintedStep(to app: URL, jobs: [String], migration: String) throws {
        let url = app.appendingPathComponent("app/config/configure.swift")
        var source = try String(contentsOf: url, encoding: .utf8)
        let anchor = "    try app.cumulus.routes(Routes.self)\n"
        let vapor = "import Vapor\n"
        try #require(source.contains(anchor))
        try #require(source.contains(vapor))
        // The same line the printed step shows, for every job.
        let line = GenerateJob.jobsLine(jobs[0]).replacingOccurrences(
            of: "[\(jobs[0]).self]", with: "[" + jobs.map { "\($0).self" }.joined(separator: ", ") + "]")
        source = source.replacingOccurrences(of: vapor, with: "import CumulusQueue\n" + vapor)
        source = source.replacingOccurrences(
            of: anchor, with: "    \(line)\n    \(GenerateMigration.migrationsLine(migration))\n\n" + anchor)
        try source.write(to: url, atomically: true, encoding: .utf8)
    }

    /// `output` without the ANSI colour codes macOS adds through a pipe.
    private static func strip(_ result: (status: Int32, output: String)) -> (status: Int32, output: String) {
        (
            result.status,
            result.output.replacingOccurrences(
                of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
        )
    }
}
