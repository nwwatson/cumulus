import Vapor

/// App-wide configuration. Rails analogue: `config/application.rb`.
func configure(_ app: Application) async throws {
    app.middleware.use(FileMiddleware(publicDirectory: app.directory.publicDirectory))

    try routes(app)
}
