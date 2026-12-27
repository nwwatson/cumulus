import CumulusTestSubprocess
import Foundation
import Testing

/// The docs-only fast path of `bin/check` (#565). Each case copies the real
/// script into a throwaway git repository with a stub `swift` first on
/// `PATH`, so nothing is built and "nothing was built" is observable: no
/// `swiftlog` file means `swift` was never called.
@Suite struct GateScriptTests {
    /// The four commands the full gate runs, in order. Pins that the full
    /// gate is unchanged.
    static let fullGateCalls =
        [
            "format lint --strict --recursive Sources Tests Plugins",
            "build --build-tests",
            "test --skip-build",
            "test --skip-build --filter QueueSoakTests",
        ] + guidesCalls

    static let guidesCalls = [
        "build --package-path guides --product guides",
        "run --package-path guides --skip-build guides extract",
        "format lint --strict --recursive guides/Package.swift guides/Sources guides/Tests",
        "build --package-path guides --build-tests",
        "build --package-path guides --show-bin-path",
        // Ends in the path the call above printed: nothing, from a stub.
        "run --package-path guides --skip-build guides failing ",
        "test --package-path guides --skip-build",
        "run --package-path guides --skip-build guides build",
    ]

    /// A throwaway repository holding a copy of `bin/check`.
    struct Fixture {
        let root: URL
        let repo: URL
        let stub: URL
        var environment: [String: String]

        var swiftLog: URL { repo.appendingPathComponent("swiftlog") }

        static func make() async throws -> Fixture {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("cumulus-gate-\(UUID().uuidString)", isDirectory: true)
            let repo = root.appendingPathComponent("repo", isDirectory: true)
            let stub = root.appendingPathComponent("stub", isDirectory: true)
            let fileManager = FileManager.default
            try fileManager.createDirectory(
                at: repo.appendingPathComponent("bin"), withIntermediateDirectories: true)
            try fileManager.createDirectory(at: stub, withIntermediateDirectories: true)

            for script in ["bin/check", "bin/guides"] {
                try fileManager.copyItem(
                    at: repoRoot.appendingPathComponent(script), to: repo.appendingPathComponent(script))
            }
            let swiftStub = stub.appendingPathComponent("swift")
            try await TestScript.write("#!/bin/sh\necho \"$@\" >> swiftlog\nexit 0\n", to: swiftStub)

            var environment = ProcessInfo.processInfo.environment
            for key in [
                "CUMULUS_FULL_GATE", "CUMULUS_UPDATE_GOLDENS", "CUMULUS_SKIP_SOAK", "GIT_DIR",
                "GIT_WORK_TREE",
                "GIT_INDEX_FILE",
            ] {
                environment[key] = nil
            }
            // Existing cases run with the Mongo requirement off, so they pass on a
            // machine without Mongo; the #614 cases turn it back on.
            environment["CUMULUS_TEST_REQUIRE_MONGO"] = "0"
            environment["CUMULUS_TEST_MONGO_URL"] = nil
            environment["PATH"] = stub.path + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
            environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
            environment["GIT_CONFIG_NOSYSTEM"] = "1"
            let fixture = Fixture(root: root, repo: repo, stub: stub, environment: environment)

            try fixture.write("docs/a.md", "a\n")
            try fixture.write("Sources/a.swift", "let a = 1\n")
            try fixture.write("README.md", "readme\n")
            try fixture.write(".gitignore", "swiftlog\n.build/\n")
            try await fixture.git("init", "-q", "-b", "master")
            try await fixture.commitAll("seed")
            try await fixture.git("update-ref", "refs/remotes/origin/master", "HEAD")
            try await fixture.git("checkout", "-q", "-b", "work")
            return fixture
        }

        /// Makes the gate require Mongo (the script default) and point it at `url`.
        mutating func requireMongo(at url: String) {
            environment["CUMULUS_TEST_REQUIRE_MONGO"] = nil
            environment["CUMULUS_TEST_MONGO_URL"] = url
        }

        func write(_ path: String, _ text: String) throws {
            let url = repo.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }

        @discardableResult
        func git(_ arguments: String...) async throws -> String {
            let result = try await TestSubprocess.run(
                ["git"] + arguments, in: repo, environment: environment)
            try #require(result.status == 0, "git \(arguments) failed: \(result.output)")
            return result.output
        }

