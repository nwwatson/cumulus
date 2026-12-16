import CumulusMail
import Foundation
import Testing
import Vapor

/// Sends `mail` through `app`'s delivery and returns what it threw, or `nil`.
private func sendError(_ mail: Mail, on app: Application) async -> MailDeliveryError? {
    do {
        try await mail.deliverNow(on: app.cumulus.mail)
        return nil
    } catch {
        return error
    }
}

/// SendGrid's error body shape, as its v3 API answers a refused request.
private let sendGridErrorBody =
    #"{"errors":[{"message":"The from address does not match a verified Sender Identity.","field":"from","help":null}]}"#

/// Headers SendGrid's v3 Mail Send reference says may not be set through
/// the `headers` object.
private let sendGridReservedHeaders: Set<String> = [
    "x-sg-id", "x-sg-eid", "received", "dkim-signature", "content-type",
    "content-transfer-encoding", "to", "from", "subject", "reply-to", "cc", "bcc",
]

@Suite("SendGrid delivery")
struct SendGridDeliveryTests {
    @Test func sendGridBodyMatchesSchema() async throws {
        try await withSendGrid { app, stub in
            let subject = #"Say "hi" \ to Zoë ✓"#
            let mail = greeting(name: "Ada Lovelace", subject: subject)
            try await mail.deliverNow(on: app.cumulus.mail)

            let requests = await stub.requests
            #expect(requests.count == 1)
            let request = try #require(requests.first)
            #expect(request.method == "POST")
            #expect(request.path == "/v3/mail/send")
            #expect(request.authorization == "Bearer SG.test-key")
            #expect(request.contentType?.hasPrefix("application/json") == true)

            let json = try request.json()
            let from = try #require(json["from"] as? [String: Any])
            #expect(from["email"] as? String == "news@example.com")
            #expect(from["name"] as? String == "Example News")

            let personalizations = try #require(json["personalizations"] as? [[String: Any]])
            #expect(personalizations.count == 1)
            let to = try #require(personalizations.first?["to"] as? [[String: Any]])
            #expect(to.count == 1)
            #expect(to.first?["email"] as? String == "reader@example.com")
            #expect(to.first?["name"] as? String == "Ada Lovelace")

            #expect(json["subject"] as? String == subject)

            let content = try #require(json["content"] as? [[String: Any]])
            #expect(content.map { $0["type"] as? String } == ["text/plain", "text/html"])
            #expect(content.map { $0["value"] as? String } == [mail.text, mail.html])

            let tracking = try #require(json["tracking_settings"] as? [String: Any])
            let click = try #require(tracking["click_tracking"] as? [String: Any])
            let open = try #require(tracking["open_tracking"] as? [String: Any])
            #expect(click["enable"] as? Bool == false)
            #expect(click["enable_text"] as? Bool == false)
            #expect(open["enable"] as? Bool == false)

            #expect(json["custom_args"] == nil)
            #expect(json["mail_settings"] == nil)
            #expect(json["headers"] == nil)
        }
    }

    /// A mail with no metadata and no tracking sends the body it sent before
    /// ADR 0078: the same keys and values at every level, and no `custom_args`.
    /// Not a byte comparison: `JSONEncoder`'s key order varies between two
    /// requests in one process, so the body is compared in sorted-key form.
    /// Green before ADR 0078's change.
    @Test func emptyMailBodyIsUnchanged() async throws {
        try await withSendGrid { app, stub in
            try await greeting().deliverNow(on: app.cumulus.mail)

            let request = try #require(await stub.requests.first)
            let object = try JSONSerialization.jsonObject(with: request.body)
            let canonical = try JSONSerialization.data(
                withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
            #expect(
                String(decoding: canonical, as: UTF8.self)
                    == #"{"content":[{"type":"text/plain","value":"Hello, Ada!\n"},{"type":"text/html","value":"<html><body><p>Hello, Ada!</p></body></html>"}],"from":{"email":"news@example.com","name":"Example News"},"personalizations":[{"to":[{"email":"reader@example.com"}]}],"subject":"Hello","tracking_settings":{"click_tracking":{"enable":false,"enable_text":false},"open_tracking":{"enable":false}}}"#
            )
            #expect(!String(decoding: request.body, as: UTF8.self).contains("custom_args"))
        }
    }

    @Test func metadataIsSentAsCustomArgs() async throws {
        try await withSendGrid { app, stub in
            let metadata = [
                "newsletter_id": "65f0a1b2c3d4e5f6a7b8c9d0",
                "subscriber_id": "65f1a1b2c3d4e5f6a7b8c9d0",
                "note": "Zoë \"q\"\r\nx",
            ]
            var mail = greeting()
            mail.metadata = metadata
            try await mail.deliverNow(on: app.cumulus.mail)

            let json = try #require(await stub.requests.first).json()
            let personalizations = try #require(json["personalizations"] as? [[String: Any]])
            #expect(personalizations.count == 1)
            #expect(personalizations[0]["custom_args"] as? [String: String] == metadata)
            #expect(Set(personalizations[0].keys) == ["to", "custom_args"])
            #expect(json["custom_args"] == nil)
        }
    }

