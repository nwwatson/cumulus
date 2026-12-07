import CumulusCore
import Vapor

extension Admin {
    /// The reports pages. Rails analogue: `Admin::ReportsController` from
    /// `bin/rails generate controller`.
    struct ReportsController: Controller {
        func index(_ req: Request) async throws -> some AsyncResponseEncodable {
            render(AdminReportsIndex())
        }

        func show(_ req: Request, id: String) async throws -> some AsyncResponseEncodable {
            render(AdminReportsShow())
        }

        func edit(_ req: Request, id: String) async throws -> some AsyncResponseEncodable {
            render(AdminReportsEdit())
        }

        func about(_ req: Request) async throws -> some AsyncResponseEncodable {
            render(AdminReportsAbout())
        }
    }
}
