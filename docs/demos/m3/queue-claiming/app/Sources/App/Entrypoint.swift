import Foundation
import Vapor

/// Boots the application: the generated app's entrypoint
/// (`Sources/cumulus/AppTemplate/app/Entrypoint.swift`), unchanged.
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
            exit(1)
        }

        try await app.execute()
        try await app.asyncShutdown()
    }
}
