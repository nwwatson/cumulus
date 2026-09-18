import Vapor

/// The miniature integration app the framework's own tests build against
/// (PRD §3) — Rails' `test/dummy` application inside an engine. See
/// `README.md` for its inventory and the rule that keeps it miniature.
///
/// Every template under this target's `views/` directory is compiled to Swift
/// by `CumulusTemplatePlugin` on every build, so `swift build` on CI exercises
/// discovery, the compiler tool and the generated code on macOS and Linux
/// alike; `CumulusFixturesTests` renders the result and boots the app.
public enum CumulusFixtures {
    /// Wires the fixture's routes into `app`. Rails analogue: a dummy app's
    /// `config/application.rb` plus `routes.rb`.
    public static func configure(_ app: Application) throws {
        try app.register(collection: PagesController())
    }
}
