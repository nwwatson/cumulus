import CumulusTestSubprocess
import Foundation
import Synchronization
import Testing

@Suite("TestScript (#531)")
struct TestScriptTests {
    private static func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "cumulus-test-script-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func inode(_ url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
    }

    private static func mode(_ url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
    }

    @Test("writes the bytes unchanged")
    func writesTheBytesUnchanged() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "script")
        let contents = "it's \"quoted\" $HOME %s \\n back\\\nslash caf\u{e9} \u{2603} end"
        try await TestScript.write(contents, to: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == contents)
    }

    @Test("the script is executable and runs")
    func theScriptIsExecutableAndRuns() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "script")
        try await TestScript.write("#!/bin/sh\necho hello\nexit 3\n", to: url)
        #expect(try Self.mode(url) == 0o755)
        let result = try await TestSubprocess.run([url.path])
        #expect(result.status == 3)
        #expect(result.output.contains("hello"))
    }

    @Test("a rewrite is a new file and leaves no scratch")
    func aRewriteIsANewFileAndLeavesNoScratch() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "script")
        try await TestScript.write("first", to: url)
        let first = try Self.inode(url)
        try await TestScript.write("second", to: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == "second")
        #expect(try Self.inode(url) != first)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["script"])
    }

    @Test("rewrite keeps the contents and sets the mode")
    func rewriteKeepsTheContents() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "script")
        let bytes = Data("#!/bin/sh\necho hi\n".utf8)
        try bytes.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        try await TestScript.rewrite(url)
        #expect(try Data(contentsOf: url) == bytes)
        #expect(try Self.mode(url) == 0o755)
    }

    @Test("a missing directory throws")
    func aMissingDirectoryThrows() async throws {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "cumulus-missing-\(UUID().uuidString)/script")
        do {
            try await TestScript.write("x", to: url)
            Issue.record("expected WriteFailed")
        } catch let error as TestScript.WriteFailed {
            #expect(!error.output.isEmpty)
        }
    }

    /// Runs `round` `count` times while eight threads keep spawning children
    /// that each live 50 ms, up to 16 in flight per thread, and returns how
    /// many runs did not exit 0 and the first such output.
    ///
    /// Why children that live, many at once (#588): corelibs'
    /// `Process.run()` lists the parent's open descriptors and closes each
    /// one in the child before the exec. A descriptor the writer opens after
    /// that list is made, without `O_CLOEXEC` (every Foundation write
    /// path), survives the exec and stays open for the child's whole life,
    /// so the script's own exec fails with ETXTBSY. The old stress spawned
    /// `/bin/true`, which drops such a descriptor within about a
    /// millisecond, so the in-process writer seldom lost and the test passed
    /// against it too. Waiting for each 50 ms child cut the spawn rate to
    /// about 160 a second, which on Swift 6.4 hit ETXTBSY only at the first
    /// round, when every thread spawns at once. Keeping 16 children in
    /// flight per thread gives both a high spawn rate and descriptors held
    /// across the script's exec.
    private static func underSpawnStress(
        rounds count: Int, _ round: (Int) async throws -> (status: Int32, output: String)
    ) async throws -> (failures: Int, firstBad: String?) {
        let stop = Mutex(false)
        defer { stop.withLock { $0 = true } }
        for _ in 0..<8 {
            Thread.detachNewThread {
                let inFlight = DispatchSemaphore(value: 16)
                while !stop.withLock({ $0 }) {
                    inFlight.wait()
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/bin/sleep")
                    process.arguments = ["0.05"]
                    process.terminationHandler = { _ in inFlight.signal() }
                    do {
                        try process.run()
                    } catch {
                        inFlight.signal()
                    }
                }
            }
        }
        var failures = 0
        var firstBad: String?
        for index in 0..<count {
            let result = try await round(index)
            if result.status != 0 {
                failures += 1
                if firstBad == nil { firstBad = result.output }
            }
        }
        return (failures, firstBad)
    }

    @Test(
        "a script runs at once while other threads spawn, where an in-process writer's does not",
        .enabled(
            if: ProcessInfo.processInfo.environment["CUMULUS_SPAWN_STRESS"] == "1",
            "set CUMULUS_SPAWN_STRESS=1 to run the spawn stress"))
    func aScriptRunsAtOnceWhileOtherThreadsSpawn() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #if os(Linux)
            // The control: the write `FakeVips` used before #531, in this
            // process. It must hit ETXTBSY here, or the stress cannot tell
            // the two writers apart and the check below proves nothing.
            // macOS has no ETXTBSY, so the control runs on Linux only.
            let control = try await Self.underSpawnStress(rounds: 300) { round in
                let url = directory.appending(path: "in-process-\(round)")
                guard
                    FileManager.default.createFile(
                        atPath: url.path, contents: Data("#!/bin/sh\nexit 0\n".utf8),
                        attributes: [.posixPermissions: 0o755])
                else { throw CocoaError(.fileWriteUnknown) }
                return try await TestSubprocess.run([url.path])
            }
            #expect(
                control.failures > 0,
                "the in-process writer never hit ETXTBSY: the stress does not reproduce the fault")
            #expect(control.firstBad?.contains("Text file busy") ?? true, "\(control.firstBad ?? "")")
        #endif
        let fixed = try await Self.underSpawnStress(rounds: 300) { round in
            let url = directory.appending(path: "script-\(round)")
            try await TestScript.write("#!/bin/sh\nexit 0\n", to: url)
            return try await TestSubprocess.run([url.path])
        }
        #expect(fixed.failures == 0, "first bad output: \(fixed.firstBad ?? "")")
    }
}