        func commitAll(_ message: String) async throws {
            try await git("add", "-A")
            try await git(
                "-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false",
                "commit", "-q", "-m", message)
        }

        func check(_ extra: [String: String] = [:], path: [URL] = []) async throws -> (
            status: Int32, output: String
        ) {
            var env = environment.merging(extra) { $1 }
            if !path.isEmpty {
                env["PATH"] = path.map(\.path).joined(separator: ":") + ":" + env["PATH"]!
            }
            return try await TestSubprocess.run(
                ["bash", repo.appendingPathComponent("bin/check").path], in: repo, environment: env)
        }

        func swiftCalls() throws -> [String]? {
            guard FileManager.default.fileExists(atPath: swiftLog.path) else { return nil }
            return try String(contentsOf: swiftLog, encoding: .utf8)
                .split(separator: "\n").map(String.init)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Setups after which the gate must take the fast path, with the paths it
    /// must list.
    enum FastCase: String, CaseIterable, Sendable {
        case committedDocs, unstagedDocs, untrackedDocsClaudeAndReadme, stagedDeletion, ignoredFilePresent
        case branchBehindMaster

        var listed: [String] {
            switch self {
            case .untrackedDocsClaudeAndReadme: ["docs/new.md", ".claude/x.json", "README.md"]
            case .stagedDeletion: ["docs/a.md"]
            default: ["docs/a.md"]
            }
        }

        func setUp(_ fixture: Fixture) async throws {
            switch self {
            case .committedDocs:
                try fixture.write("docs/a.md", "b\n")
                try await fixture.commitAll("docs")
            case .unstagedDocs:
                try fixture.write("docs/a.md", "b\n")
            case .untrackedDocsClaudeAndReadme:
                try fixture.write("docs/new.md", "n\n")
                try fixture.write(".claude/x.json", "{}\n")
                try fixture.write("README.md", "changed\n")
            case .stagedDeletion:
                try await fixture.git("rm", "-q", "docs/a.md")
            case .ignoredFilePresent:
                try fixture.write("docs/a.md", "b\n")
                try fixture.write(".build/x.o", "o\n")
            case .branchBehindMaster:
                try fixture.write("docs/a.md", "b\n")
                try await fixture.commitAll("docs on work")
                try await fixture.git("checkout", "-q", "master")
                try fixture.write("Sources/a.swift", "let a = 2\n")
                try await fixture.commitAll("swift on master")
                try await fixture.git("update-ref", "refs/remotes/origin/master", "HEAD")
                try await fixture.git("checkout", "-q", "work")
            }
        }
    }

    @Test(arguments: FastCase.allCases)
    func docsOnlyDiffTakesTheFastPath(_ scenario: FastCase) async throws {
        let fixture = try await Fixture.make()
        defer { fixture.remove() }
        try await scenario.setUp(fixture)

        let result = try await fixture.check()

        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("== docs-only fast path (#565) =="))
        for path in scenario.listed {
            #expect(result.output.contains("\n  \(path)\n"), "\(path) not listed in\n\(result.output)")
        }
        #expect(!result.output.contains(".build/x.o"))
        #expect(
            result.output.hasSuffix("Gate passed (docs-only fast path; nothing was built or tested).\n"))
        #expect(!result.output.contains("== full gate"))
        #expect(try fixture.swiftCalls() == nil)
    }

