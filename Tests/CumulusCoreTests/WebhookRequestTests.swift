import CumulusTesting
import Foundation
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: - The ADR's app code, test-local (ADR 0072 decision 6)

/// The two verifiers, as prose-swift stores them. App code in the ADR, copied
/// here; it is not framework API.
struct WebhookSignatures: Sendable {
    var stripe: WebhookSignature
    var sendGrid: WebhookSignature
}

struct WebhookSignaturesKey: StorageKey {
    typealias Value = WebhookSignatures
}

extension Application {
    var webhookSignatures: WebhookSignatures {
        get {
            guard let value = storage[WebhookSignaturesKey.self] else {
                preconditionFailure("configureWebhooks(_:) was not called in configure(_:)")
            }
            return value
        }
        set { storage[WebhookSignaturesKey.self] = newValue }
    }
}

/// ADR 0072's `configureWebhooks(_:environment:)`, as prose-swift writes it.
func configureWebhooks(
    _ app: Application, environment: (String) -> String? = { Environment.get($0) }
) throws {
    let stripeSecret = environment("STRIPE_WEBHOOK_SECRET")
    let sendGridKey = environment("SENDGRID_WEBHOOK_VERIFICATION_KEY")
    let webhooks = WebhookSignatures(
        stripe: .stripe(secret: stripeSecret),
        sendGrid: try .sendGrid(publicKey: sendGridKey))
    for (name, signature) in [
        ("STRIPE_WEBHOOK_SECRET", webhooks.stripe), ("SENDGRID_WEBHOOK_VERIFICATION_KEY", webhooks.sendGrid),
    ]
    where !signature.isConfigured {
        app.logger.warning("\(name) is not set; its webhook refuses every event")
    }
    app.webhookSignatures = webhooks
}

// MARK: - Routes and controller

/// The bodies the actions received, so a test can see the action ran and
/// got the exact bytes.
final class WebhookBodies: Sendable {
    private let received = Mutex<[Data]>([])

    func append(_ body: Data) {
        received.withLock { $0.append(body) }
    }

    var all: [Data] {
        received.withLock { $0 }
    }
}

struct WebhookBodiesKey: StorageKey {
    typealias Value = WebhookBodies
}

/// The ADR's two actions, reduced to recording the verified body. Not
/// private, and returning the concrete `HTTPStatus` (#194).
struct WebhookTestsController: Controller {
    func stripe(_ req: Request) async throws -> HTTPStatus {
        let body = try req.verifiedWebhookBody(req.application.webhookSignatures.stripe)
        req.application.storage[WebhookBodiesKey.self]?.append(body)
        return .ok
    }

    func sendGrid(_ req: Request) async throws -> HTTPStatus {
        let body = try req.verifiedWebhookBody(req.application.webhookSignatures.sendGrid)
        req.application.storage[WebhookBodiesKey.self]?.append(body)
        return .ok
    }
}

/// `Vapor.Routes` makes a bare `Routes` or `Group` ambiguous in this file.
enum WebhookTestRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(formToken: .skip) {
            PostRoute("webhooks/stripe", WebhookTestsController.stripe)
            PostRoute("webhooks/sendgrid", WebhookTestsController.sendGrid)
        }
    }
}

private let requestStripeSecret = "whsec_request_test_441"
private let bodyMarker = "MARKER-441-never-logged"

/// An app with the webhook routes, `configureWebhooks` reading `environment`,
/// and a logger recording into `logs`.
private func withWebhookApp(
    environment: [String: String], logs: WebhookLogRecorder,
    _ test: (Application, WebhookBodies) async throws -> Void
) async throws {
    let app = try await Application.make(
        .testingApp, logger: Logger(label: "cumulus.webhooks.test") { _ in WebhookLogHandler(recorder: logs) }
    )
    let bodies = WebhookBodies()
    do {
        app.storage[WebhookBodiesKey.self] = bodies
        try configureWebhooks(app, environment: { environment[$0] })
        try app.cumulus.secrets.configure(reading: productionSecret)
        try app.cumulus.routes(WebhookTestRoutes.self)
        logs.reset()
        try await test(app, bodies)
    } catch {
        try? await app.asyncShutdown()
        throw error
    }
    try await app.asyncShutdown()
}

private func environment(sendGridKey: P256.Signing.PrivateKey) -> [String: String] {
    [
        "STRIPE_WEBHOOK_SECRET": requestStripeSecret,
        "SENDGRID_WEBHOOK_VERIFICATION_KEY": sendGridKey.publicKey.derRepresentation.base64EncodedString(),
    ]
}

