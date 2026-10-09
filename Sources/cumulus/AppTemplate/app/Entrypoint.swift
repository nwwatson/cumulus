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

        try await app.execute()
        try await app.asyncShutdown()
    }
}