    @Test func aGuidesDiffRunsOnlyTheGuidesStep() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.remove() }
        try fixture.write("docs/a.md", "b\n")
        try fixture.write("guides/source/a.md", "# A\n")

        let result = try await fixture.check()

        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("== guides-only fast path (#560) =="))
        #expect(result.output.contains("\n  docs/a.md\n  guides/source/a.md\n"))
        #expect(
            result.output.hasSuffix(
                "Gate passed (guides-only fast path; the framework was not tested).\n"))
        #expect(try fixture.swiftCalls() == Self.guidesCalls)
    }

    @Test func aFailingGuidesStepFailsTheFastPath() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.remove() }
        try fixture.write("guides/source/a.md", "# A\n")
        try await TestScript.write("#!/bin/sh\nexit 3\n", to: fixture.stub.appendingPathComponent("swift"))

        let result = try await fixture.check()

        #expect(result.status == 3, "\(result.output)")
        #expect(!result.output.contains("Gate passed"))
    }

    /// Setups after which the gate must run in full, with the reason it must
    /// print.
    enum FullCase: String, CaseIterable, Sendable {
        case committedDocsPlusUntrackedSwift, stagedSwiftRevertedInWorkingTree, unknownPath
        case markdownOutsideAllowlist, renameOutOfSources, docsCli, nonASCIIDocsName
        case noChange, noOriginMaster, diffCannotBeComputed, escapeHatch, guidesPlusSwift

        var reason: String {
            switch self {
            case .committedDocsPlusUntrackedSwift: "Sources/new.swift is not a docs-only path"
            case .stagedSwiftRevertedInWorkingTree: "Sources/a.swift is not a docs-only path"
            case .unknownPath: "Other.txt is not a docs-only path"
            case .markdownOutsideAllowlist: "Sources/T/README.md is not a docs-only path"
            case .renameOutOfSources: "Sources/a.swift is not a docs-only path"
            case .docsCli: "docs/cli/x.md is read by the test suite"
            case .nonASCIIDocsName: "is not a docs-only path"
            case .noChange: "no changed paths against origin/master"
            case .noOriginMaster: "no merge base with origin/master"
            case .diffCannotBeComputed: "the changed paths could not be computed"
            case .escapeHatch: "CUMULUS_FULL_GATE is set"
            case .guidesPlusSwift: "Sources/a.swift is not a docs-only path"
            }
        }

        func setUp(_ fixture: Fixture) async throws {
            switch self {
            case .committedDocsPlusUntrackedSwift:
                try fixture.write("docs/a.md", "b\n")
                try await fixture.commitAll("docs")
                try fixture.write("Sources/new.swift", "let n = 1\n")
            case .stagedSwiftRevertedInWorkingTree:
                try fixture.write("Sources/a.swift", "let a = 2\n")
                try await fixture.git("add", "Sources/a.swift")
                try fixture.write("Sources/a.swift", "let a = 1\n")
            case .unknownPath:
                try fixture.write("Other.txt", "o\n")
            case .markdownOutsideAllowlist:
                try fixture.write("Sources/T/README.md", "t\n")
            case .renameOutOfSources:
                try await fixture.git("mv", "Sources/a.swift", "docs/a.swift.md")
                try await fixture.commitAll("move")
            case .docsCli:
                try fixture.write("docs/cli/x.md", "x\n")
            case .nonASCIIDocsName:
                try fixture.write("docs/\u{e9}.md", "e\n")
            case .guidesPlusSwift:
                try fixture.write("guides/source/a.md", "# A\n")
                try fixture.write("Sources/a.swift", "let a = 2\n")
            case .noChange:
                break
            case .noOriginMaster:
                try fixture.write("docs/a.md", "b\n")
                try await fixture.git("update-ref", "-d", "refs/remotes/origin/master")
            case .diffCannotBeComputed, .escapeHatch:
                try fixture.write("docs/a.md", "b\n")
            }
        }
    }

    @Test(arguments: FullCase.allCases)
    func everythingElseRunsTheFullGate(_ scenario: FullCase) async throws {
        let fixture = try await Fixture.make()
        defer { fixture.remove() }
        try await scenario.setUp(fixture)

        var extra: [String: String] = [:]
        var path: [URL] = []
        if scenario == .escapeHatch { extra["CUMULUS_FULL_GATE"] = "1" }
        if scenario == .diffCannotBeComputed {
            let located = try await TestSubprocess.run(
                ["sh", "-c", "command -v git"], environment: fixture.environment)
            let realGit = located.output.trimmingCharacters(in: .whitespacesAndNewlines)
            let gitStub = fixture.root.appendingPathComponent("gitstub", isDirectory: true)
            try FileManager.default.createDirectory(at: gitStub, withIntermediateDirectories: true)
            let script = gitStub.appendingPathComponent("git")
            let text = """
                #!/bin/sh
                for argument in "$@"; do
                  if [ "$argument" = ls-files ]; then exit 128; fi
                done
                exec \(realGit) "$@"
                """.appending("\n")
            try await TestScript.write(text, to: script)
            path = [gitStub]
        }

        let result = try await fixture.check(extra, path: path)

        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("== full gate: "), "\(result.output)")
        #expect(result.output.contains(scenario.reason), "\(result.output)")
        #expect(!result.output.contains("docs-only fast path"))
        #expect(try fixture.swiftCalls() == Self.fullGateCalls)
    }

    @Test func theGoldenGuardStillRunsFirst() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.remove() }
        try fixture.write("docs/a.md", "b\n")

        let result = try await fixture.check(["CUMULUS_UPDATE_GOLDENS": "1"])

        #expect(result.status == 1)
        #expect(result.output.contains("the gate checks goldens, it never blesses them"))
        #expect(!result.output.contains("docs-only fast path"))
        #expect(try fixture.swiftCalls() == nil)
    }

    /// The carve-out in `bin/check` is the one place the fast path can fail
    /// open: a test that reads a file under `docs/` or `.claude/` makes edits
    /// there test-relevant. Today only `docs/cli/` is read. Limit: this sees
    /// only literals that start with the directory name; a path assembled
    /// from components gets past it, which the CLAUDE.md rule covers by
    /// convention.
    @Test func noTestReadsDocsOutsideTheCarveOut() throws {
        let tests = Self.repoRoot.appendingPathComponent("Tests")
        let enumerator = try #require(
            FileManager.default.enumerator(at: tests, includingPropertiesForKeys: nil))
        for case let url as URL in enumerator
        where url.pathExtension == "swift" && url.lastPathComponent != "GateScriptTests.swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            #expect(!text.contains("\".claude/"), "\(url.lastPathComponent) reads .claude/")
            #expect(!text.contains("\"guides/"), "\(url.lastPathComponent) reads guides/")
            for piece in text.components(separatedBy: "\"docs/").dropFirst() {
                #expect(
                    piece.hasPrefix("cli/"),
                    "\(url.lastPathComponent) reads docs/\(piece.prefix(20)); add it to bin/check's carve-out"
                )
            }
        }
    }

    static let refusingURL = "mongodb://127.0.0.1:1/cumulus_test"
    /// No single host:port, so the early probe is skipped and needs no listener.
    static let unprobedURL = "mongodb+srv://gate.invalid/cumulus_test"

    /// Where the skip-printing stub says Mongo was unreachable.
    enum SkipCase: String, CaseIterable, Sendable {
        case mainTestStep, soakStepOnly, proseSwiftSpelling

        var expectedCalls: [String] {
            switch self {
            case .mainTestStep: Array(GateScriptTests.fullGateCalls.prefix(3))
            case .soakStepOnly, .proseSwiftSpelling: Array(GateScriptTests.fullGateCalls.prefix(4))
            }
        }

        var line: String {
            switch self {
            case .proseSwiftSpelling: "MongoDB unreachable (CUMULUS_TEST_MONGO_URL)"
            default: "MongoDB unreachable at CUMULUS_TEST_MONGO_URL"
            }
        }

        /// The `swift` arguments after which the stub prints the skip line.
        var printsOn: String {
            switch self {
            case .mainTestStep: "test --skip-build"
            case .soakStepOnly, .proseSwiftSpelling: "test --skip-build --filter QueueSoakTests"
            }
        }
    }

    /// A `swift` that logs like the quiet stub and prints a skip line on one call.
    func skippingStub(_ scenario: SkipCase, in fixture: Fixture) async throws -> URL {
        let dir = fixture.root.appendingPathComponent("skipstub", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let text = """
            #!/bin/sh
            echo "$@" >> swiftlog
            if [ "$*" = "\(scenario.printsOn)" ]; then
              echo '\(scenario.line)'
            fi
            exit 0
            """.appending("\n")
        try await TestScript.write(text, to: dir.appendingPathComponent("swift"))
        return dir
    }

    /// A failing `swift test` that also skipped Mongo suites: the gate keeps
    /// the test run's own exit status and still names the URL (review of #624).
    @Test func aFailingTestRunStillNamesMongoWhenSuitesSkipped() async throws {
        var fixture = try await Fixture.make()
        defer { fixture.remove() }
        try fixture.write("Sources/a.swift", "let a = 2\n")
        fixture.requireMongo(at: Self.unprobedURL)
        let dir = fixture.root.appendingPathComponent("failstub", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let text = """
            #!/bin/sh
            echo "$@" >> swiftlog
            if [ "$*" = "test --skip-build" ]; then
              echo '\(SkipCase.mainTestStep.line)'
              exit 3
            fi
            exit 0
            """.appending("\n")
        try await TestScript.write(text, to: dir.appendingPathComponent("swift"))

        let result = try await fixture.check(path: [dir])

        #expect(result.status == 3, "\(result.output)")
        // The probe note also prints the URL; only the failure line says "unreachable at".
        #expect(result.output.contains("unreachable at \(Self.unprobedURL)"), "\(result.output)")
        #expect(try fixture.swiftCalls() == Array(Self.fullGateCalls.prefix(3)))
    }

    @Test func aRefusingMongoFailsBeforeAnythingIsBuilt() async throws {
        var fixture = try await Fixture.make()
        defer { fixture.remove() }
        try fixture.write("Sources/a.swift", "let a = 2\n")
        fixture.requireMongo(at: Self.refusingURL)

        let result = try await fixture.check()

        #expect(result.status == 1, "\(result.output)")
        #expect(result.output.contains(Self.refusingURL), "\(result.output)")
        #expect(!result.output.contains("== swift format lint =="))
        #expect(try fixture.swiftCalls() == nil)
    }

    @Test func credentialsInTheUrlAreNotPrinted() async throws {
        var fixture = try await Fixture.make()
        defer { fixture.remove() }
        try fixture.write("Sources/a.swift", "let a = 2\n")
        fixture.requireMongo(at: "mongodb://user:secret@127.0.0.1:1/cumulus_test")

        let result = try await fixture.check()

        #expect(result.status == 1, "\(result.output)")
        #expect(result.output.contains("mongodb://***@127.0.0.1:1/cumulus_test"), "\(result.output)")
        #expect(!result.output.contains("secret"))
    }

    @Test(arguments: SkipCase.allCases)
    func aMongoSkipInTheTestOutputFailsTheGate(_ scenario: SkipCase) async throws {
        var fixture = try await Fixture.make()
        defer { fixture.remove() }
        try fixture.write("Sources/a.swift", "let a = 2\n")
        fixture.requireMongo(at: Self.unprobedURL)
        let stub = try await skippingStub(scenario, in: fixture)

        let result = try await fixture.check(path: [stub])

        #expect(result.status == 1, "\(result.output)")
        #expect(result.output.contains(Self.unprobedURL), "\(result.output)")
        #expect(try fixture.swiftCalls() == scenario.expectedCalls)
    }

    @Test func aReachableRunIsUnchanged() async throws {
        var fixture = try await Fixture.make()
        defer { fixture.remove() }
        try fixture.write("Sources/a.swift", "let a = 2\n")
        fixture.requireMongo(at: Self.unprobedURL)

        let result = try await fixture.check()

        #expect(result.status == 0, "\(result.output)")
        #expect(try fixture.swiftCalls() == Self.fullGateCalls)
        #expect(result.output.hasSuffix("Gate passed.\n"), "\(result.output)")
    }

    @Test func withTheRequirementOffNothingIsChecked() async throws {
        var fixture = try await Fixture.make()
        defer { fixture.remove() }
        try fixture.write("Sources/a.swift", "let a = 2\n")
        fixture.requireMongo(at: Self.refusingURL)
        fixture.environment["CUMULUS_TEST_REQUIRE_MONGO"] = "0"
        let stub = try await skippingStub(.mainTestStep, in: fixture)

        let result = try await fixture.check(path: [stub])

        #expect(result.status == 0, "\(result.output)")
        #expect(try fixture.swiftCalls() == Self.fullGateCalls)
        #expect(result.output.contains("CUMULUS_TEST_REQUIRE_MONGO=0"), "\(result.output)")
    }

    @Test func theFastPathNeverProbes() async throws {
        var fixture = try await Fixture.make()
        defer { fixture.remove() }
        try fixture.write("docs/a.md", "b\n")
        fixture.requireMongo(at: Self.refusingURL)

        let result = try await fixture.check()

        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("docs-only fast path"))
        #expect(!result.output.contains("== MongoDB"))
        #expect(try fixture.swiftCalls() == nil)
    }

    @Test func theMongoGateBlockIsTheSameInBothScripts() throws {
        func block(_ script: String) throws -> String {
            let text = try String(
                contentsOf: Self.repoRoot.appendingPathComponent(script), encoding: .utf8)
            let lines = text.components(separatedBy: "\n")
            let start = try #require(lines.firstIndex { $0.hasPrefix("# >>> mongo gate") })
            let end = try #require(lines.firstIndex { $0.hasPrefix("# <<< mongo gate") })
            return lines[start...end].joined(separator: "\n")
        }
        let check = try block("bin/check")
        #expect(check.count > 100)
        #expect(check == (try block("bin/linux-check")))
    }

    // MARK: - bin/linux-check's in-container script, without Docker (A2)

    /// The text of `bin/linux-check`'s `RUN` heredoc: what `bash -c` runs in the container.
    static func linuxCheckScript() throws -> String {
        let text = try String(
            contentsOf: repoRoot.appendingPathComponent("bin/linux-check"), encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        let start = try #require(lines.firstIndex { $0 == "read -r -d '' RUN <<'EOF' || true" })
        let end = try #require(lines[(start + 1)...].firstIndex { $0 == "EOF" })
        return lines[(start + 1)..<end].joined(separator: "\n")
    }

    /// Thrown before anything runs when the script cannot be confined.
    struct Unconfinable: Error { let reason: String }

    /// Confines the script to `root`, or throws before anything can run.
    ///
    /// SAFETY: the script runs `rm -rf /work/cumulus/.build` and writes
    /// `/work/.linux-check-*` and `/tmp/linux-check-*`, and this suite also runs
    /// inside that container, where those paths are real. `/tmp/` goes first
    /// because `root` is under `/tmp` on Linux. Throws, rather than `#require`s, so a test
    /// can assert the refusal; either way nothing has run.
    static func confined(_ script: String, to root: URL) throws -> String {
        let base = root.path
        guard script.contains("/tmp/") else {
            throw Unconfinable(reason: "the script no longer names /tmp/; the rewrite is stale")
        }
        guard script.contains("/work/") else {
            throw Unconfinable(reason: "the script no longer names /work/; the rewrite is stale")
        }
        guard base.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            throw Unconfinable(reason: "fixture root has whitespace")
        }
        guard !base.contains("/work/") else { throw Unconfinable(reason: "fixture root contains /work/") }
        let rewritten =
            script
            .replacingOccurrences(of: "/tmp/", with: base + "/tmp/")
            .replacingOccurrences(of: "/work/", with: base + "/work/")
        // Every /work/ is now preceded by the root, and no bare /tmp/ is left.
        let remainder =
            rewritten
            .replacingOccurrences(of: base + "/tmp/", with: "")
            .replacingOccurrences(of: base + "/work/", with: "")
        guard !remainder.contains("/work/") else {
            throw Unconfinable(reason: "a /work/ path survived the rewrite")
        }
        guard !remainder.contains("/tmp/") else {
            throw Unconfinable(reason: "a /tmp/ path survived the rewrite")
        }
        return rewritten
    }

    /// What the stub `swift` does at the test step.
    enum LinuxTestStep: Sendable {
        case quiet(exit: Int)
        case skipLine(exit: Int)
    }

    struct LinuxRun {
        let status: Int32
        let output: String
        /// The `swift build` calls the stub saw.
        let builds: [String]
    }

    /// Runs the confined script as the container does:
    /// `bash -c <text> linux-check 1 swift test --skip-build`, with a stub `swift` first on `PATH`.
    static func runLinuxCheck(
        url: String, requirement: String?, step: LinuxTestStep,
        mutate: (String) throws -> String = { $0 }
    ) async throws -> LinuxRun {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-linuxcheck-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Nothing has run and nothing has been created: a refused rewrite stops here.
        let script = try confined(try mutate(try linuxCheckScript()), to: root)

        let fileManager = FileManager.default
        let stub = root.appendingPathComponent("stub", isDirectory: true)
        let work = root.appendingPathComponent("cwd", isDirectory: true)
        for directory in [
            stub, work, root.appendingPathComponent("tmp"), root.appendingPathComponent("work"),
        ] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let log = root.appendingPathComponent("swiftlog")
        let testBody: String
        switch step {
        case .quiet(let code): testBody = "exit \(code)"
        case .skipLine(let code): testBody = "echo '\(SkipCase.mainTestStep.line)'\nexit \(code)"
        }
        let stubText = """
            #!/bin/sh
            case "$1" in
              --version) echo stub-swift ;;
              build) echo "$@" >> '\(log.path)' ;;
              test)
            \(testBody)
                ;;
            esac
            exit 0
            """.appending("\n")
        try await TestScript.write(stubText, to: stub.appendingPathComponent("swift"))

        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = stub.path + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
        environment["CUMULUS_TEST_MONGO_URL"] = url
        environment["CUMULUS_TEST_REQUIRE_MONGO"] = requirement
        let result = try await TestSubprocess.run(
            ["bash", "-c", script, "linux-check", "1", "swift", "test", "--skip-build"],
            in: work, environment: environment)
        let builds =
            (try? String(contentsOf: log, encoding: .utf8))?
            .split(separator: "\n").map(String.init) ?? []
        return LinuxRun(status: result.status, output: result.output, builds: builds)
    }

    enum LinuxCase: String, CaseIterable, Sendable {
        case refusingProbe, skipLineWithPassingTests, skipLineWithFailingTests, quietPassingTests
        case requirementOffIgnoresSkipLine

        var url: String {
            switch self {
            case .refusingProbe, .requirementOffIgnoresSkipLine: GateScriptTests.refusingURL
            default: GateScriptTests.unprobedURL
            }
        }

        var requirement: String? { self == .requirementOffIgnoresSkipLine ? "0" : nil }

        var step: LinuxTestStep {
            switch self {
            case .refusingProbe, .quietPassingTests: .quiet(exit: 0)
            case .skipLineWithPassingTests, .requirementOffIgnoresSkipLine: .skipLine(exit: 0)
            case .skipLineWithFailingTests: .skipLine(exit: 7)
            }
        }

        var expectedStatus: Int32 {
            switch self {
            case .refusingProbe, .skipLineWithPassingTests: 1
            case .skipLineWithFailingTests: 7
            case .quietPassingTests, .requirementOffIgnoresSkipLine: 0
            }
        }

        var namesURL: Bool {
            switch self {
            case .quietPassingTests, .requirementOffIgnoresSkipLine: false
            default: true
            }
        }

        var builds: Bool { self != .refusingProbe }
    }

    @Test(arguments: LinuxCase.allCases)
    func linuxCheckInsideTheContainerEnforcesMongo(_ scenario: LinuxCase) async throws {
        let run = try await Self.runLinuxCheck(
            url: scenario.url, requirement: scenario.requirement, step: scenario.step)

        #expect(run.status == scenario.expectedStatus, "\(run.output)")
        if scenario.namesURL {
            #expect(run.output.contains("unreachable at \(scenario.url)"), "\(run.output)")
        }
        #expect(run.builds.isEmpty == !scenario.builds, "\(run.builds)")
    }

    @Test func theRewriteRefusesAPathItCannotConfine() throws {
        let root = URL(fileURLWithPath: "/somewhere/cumulus-linuxcheck-x")
        // The real script confines.
        _ = try Self.confined(try Self.linuxCheckScript(), to: root)
        // A root with whitespace, one holding /work/, and a script with neither prefix do not.
        #expect(throws: Unconfinable.self) {
            try Self.confined("rm -rf /work/x /tmp/y", to: URL(fileURLWithPath: "/a b/c"))
        }
        #expect(throws: Unconfinable.self) {
            try Self.confined("rm -rf /work/x /tmp/y", to: URL(fileURLWithPath: "/a/work/c"))
        }
        #expect(throws: Unconfinable.self) {
            try Self.confined("rm -rf /tmp/y", to: root)
        }
        #expect(throws: Unconfinable.self) {
            try Self.confined("rm -rf /work/x", to: root)
        }
    }

    /// The cases above bite: a scratch copy of the script text (never
    /// `bin/linux-check`) without the probe lets a refusing Mongo through.
    @Test func withoutTheProbeTheRefusingCaseGetsThrough() async throws {
        let scenario = LinuxCase.refusingProbe
        let run = try await Self.runLinuxCheck(
            url: scenario.url, requirement: nil, step: scenario.step,
            mutate: { text in
                let probe = "  mongo_listening \"$CUMULUS_TEST_MONGO_URL\" || exit 1\n"
                try #require(text.contains(probe), "the probe line moved")
                return text.replacingOccurrences(of: probe, with: "  true\n")
            })

        #expect(!(run.status == scenario.expectedStatus && run.builds.isEmpty), "\(run.output)")
    }

    /// And a scratch copy without the test-output check passes a run that skipped.
    @Test func withoutTheOutputCheckASkippingRunPasses() async throws {
        let scenario = LinuxCase.skipLineWithPassingTests
        let run = try await Self.runLinuxCheck(
            url: scenario.url, requirement: nil, step: scenario.step,
            mutate: { text in
                let check = "mongo_skips /tmp/linux-check-test.log \"$CUMULUS_TEST_MONGO_URL\""
                try #require(text.contains(check), "the output check moved")
                return text.replacingOccurrences(of: check, with: "true")
            })

        #expect(run.status != scenario.expectedStatus, "\(run.output)")
    }

    // MARK: - The successful probe and the 5-second give-up (A3)

    /// A listener on 127.0.0.1 and a free port; connections queue in the kernel
    /// without being accepted. POSIX sockets only, as in NewCommandTests.
    struct Listener: Sendable {
        let descriptor: Int32
        let port: UInt16

        struct SocketError: Error { let call: String }

        init() throws {
            #if canImport(Glibc)
                let stream = Int32(SOCK_STREAM.rawValue)
            #else
                let stream = SOCK_STREAM
            #endif
            let fd = socket(AF_INET, stream, 0)
            guard fd >= 0 else { throw SocketError(call: "socket") }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
            address.sin_port = 0
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bound == 0, listen(fd, 8) == 0 else {
                Foundation.close(fd)
                throw SocketError(call: "bind/listen")
            }
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let named = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
            }
            guard named == 0 else {
                Foundation.close(fd)
                throw SocketError(call: "getsockname")
            }
            descriptor = fd
            port = UInt16(bigEndian: address.sin_port)
        }

        func stop() { Foundation.close(descriptor) }
    }

    @Test func aListeningMongoLetsTheGateRun() async throws {
        var fixture = try await Fixture.make()
        defer { fixture.remove() }
        let listener = try Listener()
        defer { listener.stop() }
        let url = "mongodb://127.0.0.1:\(listener.port)/cumulus_test"
        try fixture.write("Sources/a.swift", "let a = 2\n")
        fixture.requireMongo(at: url)

        let result = try await fixture.check()

        #expect(result.output.contains("MongoDB is listening at \(url)."), "\(result.output)")
        #expect(result.status == 0, "\(result.output)")
        #expect(try fixture.swiftCalls() == Self.fullGateCalls)
    }

    /// No address hangs on every network, so the probe is made to hang: `exec`
    /// becomes a function that outlasts the watchdog, so the connection
    /// succeeds and only the watchdog can end the subshell in time. SIGTERM is
    /// ignored because a child can inherit that (DevRunner's handlers do it to
    /// this very process), and a watchdog that sends TERM then waits forever.
    /// The function ends by itself after about 30 s and says so, so a broken
    /// watchdog fails this test instead of hanging the suite. No elapsed-time
    /// assertion (#582).
    @Test(.timeLimit(.minutes(1)))
    func theProbeGivesUpOnAConnectionThatNeverFinishes() async throws {
        let listener = try Listener()
        defer { listener.stop() }
        let text = try String(
            contentsOf: Self.repoRoot.appendingPathComponent("bin/check"), encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        let start = try #require(lines.firstIndex { $0.hasPrefix("# >>> mongo gate") })
        let end = try #require(lines.firstIndex { $0.hasPrefix("# <<< mongo gate") })
        let block = lines[start...end].joined(separator: "\n")
        let script =
            "trap '' TERM\n" + block
            + "\nexec() { local n=0; while [ $n -lt 300 ]; do command sleep 0.1; n=$((n + 1)); done; echo outlived; }\n"
            + "mongo_tcp_open 127.0.0.1 \(listener.port)\n"

        let result = try await TestSubprocess.run(["bash", "-c", script])

        #expect(result.status == 1, "\(result.output)")
        #expect(!result.output.contains("outlived"), "the watchdog did not end the probe")
    }
}
