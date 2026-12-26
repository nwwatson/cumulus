import Foundation
import Testing

@testable import CumulusCore

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// The variant builder's child runner on its own (#562); what it does for the
/// builder is `VariantBuilderTests`.
@Suite("ChildCommand")
struct ChildCommandTests {
    private static func shell(
        _ script: String, standardError: String? = nil, timeout: Duration = .seconds(60)
    ) async -> ChildCommand.Outcome {
        await ChildCommand.run(
            "/bin/sh", arguments: ["-c", script], environment: ["LANG": "C"], standardError: standardError,
            timeout: timeout)
    }

    @Test("an exit status, a signal, a timeout and a failed start are told apart")
    func outcomes() async {
        #expect(await Self.shell("exit 7") == .exited(status: 7))
        #expect(await Self.shell("kill -9 $$") == .signalled(signal: SIGKILL))
        #expect(await Self.shell("exec /bin/sleep 600", timeout: .milliseconds(300)) == .timedOut)
        let missing = await ChildCommand.run(
            "/no/such/vips", arguments: [], environment: [:], standardError: nil, timeout: .seconds(60))
        #expect(missing == .spawnFailed(reason: "/no/such/vips: No such file or directory"))
    }

    @Test("the child inherits none of the server's descriptors, close-on-exec or not")
    func childInheritsNoDescriptors() async throws {
        let directory = FileManager.default.temporaryDirectory.path
        let marker = "\(directory)/cumulus-child-\(UUID().uuidString)"
        let log = marker + ".log"
        let held = open(marker, O_RDWR | O_CREAT, 0o600)
        try #require(held >= 0)
        defer {
            close(held)
            unlink(marker)
            unlink(log)
        }
        // Written through the held number: it is closed in the child.
        let outcome = await Self.shell("echo leaked >&\(held)", standardError: log)
        #expect(outcome != .exited(status: 0))
        #expect(!ChildCommand.head(of: log).isEmpty)
        #expect(ChildCommand.head(of: marker) == "")
    }

    /// Foundation's `Process.run()` dies here on Linux up to Swift 6.4. In a
    /// process of its own: holding this many descriptors in the test process
    /// would crash other suites' use of `Process`.
    @Test("a server holding 1400 descriptors spawns children concurrently without crashing")
    func spawnsWithManyDescriptors() async {
        await #expect(processExitsWith: .success) {
            #if canImport(Glibc)
                // Makes the page after glibc's 32 KiB `readdir` buffer likely
                // to be unmapped, so a read past it faults instead of passing.
                // Swift's Glibc module has no `malloc.h`; -3 is
                // `M_MMAP_THRESHOLD`.
                typealias Mallopt = @convention(c) (Int32, Int32) -> Int32
                guard let symbol = dlsym(nil, "mallopt"),
                    unsafeBitCast(symbol, to: Mallopt.self)(-3, 32768) == 1
                else { exit(4) }
            #endif
            #if canImport(Darwin)
                let resource = RLIMIT_NOFILE
            #else
                let resource = __rlimit_resource_t(RLIMIT_NOFILE.rawValue)
            #endif
            var limit = rlimit()
            getrlimit(resource, &limit)
            limit.rlim_cur = min(limit.rlim_max, 4096)
            setrlimit(resource, &limit)
            for _ in 0..<1400 {
                guard open("/dev/null", O_RDONLY | O_CLOEXEC) >= 0 else { exit(2) }
            }
            for _ in 0..<60 {
                let clean = await withTaskGroup(of: Bool.self) { group in
                    for _ in 0..<16 {
                        group.addTask {
                            await ChildCommand.run(
                                "/usr/bin/true", arguments: [], environment: [:], standardError: nil,
                                timeout: .seconds(60)) == .exited(status: 0)
                        }
                    }
                    return await group.reduce(true) { $0 && $1 }
                }
                guard clean else { exit(3) }
            }
            exit(0)
        }
    }
}