    @Test(arguments: [[], [MailTracking.opens], [MailTracking.clicks], [MailTracking.opens, .clicks]])
    func trackingFollowsTheMail(options: [MailTracking]) async throws {
        let tracking = MailTracking(options)
        try await withSendGrid { app, stub in
            var mail = greeting()
            mail.tracking = tracking
            try await mail.deliverNow(on: app.cumulus.mail)

            let json = try #require(await stub.requests.first).json()
            let settings = try #require(json["tracking_settings"] as? [String: Any])
            let click = try #require(settings["click_tracking"] as? [String: Any])
            let open = try #require(settings["open_tracking"] as? [String: Any])
            #expect(open["enable"] as? Bool == tracking.contains(.opens))
            #expect(click["enable"] as? Bool == tracking.contains(.clicks))
            #expect(click["enable_text"] as? Bool == false)
            #expect(Set(click.keys) == ["enable", "enable_text"])
        }
    }

    @Test func defaultBaseURLIsSendGrid() {
        let delivery = SendGridDelivery.sendGrid(apiKey: "SG.test-key")
        #expect(delivery.baseURL == "https://api.sendgrid.com")
        #expect(delivery.timeoutMilliseconds == 30_000)
    }

    @Test func namesAreOmittedWhenAbsent() async throws {
        try await withSendGrid(defaultFrom: EmailAddress("news@example.com")) { app, stub in
            try await greeting().deliverNow(on: app.cumulus.mail)

            let json = try #require(await stub.requests.first).json()
            let from = try #require(json["from"] as? [String: Any])
            #expect(Set(from.keys) == ["email"])
            let personalizations = try #require(json["personalizations"] as? [[String: Any]])
            let to = try #require(personalizations.first?["to"] as? [[String: Any]])
            #expect(Set(try #require(to.first).keys) == ["email"])
        }
    }

