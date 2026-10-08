import CumulusCore
import CumulusData
import Vapor

/// Answers the host's health probe. Rails analogue: `Rails::HealthController`,
/// which lives in the framework and checks nothing; this one pings MongoDB
/// and is yours to extend (ADR 0019).
struct HealthController: Controller {
    func show(_ request: Request) async throws -> Response {
        var headers = HTTPHeaders()
        headers.contentType = .plainText
        do {
            try await request.db.ping()
            return Response(status: .ok, headers: headers, body: .init(string: "ok"))
        } catch {
            request.logger.warning("GET /up: MongoDB did not answer ping: \(error)")
            return Response(status: .serviceUnavailable, headers: headers, body: .init(string: "unavailable"))
        }
    }
}
