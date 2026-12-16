import Vapor

/// Sends each mail as one POST to SendGrid's v3 Mail Send API,
/// `https://api.sendgrid.com/v3/mail/send` (ADR 0042 decision 7). Reached as
/// `.sendGrid(apiKey:sandbox:)`.
///
/// Rails analogue: `sendgrid-ruby` behind Action Mailer's `delivery_method`.
///
/// ```swift
/// // configure.swift
/// if app.environment == .production {
///     guard let key = Environment.get("SENDGRID_API_KEY") else {
///         throw ConfigurationMissing(name: "SENDGRID_API_KEY")
///     }
///     app.cumulus.mail.delivery = .sendGrid(apiKey: key)
/// }
/// ```
///
/// The request goes through the application's Vapor `Client`, with
/// `Authorization: Bearer <apiKey>` and a 30-second deadline for the whole
/// request. Its JSON body carries one personalization with the one
/// recipient and, when ``Mail/metadata`` is not empty, its pairs as
/// `custom_args`; the sender, the subject, the `text/plain` part (omitted when
/// it is empty, which SendGrid refuses) then the `text/html` part, the
/// `List-Unsubscribe` pair when ``Mail/listUnsubscribe`` is set, and
/// `tracking_settings`: open tracking on when ``Mail/tracking`` holds
/// `.opens`, click tracking on when it holds `.clicks`. Tracking follows the
/// mail and is off by default. The text part's links are never rewritten
/// (`enable_text` is always `false`); click tracking rewrites every HTML link
/// through SendGrid's domain, so leave it off for sign-in links. Values are
/// sent verbatim; JSON escaping is the only encoding (ADR 0043).
///
/// Outcomes:
/// - a 2xx returns (SendGrid answers 202, or 200 in sandbox mode);
/// - a 429 or 5xx throws ``MailDeliveryError/unavailable(status:)``;
/// - any other status throws ``MailDeliveryError/rejected(status:body:)``
///   with SendGrid's response body (its `{"errors":[…]}` JSON) verbatim;
/// - no response (a refused connection, the deadline) throws
///   ``MailDeliveryError/transport(_:)``, as does an API key holding a
///   control character such as a trailing line break, before any request.
///
/// The API key is never logged and never appears in an error or in this
/// value's description: every occurrence of the key, as configured, is
/// replaced with `[redacted]`. A transformed key (base64, URL-encoded) is not
/// recognised; nothing on this path transforms it.
public struct SendGridDelivery: MailDelivery {
    let apiKey: String
    let sandbox: Bool

    /// Tests only: where `/v3/mail/send` is appended.
    package var baseURL: String = "https://api.sendgrid.com"

    /// Tests only: the deadline for the whole request, in milliseconds. A
    /// number, because `TimeAmount` cannot be named through `import Vapor`.
    package var timeoutMilliseconds: Int64 = 30_000

    init(apiKey: String, sandbox: Bool) {
        self.apiKey = apiKey
        self.sandbox = sandbox
    }

    public func deliver(_ mail: Mail, from: EmailAddress, client: any Client, logger: Logger)
        async throws(MailDeliveryError)
    {
        // A key the HTTP client refuses as a header value comes back inside
        // its error with the control character escaped, where a substring
        // replacement cannot find it. Refuse it before any request.
        guard !Mail.isUnsafe(apiKey) else {
            throw .transport(
                "the SendGrid API key holds a control character such as a line break; "
                    + "check SENDGRID_API_KEY")
        }
        let body = SendGridRequest(mail: mail, from: from, sandbox: sandbox)
        let response: ClientResponse
        do {
            response = try await client.post(URI(string: baseURL + "/v3/mail/send")) { request in
                request.headers.bearerAuthorization = BearerAuthorization(token: apiKey)
                request.timeout = .milliseconds(timeoutMilliseconds)
                try request.content.encode(body, as: .json)
            }
        } catch {
            throw .transport(redacted(String(describing: error)))
        }
        let status = Int(response.status.code)
        switch status {
        case 200...299:
            return
        case 429, 500...599:
            throw .unavailable(status: status)
        default:
            let text = response.body.map { String(decoding: $0.readableBytesView, as: UTF8.self) } ?? ""
            throw .rejected(status: status, body: redacted(text))
        }
    }