    @Test func listUnsubscribeHeadersAreSent() async throws {
        try await withSendGrid { app, stub in
            let url = "https://example.com/unsubscribe?token=abc"
            try await greeting(listUnsubscribe: url).deliverNow(on: app.cumulus.mail)

            let json = try #require(await stub.requests.first).json()
            let headers = try #require(json["headers"] as? [String: String])
            #expect(
                headers == [
                    "List-Unsubscribe": "<\(url)>",
                    "List-Unsubscribe-Post": "List-Unsubscribe=One-Click",
                ])
            for name in headers.keys {
                #expect(!sendGridReservedHeaders.contains(name.lowercased()))
            }
        }
    }

    @Test func emptyTextPartIsOmitted() async throws {
        try await withSendGrid { app, stub in
            var mail = greeting()
            mail.text = ""
            try await mail.deliverNow(on: app.cumulus.mail)

            let json = try #require(await stub.requests.first).json()
            let content = try #require(json["content"] as? [[String: Any]])
            #expect(content.map { $0["type"] as? String } == ["text/html"])
            #expect(content.first?["value"] as? String == mail.html)
        }
    }

    @Test func sandboxSetsMailSettings() async throws {
        try await withSendGrid(status: .ok, sandbox: true) { app, stub in
            try await greeting().deliverNow(on: app.cumulus.mail)

            let json = try #require(await stub.requests.first).json()
            let settings = try #require(json["mail_settings"] as? [String: Any])
            let sandbox = try #require(settings["sandbox_mode"] as? [String: Any])
            #expect(sandbox["enable"] as? Bool == true)
        }
    }

    @Test(arguments: [200, 202])
    func acceptedStatusesSucceed(status: Int) async throws {
        try await withSendGrid(status: HTTPStatus(statusCode: status)) { app, stub in
            try await greeting().deliverNow(on: app.cumulus.mail)
            #expect(await stub.requests.count == 1)
        }
    }

    @Test(arguments: [429, 500, 502, 503, 504])
    func busyStatusesAreUnavailable(status: Int) async throws {
        try await withSendGrid(status: HTTPStatus(statusCode: status)) { app, _ in
            await #expect(throws: MailDeliveryError.unavailable(status: status)) {
                try await greeting().deliverNow(on: app.cumulus.mail)
            }
        }
    }

    @Test(arguments: [400, 401, 403, 404, 413])
    func refusedStatusesAreRejected(status: Int) async throws {
        try await withSendGrid(status: HTTPStatus(statusCode: status), body: sendGridErrorBody) {
            app, _ in
            let error = await sendError(greeting(), on: app)
            #expect(error == .rejected(status: status, body: sendGridErrorBody))
            #expect(
                error?.description.contains(
                    "The from address does not match a verified Sender Identity.") == true)
        }
    }

    @Test func connectionFailureIsTransport() async throws {
        try await withSendGrid(timeoutMilliseconds: 500) { app, stub in
            await stub.stop()
            let error = await sendError(greeting(), on: app)
            guard case .transport = error else {
                Issue.record("expected .transport, got \(String(describing: error))")
                return
            }
        }
    }

    @Test func timeoutIsTransport() async throws {
        try await withSendGrid(delay: .seconds(3), timeoutMilliseconds: 300) { app, _ in
            let clock = ContinuousClock()
            let start = clock.now
            let error = await sendError(greeting(), on: app)
            let elapsed = clock.now - start
            guard case .transport = error else {
                Issue.record("expected .transport, got \(String(describing: error))")
                return
            }
            #expect(elapsed < .seconds(2))
        }
    }

    @Test func apiKeyIsRedacted() async throws {
        let key = "SG.distinctive-Secret-Key-7f3a9c"
        var logLines: [String] = []

        // (a) A 401 whose body echoes the Authorization header.
        try await withSendGrid(status: .unauthorized, echoAuthorization: true, apiKey: key) {
            app, stub in
            let error = try #require(await sendError(greeting(), on: app))
            guard case .rejected(let status, let body) = error else {
                Issue.record("expected .rejected, got \(error)")
                return
            }
            #expect(status == 401)
            #expect(body.contains("[redacted]"))
            for text in [error.description, String(describing: error), String(reflecting: error)] {
                #expect(!text.contains(key))
            }
            logLines += stub.logs.lines
        }

        // (b) A 500, a closed port and a deadline.
        try await withSendGrid(status: .internalServerError, apiKey: key) { app, stub in
            let error = try #require(await sendError(greeting(), on: app))
            #expect(!String(reflecting: error).contains(key))
            logLines += stub.logs.lines
        }
        try await withSendGrid(apiKey: key, timeoutMilliseconds: 500) { app, stub in
            await stub.stop()
            let error = try #require(await sendError(greeting(), on: app))
            #expect(!String(reflecting: error).contains(key))
            logLines += stub.logs.lines
        }
        try await withSendGrid(delay: .seconds(3), apiKey: key, timeoutMilliseconds: 300) {
            app, stub in
            let error = try #require(await sendError(greeting(), on: app))
            #expect(!String(reflecting: error).contains(key))
            logLines += stub.logs.lines
        }

        // (c) A key with a trailing line break is refused before any request.
        try await withSendGrid(apiKey: key + "\n") { app, stub in
            let error = try #require(await sendError(greeting(), on: app))
            guard case .transport = error else {
                Issue.record("expected .transport, got \(error)")
                return
            }
            #expect(!error.description.contains(key))
            #expect(!String(reflecting: error).contains(key))
            #expect(await stub.requests.isEmpty)
            logLines += stub.logs.lines
        }

        // (d) The delivery's own descriptions.
        let delivery = SendGridDelivery.sendGrid(apiKey: key, sandbox: true)
        var dumped = ""
        dump(delivery, to: &dumped)
        for text in [String(describing: delivery), String(reflecting: delivery), "\(delivery)", dumped] {
            #expect(!text.contains(key))
            #expect(text.contains("[redacted]"))
        }

        // (e) A successful send, then every log line recorded at .trace.
        try await withSendGrid(apiKey: key) { app, stub in
            try await greeting().deliverNow(on: app.cumulus.mail)
            #expect(await stub.requests.first?.authorization == "Bearer \(key)")
            logLines += stub.logs.lines
        }
        #expect(!logLines.isEmpty)
        for line in logLines {
            #expect(!line.contains(key))
        }
    }

    @Test func nothingIsSentWhenDeliverNowRefuses() async throws {
        try await withSendGrid(defaultFrom: nil) { app, stub in
            #expect(await sendError(greeting(), on: app) == .noSender)
            #expect(await stub.requests.isEmpty)
        }
        try await withSendGrid { app, stub in
            let mail = greeting(to: "reader@example.com\r\nBcc: victim@example.com")
            #expect(await sendError(mail, on: app) == .unsafeHeaderValue(field: .toAddress))
            #expect(await stub.requests.isEmpty)
        }
    }
}

@Suite("SendGrid live")
struct SendGridLiveTests {
    /// Sends one mail to the real SendGrid in sandbox mode, which validates
    /// it and delivers nothing. Opt in with `CUMULUS_SENDGRID_LIVE=1`,
    /// `SENDGRID_API_KEY`, `CUMULUS_SENDGRID_LIVE_TO` and
    /// `CUMULUS_SENDGRID_LIVE_FROM` (a verified sender).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CUMULUS_SENDGRID_LIVE"] == "1"))
    func sandboxMessageIsAccepted() async throws {
        let environment = ProcessInfo.processInfo.environment
        let key = try #require(environment["SENDGRID_API_KEY"], "SENDGRID_API_KEY is not set")
        let to = try #require(
            environment["CUMULUS_SENDGRID_LIVE_TO"], "CUMULUS_SENDGRID_LIVE_TO is not set")
        let from = try #require(
            environment["CUMULUS_SENDGRID_LIVE_FROM"], "CUMULUS_SENDGRID_LIVE_FROM is not set")

        let app = try await Application.make(.testing)
        do {
            app.cumulus.mail.defaultFrom = EmailAddress(from)
            app.cumulus.mail.delivery = .sendGrid(apiKey: key, sandbox: true)
            try await greeting(to: to).deliverNow(on: app.cumulus.mail)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}
