import Vapor

/// App-wide configuration. Rails analogue: `config/application.rb`.
func configure(_ app: Application) async throws {
    // Lowercase `public/` is this app's convention (Rails' `public/`); Vapor's
    // `publicDirectory` would default to `Public/`, which only works on
    // case-insensitive filesystems.
    app.middleware.use(FileMiddleware(publicDirectory: app.directory.workingDirectory + "public/"))

    try routes(app)
}
