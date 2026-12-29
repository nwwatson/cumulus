import NIOConcurrencyHelpers
import NIOPosix
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// Password hashing has threads of its own: ADR 0116.
@Suite("Password hasher")
struct PasswordHasherTests {
    @Test("half the cores, and at least one", arguments: [(1, 1), (2, 1), (3, 1), (4, 2), (10, 5)])
    func threadCount(cores: Int, threads: Int) {
        #expect(PasswordThreads.count(cores: cores) == threads)
    }

    @Test("it hashes and verifies with the app's hasher")
    func hashesAndVerifies() async throws {
        try await withApp { app in
            app.passwords.use(.bcrypt(cost: 4))
            let hasher = app.cumulus.passwordHasher
            let digest = try await hasher.hash("a password").get()
            #expect(digest.hasPrefix("$2b$04$"))
            #expect(try await hasher.verify("a password", created: digest).get())
            #expect(try await !hasher.verify("another", created: digest).get())
        }
    }

    @Test("it does not wait for the app's thread pool", .timeLimit(.minutes(1)))
    func usesItsOwnThreads() async throws {
        try await withApp { app in
            app.passwords.use(.bcrypt(cost: 4))
            app.get("hash") { req async throws -> String in
                try await req.passwordHasher.hash("a password").get()
            }
            // The app's pool, held until the request answered.
            let files = NIOThreadPool(numberOfThreads: 1)
            files.start()
            app.threadPool = files
            let answered = ConditionLock(value: 0)
            files.submit { _ in
                answered.lock(whenValue: 1)
                answered.unlock()
            }
            try await app.testing().test(.GET, "/hash") { response in
                #expect(response.body.string.hasPrefix("$2b$04$"))
            }
            answered.lock()
            answered.unlock(withValue: 1)
        }
    }
}
