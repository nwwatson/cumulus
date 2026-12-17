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
    static let fullGateCalls = [
        "format lint --strict --recursive Sources Tests Plugins",
        "build --build-tests",
        "test --skip-build",
        "test --skip-build --filter QueueSoakTests",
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

            let source = repoRoot.appendingPathComponent("bin/check")
            try fileManager.copyItem(at: source, to: repo.appendingPathComponent("bin/check"))
            let swiftStub = stub.appendingPathComponent("swift")
            try "#!/bin/sh\necho \"$@\" >> swiftlog\nexit 0\n".write(
                to: swiftStub, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: swiftStub.path)

            var environment = ProcessInfo.processInfo.environment
            for key in [
                "CUMULUS_FULL_GATE", "CUMULUS_UPDATE_GOLDENS", "CUMULUS_SKIP_SOAK", "GIT_DIR",
                "GIT_WORK_TREE",
                "GIT_INDEX_FILE",
            ] {
                environment[key] = nil
            }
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

    /// Setups after which the gate must run in full, with the reason it must
    /// print.
    enum FullCase: String, CaseIterable, Sendable {
        case committedDocsPlusUntrackedSwift, stagedSwiftRevertedInWorkingTree, unknownPath
        case markdownOutsideAllowlist, renameOutOfSources, docsCli, nonASCIIDocsName
        case noChange, noOriginMaster, diffCannotBeComputed, escapeHatch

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
            try """
            #!/bin/sh
            for argument in "$@"; do
              if [ "$argument" = ls-files ]; then exit 128; fi
            done
            exec \(realGit) "$@"
            """.appending("\n").write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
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
            for piece in text.components(separatedBy: "\"docs/").dropFirst() {
                #expect(
                    piece.hasPrefix("cli/"),
                    "\(url.lastPathComponent) reads docs/\(piece.prefix(20)); add it to bin/check's carve-out"
                )
            }
        }
    }
}
