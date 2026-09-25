import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// `app.cumulus` is the CumulusCore namespace other targets extend
/// (ADR 0013 §10: `app.cumulus.database`; ADR 0010: `app.cumulus.routes`).
@Suite("Cumulus namespace")
struct CumulusNamespaceTests {
    @Test("hands back the application")
    func handsBackTheApplication() async throws {
        try await withApp { app in
            #expect(app.cumulus.application === app)
        }
    }
}
