import Foundation
import Vapor

/// Boots the application. Rails analogue: `bin/rails server`'s
/// `config/boot.rb` + `config/environment.rb`. Named `Entrypoint`, not
/// `App`, so it does not shadow the executable module.
@main
enum Entrypoint {
    static func main() async throws {
        var env = try Environment.detect()
        try LoggingSystem.bootstrap(from: &env)

        let app = try await Application.make(env)

        do {
            try await configure(app)
        } catch {
            app.logger.report(error: error)
            try? await app.asyncShutdown()
            // Exit, don't rethrow: an error escaping `main` traps with a
            // backtrace and an unreadable status (as in `db prepare`).
            exit(1)
        }

        do {
            try await app.execute()
        } catch {
            // A boot check that refuses (a missing APP_URL, a `.log` mail
            // delivery once a sender is set) throws here. Vapor's
            // `execute()` logged the error before rethrowing it, so it is
            // not logged again (#529). Shut down and exit as above, or
            // Vapor traps on an application never shut down.
            try? await app.asyncShutdown()
            exit(1)
        }
        try await app.asyncShutdown()
    }
}
