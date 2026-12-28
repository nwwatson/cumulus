import NIOCore
import NIOPosix
import Vapor

extension Request {
    /// Hashes and checks passwords on threads kept for that, with the hasher
    /// of `app.passwords` (bcrypt unless the app chose another):
    ///
    /// ```swift
    /// let digest = try await req.passwordHasher.hash(password).get()
    /// let isRight = try await req.passwordHasher.verify(password, created: digest).get()
    /// ```
    ///
    /// Use it instead of Vapor's `req.password.async`, which has no threads
    /// of its own. At most half the processor's cores hash at the same time
    /// (ADR 0116).
    ///
    /// Rails analogue: `has_secure_password` and `authenticate_by`, which hash
    /// on the request's own thread.
    public var passwordHasher: AsyncPasswordHasher {
        application.password.sync.async(on: PasswordThreads.pool, hopTo: eventLoop)
    }
}

extension Application.Cumulus {
    /// The same as ``Vapor/Request/passwordHasher`` where there is no
    /// request, such as in a job or a test.
    public var passwordHasher: AsyncPasswordHasher {
        application.password.sync.async(on: PasswordThreads.pool, hopTo: application.eventLoopGroup.next())
    }
}

/// The process's threads for password hashing.
enum PasswordThreads {
    /// Half the cores, and at least one.
    static func count(cores: Int) -> Int { max(1, cores / 2) }

    /// Started by the first hash and never stopped, like NIO's own shared
    /// threads: the apps of a test process share it.
    static let pool: NIOThreadPool = {
        let pool = NIOThreadPool(numberOfThreads: count(cores: System.coreCount))
        pool.start()
        return pool
    }()
}