private let eventBody = Data(#"{"id":"evt_request","note":"Café — \#(bodyMarker)"}"#.utf8 + [0x0D, 0x0A])

@Suite("Webhook requests (ADR 0072)")
struct WebhookRequestTests {
    @Test(
        "through PostRoute in Group(formToken: .skip): unsigned is the verifier's refusal, signed reaches the action"
    )
    func signedWebhookThroughPostRoute() async throws {
        let key = P256.Signing.PrivateKey()
        let logs = WebhookLogRecorder()
        try await withWebhookApp(environment: environment(sendGridKey: key), logs: logs) { app, bodies in
            let tester = try app.testing()

            // Unsigned, with a body and no cookie: the verifier answers, not
            // the form-token check (which would be a 422).
            for (path, status) in [
                ("webhooks/stripe", HTTPStatus.badRequest), ("webhooks/sendgrid", .unauthorized),
            ] {
                logs.reset()
                try await tester.test(
                    .POST, path, headers: ["Content-Type": "application/json"],
                    body: ByteBuffer(data: eventBody)
                ) { response in
                    #expect(response.status == status)
                }
                #expect(logs.refusals.count == 1)
                #expect(!logs.lines.contains { $0.message.contains("form token check failed") })
            }
            #expect(bodies.all.isEmpty)

            // Signed: the action runs and sees the exact bytes, whatever the
            // content type.
            for contentType in ["application/json", nil, "application/x-www-form-urlencoded"] as [String?] {
                var stripeHeaders: HTTPHeaders = [
                    "Stripe-Signature": WebhookTestSignature.stripe(
                        body: eventBody, secret: requestStripeSecret)
                ]
                var sendGridHeaders = try WebhookTestSignature.sendGrid(body: eventBody, privateKey: key)
                if let contentType {
                    stripeHeaders.add(name: .contentType, value: contentType)
                    sendGridHeaders.add(name: .contentType, value: contentType)
                }
                for (path, headers) in [
                    ("webhooks/stripe", stripeHeaders), ("webhooks/sendgrid", sendGridHeaders),
                ] {
                    try await tester.test(.POST, path, headers: headers, body: ByteBuffer(data: eventBody)) {
                        response in
                        #expect(response.status == .ok, "\(path) \(contentType ?? "no Content-Type")")
                    }
                    #expect(bodies.all.last == eventBody)
                }
            }
            #expect(bodies.all.count == 6)

            // One changed byte is refused.
            var changed = eventBody
            changed[changed.startIndex + 3] ^= 0x01
            let stripeHeaders: HTTPHeaders = [
                "Stripe-Signature": WebhookTestSignature.stripe(body: eventBody, secret: requestStripeSecret),
                "Content-Type": "application/json",
            ]
            let sendGridHeaders = try WebhookTestSignature.sendGrid(body: eventBody, privateKey: key)
            try await tester.test(
                .POST, "webhooks/stripe", headers: stripeHeaders, body: ByteBuffer(data: changed)
            ) {
                #expect($0.status == .badRequest)
            }
            try await tester.test(
                .POST, "webhooks/sendgrid", headers: sendGridHeaders, body: ByteBuffer(data: changed)
            ) {
                #expect($0.status == .unauthorized)
            }
            #expect(bodies.all.count == 6)
        }
    }

    /// One refusal of ``refusalBodyAndLogs()``.
    struct RefusalRow: Sendable {
        let name: String
        let path: String
        let configured: Bool
        let status: HTTPStatus
        let scheme: String
        let cause: String
        let headers: @Sendable (P256.Signing.PrivateKey) throws -> HTTPHeaders
    }

    static let refusalRows: [RefusalRow] = [
        RefusalRow(
            name: "stripe: missing header", path: "webhooks/stripe", configured: true, status: .badRequest,
            scheme: "stripe", cause: #"missingHeader("Stripe-Signature")"#, headers: { _ in [:] }),
        RefusalRow(
            name: "stripe: bad signature", path: "webhooks/stripe", configured: true, status: .badRequest,
            scheme: "stripe", cause: "signatureMismatch",
            headers: { _ in
                [
                    "Stripe-Signature": WebhookTestSignature.stripe(
                        body: eventBody, secret: "whsec_someone_else")
                ]
            }),
        RefusalRow(
            name: "stripe: malformed t", path: "webhooks/stripe", configured: true, status: .badRequest,
            scheme: "stripe", cause: #"malformedHeader("t is missing or not a number")"#,
            headers: { _ in
                let signed = WebhookTestSignature.stripe(body: eventBody, secret: requestStripeSecret)
                return ["Stripe-Signature": signed.replacingOccurrences(of: "t=", with: "t=x")]
            }),
        RefusalRow(
            name: "stripe: unconfigured", path: "webhooks/stripe", configured: false, status: .badRequest,
            scheme: "stripe", cause: "notConfigured",
            headers: { _ in
                [
                    "Stripe-Signature": WebhookTestSignature.stripe(
                        body: eventBody, secret: requestStripeSecret)
                ]
            }),
        RefusalRow(
            name: "stripe: stale t", path: "webhooks/stripe", configured: true, status: .badRequest,
            scheme: "stripe", cause: "timestampOutsideTolerance",
            headers: { _ in
                [
                    "Stripe-Signature": WebhookTestSignature.stripe(
                        body: eventBody, secret: requestStripeSecret, at: Date().addingTimeInterval(-1_000))
                ]
            }),
        RefusalRow(
            name: "sendGrid: missing header", path: "webhooks/sendgrid", configured: true,
            status: .unauthorized,
            scheme: "sendGrid", cause: #"missingHeader("X-Twilio-Email-Event-Webhook-Signature")"#,
            headers: { _ in [:] }),
        RefusalRow(
            name: "sendGrid: signature is not DER", path: "webhooks/sendgrid", configured: true,
            status: .unauthorized, scheme: "sendGrid", cause: #"malformedHeader("signature is not DER")"#,
            headers: { _ in
                [
                    "X-Twilio-Email-Event-Webhook-Signature": Data("not-a-der-signature-441".utf8)
                        .base64EncodedString(),
                    "X-Twilio-Email-Event-Webhook-Timestamp": "1765843200",
                ]
            }),
        RefusalRow(
            name: "sendGrid: bad signature", path: "webhooks/sendgrid", configured: true,
            status: .unauthorized,
            scheme: "sendGrid", cause: "signatureMismatch",
            headers: { _ in
                try WebhookTestSignature.sendGrid(body: eventBody, privateKey: P256.Signing.PrivateKey())
            }),
        RefusalRow(
            name: "sendGrid: unconfigured", path: "webhooks/sendgrid", configured: false,
            status: .unauthorized,
            scheme: "sendGrid", cause: "notConfigured",
            headers: { key in try WebhookTestSignature.sendGrid(body: eventBody, privateKey: key) }),
    ]

    @Test(
        "a refusal's body holds only the reason phrase; its one log line names scheme and cause, never a secret"
    )
    func refusalBodyAndLogs() async throws {
        let key = P256.Signing.PrivateKey()
        let publicKey = key.publicKey.derRepresentation.base64EncodedString()
        for row in Self.refusalRows {
            let logs = WebhookLogRecorder()
            let env = row.configured ? environment(sendGridKey: key) : [:]
            try await withWebhookApp(environment: env, logs: logs) { app, bodies in
                for accept in [nil, "application/json"] as [String?] {
                    logs.reset()
                    var headers = try row.headers(key)
                    headers.add(name: .contentType, value: "application/json")
                    if let accept { headers.add(name: .accept, value: accept) }
                    let secretValues =
                        [requestStripeSecret, publicKey, bodyMarker]
                        + headers.compactMap { header -> String? in
                            switch header.name.lowercased() {
                            case "stripe-signature":
                                return header.value.components(separatedBy: "v1=").last
                            case signatureHeaderName.lowercased():
                                return header.value
                            default:
                                return nil
                            }
                        }
                    try await app.testing().test(
                        .POST, row.path, headers: headers, body: ByteBuffer(data: eventBody)
                    ) {
                        response in
                        #expect(response.status == row.status, "\(row.name)")
                        let text = response.body.string
                        #expect(text.contains(row.status.reasonPhrase), "\(row.name): \(text)")
                        for leak in [
                            "signature", "Signature", row.cause, "Stripe-Signature", "X-Twilio", "Mismatch",
                        ] {
                            #expect(!text.contains(leak), "\(row.name) \(accept ?? "default"): \(text)")
                        }
                    }
                    let refusals = logs.refusals
                    #expect(refusals.count == 1, "\(row.name)")
                    #expect(refusals.first?.level == .warning)
                    #expect(refusals.first?.metadata["scheme"] == row.scheme)
                    #expect(refusals.first?.metadata["cause"] == row.cause)
                    for line in logs.lines {
                        for secret in secretValues where !secret.isEmpty {
                            #expect(
                                !line.allText.contains(secret), "\(row.name) logged a secret: \(line.allText)"
                            )
                        }
                    }
                }
                #expect(bodies.all.isEmpty)
            }
        }
    }

    @Test("an unconfigured route refuses a correctly signed request and the action never runs")
    func unconfiguredRouteRefusesSignedRequest() async throws {
        let key = P256.Signing.PrivateKey()
        let logs = WebhookLogRecorder()
        try await withWebhookApp(environment: [:], logs: logs) { app, bodies in
            let stripeHeaders: HTTPHeaders = [
                "Stripe-Signature": WebhookTestSignature.stripe(body: eventBody, secret: requestStripeSecret)
            ]
            try await app.testing().test(
                .POST, "webhooks/stripe", headers: stripeHeaders, body: ByteBuffer(data: eventBody)
            ) {
                #expect($0.status == .badRequest)
            }
            try await app.testing().test(
                .POST, "webhooks/sendgrid",
                headers: try WebhookTestSignature.sendGrid(body: eventBody, privateKey: key),
                body: ByteBuffer(data: eventBody)
            ) {
                #expect($0.status == .unauthorized)
            }
            #expect(bodies.all.isEmpty)
            #expect(logs.refusals.map { $0.metadata["cause"] } == ["notConfigured", "notConfigured"])
        }
    }
}

private let signatureHeaderName = "X-Twilio-Email-Event-Webhook-Signature"
