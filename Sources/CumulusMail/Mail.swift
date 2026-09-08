import CumulusView

public struct EmailAddress: Sendable, Equatable {
    public let address: String
    public let name: String?

    public init(_ address: String, name: String? = nil) {
        self.address = address
        self.name = name
    }
}

public struct MailMessage: Sendable {
    public var from: EmailAddress
    public var to: [EmailAddress]
    public var subject: String
    public var html: String
    public var text: String?

    public init(from: EmailAddress, to: [EmailAddress], subject: String, html: String, text: String? = nil) {
        self.from = from
        self.to = to
        self.subject = subject
        self.html = html
        self.text = text
    }
}

/// Delivery is pluggable: SendGrid HTTP in production; file/log in dev/test.
public protocol MailDelivery: Sendable {
    func deliver(_ message: MailMessage) async throws
}
