import CumulusCore
import CumulusData
import CumulusMail
import Vapor

/// App-wide configuration. Rails analogue: `config/application.rb`.
func configure(_ app: Application) async throws {
    // Connects to MONGO_URL (see .env.example), or to
    // mongodb://localhost:27017/__DATABASE_NAME___development in development.
    try await app.cumulus.database.connect()

    // Every model with indexes goes here; `cumulus db prepare` creates
    // them.
    app.cumulus.models = [Note.self]

    // The development data set (app/config/seeds.swift); `cumulus db seed`
    // writes it.
    app.cumulus.seeds = seeds

    // Serves /assets/ (from app/assets/* in development, digested from
    // public/assets/ in production), resolves the importmap
    // (app/config/importmap.swift) and registers `App assets build`. It must
    // come before FileMiddleware, so /assets/ never reaches it.
    try app.cumulus.assets.configure(importmap: importmap)

    // Lowercase `public/` is this app's convention (Rails' `public/`); Vapor's
    // `publicDirectory` would default to `Public/`, which only works on
    // case-insensitive filesystems. Its files have fixed URLs, so they are
    // served `no-cache` and revalidated every time (ADR 0011 decision 3).
    app.middleware.use(
        FileMiddleware(publicDirectory: app.directory.workingDirectory + "public/", cachePolicy: .noCache))

    // Errors answer public/<status>.html (404.html, 422.html, 500.html) to
    // browsers, and Vapor's JSON error body to clients whose Accept header
    // asks for JSON (ADR 0039). In development a 500 or a 400 shows its cause
    // instead (ADR 0107). Rails analogue: ActionDispatch::PublicExceptions.
    app.cumulus.errorPages(in: app.directory.workingDirectory + "public/")

    // The origin absolute URLs (mail links) are built from: APP_URL, such as
    // https://example.com (see .env.example). Development and testing
    // default to http://localhost:8080; every other environment refuses to
    // boot without it. Rails analogue: default_url_options.
    if let url = Environment.get("APP_URL") { app.cumulus.baseURL = try BaseURL(url) }

    // Development mail is written to tmp/mail/ (git-ignored), one .eml file
    // per mail, and not sent; open a file to read its links. Tests record mail
    // with `app.cumulus.mail.recording()`. Other environments keep the
    // default, `.log`. A new app sets no sender, so it sends nothing and
    // deliverNow throws noSender. Rails analogue: delivery_method :file.
    if app.environment == .development {
        app.cumulus.mail.delivery = .file(directory: "tmp/mail")
    }

    // To send through SendGrid's HTTP API in production, uncomment this
    // block and set SENDGRID_API_KEY and MAIL_FROM (see .env.example);
    // production then refuses to boot without a non-empty key. MAIL_FROM
    // must be a sender SendGrid has verified for the account, or SendGrid
    // refuses every mail. Setting defaultFrom also turns on the job workers
    // that send deliverLater mail, and makes every environment other than
    // development and testing refuse to boot while the delivery is `.log`,
    // naming app.cumulus.mail.delivery. This block sets a delivery for
    // production only; another such environment (staging) needs its own.
    // Rails analogue: config.action_mailer.delivery_method.
    // app.cumulus.mail.defaultFrom = EmailAddress(Environment.get("MAIL_FROM") ?? "noreply@localhost")
    // if app.environment == .production {
    //     guard let key = Environment.get("SENDGRID_API_KEY"), !key.isEmpty else {
    //         throw ConfigurationMissing(name: "SENDGRID_API_KEY")
    //     }
    //     app.cumulus.mail.delivery = .sendGrid(apiKey: key)
    // }

    try app.cumulus.routes(Routes.self)
}

/// A setting this environment cannot boot without. Rails analogue: the
/// `KeyError` from `ENV.fetch`.
struct ConfigurationMissing: Error, CustomStringConvertible {
    var name: String
    var description: String { "\(name) is not set; this environment requires it" }
}
