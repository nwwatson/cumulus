import Testing
import Vapor
import VaporTesting

@testable import App

/// GETs each page `cumulus g controller` generated for `Admin::Reports`.
/// Booting through `configure` connects to the database, so these need the test
/// database (`CUMULUS_TEST_MONGO_URL`).
@Suite("Admin::Reports controller")
struct AdminReportsControllerTests {
    @Test("GET index renders its page")
    func getIndex() async throws {
        try await withApp(configure: configure) { app in
            let path = Routes.adminReports.path().description
            try await app.testing().test(.GET, path) { response in
                #expect(response.status == .ok)
                #expect(response.body.string.contains("<h1>Reports#index</h1>"))
            }
        }
    }

    @Test("GET show renders its page")
    func getShow() async throws {
        try await withApp(configure: configure) { app in
            let path = Routes.adminReports.path("1").description
            try await app.testing().test(.GET, path) { response in
                #expect(response.status == .ok)
                #expect(response.body.string.contains("<h1>Reports#show</h1>"))
            }
        }
    }

    @Test("GET edit renders its page")
    func getEdit() async throws {
        try await withApp(configure: configure) { app in
            let path = Routes.adminReports.editPath("1").description
            try await app.testing().test(.GET, path) { response in
                #expect(response.status == .ok)
                #expect(response.body.string.contains("<h1>Reports#edit</h1>"))
            }
        }
    }

    @Test("GET about renders its page")
    func getAbout() async throws {
        try await withApp(configure: configure) { app in
            let path = Routes.adminReportsAbout.path().description
            try await app.testing().test(.GET, path) { response in
                #expect(response.status == .ok)
                #expect(response.body.string.contains("<h1>Reports#about</h1>"))
            }
        }
    }
}
