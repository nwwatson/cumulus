import CumulusMail
import Foundation
import Synchronization
import Testing
import Vapor

// A stand-in for SendGrid's v3 Mail Send endpoint: a second Vapor
// `Application`, bound to 127.0.0.1 on an ephemeral port, with one route.
// No test here contacts api.sendgrid.com.

/// One request the stub received.
struct StubRequest: Sendable {
    var method: String
    var path: String
    var authorization: String?
    var contentType: String?
    var body: Data

    /// The body decoded as a JSON object, for comparing by key rather than
    /// as a string (key order is not part of the contract).
    func json() throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }
}

/// Lines a logger recorded, at every level.
final class CapturedLogs: Sendable {
    private let recorded = Mutex<[String]>([])

    var lines: [String] { recorded.withLock { $0 } }

    func append(_ line: String) {
        recorded.withLock { $0.append(line) }
    }
}

/// A `LogHandler` that records each line with its metadata, at `.trace`
/// (`CapturingLogHandler` records the message only; the redaction test needs
/// the metadata too).
struct SendGridLogHandler: LogHandler {
    let logs: CapturedLogs
    var metadata: Logger.Metadata = [:]
    var metadataProvider: Logger.MetadataProvider?
    var logLevel: Logger.Level = .trace

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        let merged = metadata.merging(event.metadata ?? [:]) { $1 }
        logs.append("\(event.level) \(event.message) \(merged) \(event.source)")
    }
}

/// What the stub saw.
actor StubRecorder {
    private(set) var requests: [StubRequest] = []

    func append(_ request: StubRequest) {
        requests.append(request)
    }
}

/// The running stub, the requests it received, and the sending
/// application's log lines.
struct SendGridStub: Sendable {
    let app: Application
    let recorder: StubRecorder
    let logs: CapturedLogs
    let port: Int

    /// `http://127.0.0.1:<port>`, the `baseURL` the sending delivery uses.
    var baseURL: String { "http://127.0.0.1:\(port)" }

    var requests: [StubRequest] {
        get async { await recorder.requests }
    }

    /// Stops listening; the port then refuses connections.
    func stop() async {
        await app.server.shutdown()
    }

    /// A delivery aimed at this stub.
    func delivery(
        apiKey: String = "SG.test-key", sandbox: Bool = false, timeoutMilliseconds: Int64 = 2_000
    ) -> SendGridDelivery {
        var delivery = SendGridDelivery.sendGrid(apiKey: apiKey, sandbox: sandbox)
        delivery.baseURL = baseURL
        delivery.timeoutMilliseconds = timeoutMilliseconds
        return delivery
    }
}

/// Runs `test` with a stub SendGrid answering `status` with `body` (after
/// `delay`, if any; with `echoAuthorization`, a body holding the
/// `Authorization` header it received), and a sending application whose
/// delivery is ``SendGridStub/delivery(apiKey:sandbox:timeoutMilliseconds:)``
/// and whose logger records every line at `.trace`. Both applications are
/// shut down afterwards, on the failure path too.
func withSendGrid(
    status: HTTPStatus = .accepted, body: String = "", delay: Duration? = nil,
    echoAuthorization: Bool = false,
    apiKey: String = "SG.test-key", sandbox: Bool = false, timeoutMilliseconds: Int64 = 2_000,
    defaultFrom: EmailAddress? = EmailAddress("news@example.com", name: "Example News"),
    _ test: (Application, SendGridStub) async throws -> Void
) async throws {
    let recorder = StubRecorder()
    let stubApp = try await Application.make(.testing)
    stubApp.routes.on(.POST, "v3", "mail", "send", body: .collect(maxSize: "1mb")) { request in
        let bytes = request.body.data.map { Data($0.readableBytesView) } ?? Data()
        await recorder.append(
            StubRequest(
                method: request.method.rawValue, path: request.url.path,
                authorization: request.headers.first(name: .authorization),
                contentType: request.headers.first(name: .contentType), body: bytes))
        if let delay { try await Task.sleep(for: delay) }
        let answer =
            echoAuthorization
            ? #"{"errors":[{"message":"bad credentials: \#(request.headers.first(name: .authorization) ?? "")"}]}"#
            : body
        return Response(status: status, body: .init(string: answer))
    }
    let logs = CapturedLogs()
    var sendingApp: Application?
    var failure: (any Error)?
    do {
        try await stubApp.server.start(address: .hostname("127.0.0.1", port: 0))
        let port = try #require(stubApp.http.server.shared.localAddress?.port)
        let stub = SendGridStub(app: stubApp, recorder: recorder, logs: logs, port: port)
        let app = try await Application.make(
            .testing,
            logger: Logger(label: "cumulus.mail.sendgrid-test") { _ in SendGridLogHandler(logs: logs) })
        sendingApp = app
        app.cumulus.mail.defaultFrom = defaultFrom
        app.cumulus.mail.delivery = stub.delivery(
            apiKey: apiKey, sandbox: sandbox, timeoutMilliseconds: timeoutMilliseconds)
        try await test(app, stub)
    } catch {
        failure = error
    }
    // Both apps shut down whatever threw, the test or either shutdown: the
    // test's error wins, then the first shutdown error.
    do {
        try await sendingApp?.asyncShutdown()
    } catch {
        failure = failure ?? error
    }
    await stubApp.server.shutdown()
    do {
        try await stubApp.asyncShutdown()
    } catch {
        failure = failure ?? error
    }
    if let failure { throw failure }
}
