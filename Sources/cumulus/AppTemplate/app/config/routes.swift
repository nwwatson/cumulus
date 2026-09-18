import Vapor

/// Wires the application's routes. Rails analogue: `config/routes.rb`.
/// Plain Vapor routing until the M1 routes DSL lands (ADR 0006).
func routes(_ app: Application) throws {
    app.get(use: PagesController().home)
}