    /// `text` with every occurrence of the API key replaced by `[redacted]`.
    private func redacted(_ text: String) -> String {
        guard !apiKey.isEmpty else { return text }
        return text.replacingOccurrences(of: apiKey, with: "[redacted]")
    }
}

extension SendGridDelivery: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// `SendGridDelivery(apiKey: [redacted], sandbox: false)`: never the key.
    public var description: String { "SendGridDelivery(apiKey: [redacted], sandbox: \(sandbox))" }

    /// The same as ``description``: never the key.
    public var debugDescription: String { description }

    /// What `dump` shows: the key redacted.
    public var customMirror: Mirror {
        Mirror(self, children: ["apiKey": "[redacted]", "sandbox": sandbox], displayStyle: .struct)
    }
}

extension MailDelivery where Self == SendGridDelivery {
    /// ``SendGridDelivery``: send through SendGrid's HTTP API with `apiKey`
    /// (read it from `SENDGRID_API_KEY` in `configure.swift`). With
    /// `sandbox: true` SendGrid validates each mail and delivers none.
    ///
    /// Rails analogue: `config.action_mailer.delivery_method = :sendgrid`.
    public static func sendGrid(apiKey: String, sandbox: Bool = false) -> SendGridDelivery {
        SendGridDelivery(apiKey: apiKey, sandbox: sandbox)
    }
}

// MARK: Request body (v3 Mail Send)

/// The JSON body of one `POST /v3/mail/send`.
private struct SendGridRequest: Encodable {
    var personalizations: [Personalization]
    var from: Address
    var subject: String
    var content: [Content]
    var headers: [String: String]?
    var trackingSettings: TrackingSettings
    var mailSettings: MailSettings?

    enum CodingKeys: String, CodingKey {
        case personalizations, from, subject, content, headers
        case trackingSettings = "tracking_settings"
        case mailSettings = "mail_settings"
    }

    init(mail: Mail, from: EmailAddress, sandbox: Bool) {
        personalizations = [
            Personalization(
                to: [Address(mail.to)], customArgs: mail.metadata.isEmpty ? nil : mail.metadata)
        ]
        self.from = Address(from)
        subject = mail.subject
        var content: [Content] = []
        if !mail.text.isEmpty { content.append(Content(type: "text/plain", value: mail.text)) }
        content.append(Content(type: "text/html", value: mail.html))
        self.content = content
        let pairs = mail.headers
        headers =
            pairs.isEmpty
            ? nil : Dictionary(pairs.map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
        trackingSettings = TrackingSettings(
            clickTracking: ClickTracking(enable: mail.tracking.contains(.clicks)),
            openTracking: Flag(enable: mail.tracking.contains(.opens)))
        mailSettings = sandbox ? MailSettings() : nil
    }

    struct Personalization: Encodable {
        var to: [Address]
        var customArgs: [String: String]?

        enum CodingKeys: String, CodingKey {
            case to
            case customArgs = "custom_args"
        }
    }

    struct Address: Encodable {
        var email: String
        var name: String?

        init(_ address: EmailAddress) {
            email = address.address
            name = address.name
        }
    }

    struct Content: Encodable {
        var type: String
        var value: String
    }

    struct TrackingSettings: Encodable {
        var clickTracking: ClickTracking
        var openTracking: Flag

        enum CodingKeys: String, CodingKey {
            case clickTracking = "click_tracking"
            case openTracking = "open_tracking"
        }
    }

    struct ClickTracking: Encodable {
        var enable: Bool
        var enableText = false

        enum CodingKeys: String, CodingKey {
            case enable
            case enableText = "enable_text"
        }
    }

    struct MailSettings: Encodable {
        var sandboxMode = Flag(enable: true)

        enum CodingKeys: String, CodingKey {
            case sandboxMode = "sandbox_mode"
        }
    }

    struct Flag: Encodable {
        var enable: Bool
    }
}
