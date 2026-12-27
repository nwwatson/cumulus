import CumulusTestSubprocess
import Foundation
import Testing

/// `bin/install` (#654), copied into a throwaway checkout with a stub `swift`
/// whose "build" is a script that answers `--version`.
@Suite("bin/install") struct InstallScriptTests {
    private struct Fixture {
        let root: URL
        var checkout: URL { root.appendingPathComponent("my checkout") }
        var stub: URL { root.appendingPathComponent("stub") }
        var home: URL { root.appendingPathComponent("home") }
        var link: URL { home.appendingPathComponent(".local/bin/cumulus") }
        var binary: URL { checkout.appendingPathComponent("out/cumulus") }

        static func make() async throws -> Fixture {
            let fixture = Fixture(
                root: FileManager.default.temporaryDirectory
                    .appendingPathComponent("cumulus-install-\(UUID().uuidString)", isDirectory: true))
            for directory in [
                fixture.checkout.appendingPathComponent("bin"), fixture.binary.deletingLastPathComponent(),
                fixture.stub, fixture.home,
            ] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            try FileManager.default.copyItem(
                at: GeneratorTestSupport.repoRoot.appendingPathComponent("bin/install"),
                to: fixture.checkout.appendingPathComponent("bin/install"))
            try await TestScript.write("#!/bin/sh\necho 0.0.1\n", to: fixture.binary)
            try await TestScript.write(
                "#!/bin/sh\necho \"$@\" >> swiftlog\n[ \"$2\" = --show-bin-path ] && echo \"$PWD/out\"\nexit 0\n",
                to: fixture.stub.appendingPathComponent("swift"))
            return fixture
        }

        func install(_ arguments: [String] = [], path: String = "") async throws -> (
            status: Int32, output: String
        ) {
            try await TestSubprocess.run(
                [checkout.appendingPathComponent("bin/install").path] + arguments,
                environment: [
                    "HOME": home.path,
                    "PATH": "\(stub.path):/usr/bin:/bin" + (path.isEmpty ? "" : ":" + path),
                ])
        }

        func destination(of link: URL) throws -> String {
            URL(fileURLWithPath: try FileManager.default.destinationOfSymbolicLink(atPath: link.path))
                .resolvingSymlinksInPath().path
        }
    }

    @Test("builds the command, links it into ~/.local/bin and names the PATH line; a second run is fine")
    func linksTheCommand() async throws {
        let fixture = try await Fixture.make()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        for _ in 1...2 {
            let result = try await fixture.install()
            #expect(result.status == 0, "\(result.output)")
            #expect(result.output.contains("/.local/bin:$PATH\""), "\(result.output)")
            #expect(
                try fixture.destination(of: fixture.link) == fixture.binary.resolvingSymlinksInPath().path)
        }
        let calls = try String(
            contentsOf: fixture.checkout.appendingPathComponent("swiftlog"), encoding: .utf8)
        #expect(calls.hasPrefix("build --product cumulus\nbuild --show-bin-path\n"), "\(calls)")
    }

    @Test("takes another directory, and says nothing about PATH when it is there")
    func anotherDirectory() async throws {
        let fixture = try await Fixture.make()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let tools = fixture.root.resolvingSymlinksInPath().appendingPathComponent("tools")
        let path = try #require(realpath(fixture.root.path, nil).map { String(cString: $0) }) + "/tools"
        let result = try await fixture.install([tools.path], path: path)
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("Run: cumulus new blog"), "\(result.output)")
        #expect(!result.output.contains("export PATH"), "\(result.output)")
        #expect(
            try fixture.destination(of: tools.appendingPathComponent("cumulus"))
                == fixture.binary.resolvingSymlinksInPath().path)
    }

    @Test("never replaces a file that is not a link")
    func keepsAForeignFile() async throws {
        let fixture = try await Fixture.make()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try FileManager.default.createDirectory(
            at: fixture.link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("mine\n".utf8).write(to: fixture.link)
        let result = try await fixture.install()
        #expect(result.status == 1)
        #expect(result.output.contains("is not a link"), "\(result.output)")
        #expect(try String(contentsOf: fixture.link, encoding: .utf8) == "mine\n")
    }

    @Test("the repository's and the generated app's READMEs give the same command")
    func readmesAgree() throws {
        let command = "git clone https://github.com/nwwatson/cumulus.git\ncumulus/bin/install\n"
        for path in ["README.md", "Sources/cumulus/AppTemplate/README.md"] {
            let readme = try String(
                contentsOf: GeneratorTestSupport.repoRoot.appendingPathComponent(path), encoding: .utf8)
            #expect(readme.contains(command), "\(path)")
            #expect(!readme.contains("show-bin-path"), "\(path)")
        }
    }
}
