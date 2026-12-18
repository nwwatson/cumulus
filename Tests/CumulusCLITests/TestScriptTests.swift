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

    @Test(
        "a script runs at once while other threads spawn",
        .enabled(
            if: ProcessInfo.processInfo.environment["CUMULUS_SPAWN_STRESS"] == "1",
            "set CUMULUS_SPAWN_STRESS=1 to run the spawn stress"))
    func aScriptRunsAtOnceWhileOtherThreadsSpawn() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let stop = Mutex(false)
        defer { stop.withLock { $0 = true } }
        for _ in 0..<8 {
            Thread.detachNewThread {
                while !stop.withLock({ $0 }) {
                    let semaphore = DispatchSemaphore(value: 0)
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
                    process.terminationHandler = { _ in semaphore.signal() }
                    do {
                        try process.run()
                        semaphore.wait()
                    } catch {}
                }
            }
        }
        var failures = 0
        var firstBad: String?
        for round in 0..<300 {
            let url = directory.appending(path: "script-\(round)")
            try await TestScript.write("#!/bin/sh\nexit 0\n", to: url)
            let result = try await TestSubprocess.run([url.path])
            if result.status != 0 {
                failures += 1
                if firstBad == nil { firstBad = result.output }
            }
        }
        stop.withLock { $0 = true }
        #expect(failures == 0, "first bad output: \(firstBad ?? "")")
    }
}
