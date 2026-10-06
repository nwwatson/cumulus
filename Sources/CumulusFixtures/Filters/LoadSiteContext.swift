import CumulusCore
import Vapor

/// Sets ``Current/site`` before every route in the fixture's `Group` (#113,
/// ADR 0010 §4). Rails analogue: an `ApplicationController`
/// `before_action` that fills `Current`. A constant, not a Mongo read: the
/// fixture boots without a database, and `req.db` traps then.
struct LoadSiteContext: BeforeFilter {
    static let site = SiteContext(name: "Cumulus Fixture")

    func before(_ req: Request) async throws {
        Current.site.value = Self.site
    }
}
