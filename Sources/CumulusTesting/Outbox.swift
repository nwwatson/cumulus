import CumulusCore
import CumulusMail
import Synchronization
import Vapor

extension MailService {
    /// Replaces the delivery with an in-memory ``Outbox`` for this
    /// application, and returns it. A test sends mail as the app does and
    /// reads it back from the outbox.
    ///
    /// Rails analogue: `ActionMailer::Base.deliveries` with
    /// `delivery_method = :test`. It diverges on purpose: the outbox is a
    /// value the test holds, one per application, so parallel tests never
    /// share it. A second call replaces the first outbox, which stops
    /// receiving. Mail sent with `deliverLater` appears after the test
    /// drains the queue.
    ///
    /// ```swift
    /// let outbox = app.cumulus.mail.recording()
    /// // ... POST the subscription form ...
    /// let sent = try #require(outbox.last(to: "reader@example.com"))
    /// try await browser.get(try #require(sent.linkPaths.first))
    /// ```
    @discardableResult
    public func recording() -> Outbox {
        let outbox = Outbox()
        delivery = OutboxDelivery(outbox: outbox, application: application)
        return outbox
    }
}

/// The mail an application delivered since ``MailService/recording()``, in
/// delivery order. Safe to read while tasks deliver.
public final class Outbox: Sendable {
    private let sent = Mutex<[SentMail]>([])

    init() {}

    /// Every mail delivered, oldest first.
    public var all: [SentMail] {
        sent.withLock { $0 }
    }

    /// The newest mail whose recipient's address is exactly `address`, or
    /// `nil`. The comparison is exact string equality: a different-case
    /// address does not match.
    public func last(to address: String) -> SentMail? {
        sent.withLock { $0.last { $0.mail.to.address == address } }
    }

    func append(_ mail: SentMail) {
        sent.withLock { $0.append(mail) }
    }
}

/// One delivered mail, as the app sent it.
public struct SentMail: Sendable {
    /// The mail, as delivered.
    public let mail: Mail

    /// The sender it was delivered from.
    public let from: EmailAddress

    /// The links in the HTML part that are on `app.cumulus.baseURL`, as path
    /// and query, in document order: `/subscriber_session?token=abc`. A test
    /// hands one to `TestBrowser`. Empty when the mail has none, so
    /// `sent.linkPaths.first { $0.hasPrefix("/subscriber_session") }` is `nil`
    /// for a mail without that link.
    ///
    /// It reads quoted, lower-case `href` attributes of the HTML part, with
    /// the character references the template compiler writes decoded and any
    /// `#fragment` dropped. It is not an HTML parser: an unquoted value or
    /// `HREF=` is not read, and an `href` inside a comment is. The text part
    /// is not read. The base URL is read when the mail is delivered (ADR 0045).
    public let linkPaths: [String]

    init(mail: Mail, from: EmailAddress, linkPaths: [String]) {
        self.mail = mail
        self.from = from
        self.linkPaths = linkPaths
    }

    /// The path-and-query form of each `href` in `html` that is on `origin`.
    static func linkPaths(in html: String, origin: String) -> [String] {
        let bytes = Array(html.utf8)
        let marker = Array("href=".utf8)
        var paths: [String] = []
        var index = 0
        while index + marker.count < bytes.count {
            guard bytes[index..<index + marker.count].elementsEqual(marker),
                index > 0, isSpace(bytes[index - 1])
            else {
                index += 1
                continue
            }
            let quote = bytes[index + marker.count]
            guard quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") else {
                index += 1
                continue
            }
            let start = index + marker.count + 1
            guard let end = bytes[start...].firstIndex(of: quote) else { break }
            let value = TestBrowser.decodeReferences(
                Substring(String(decoding: bytes[start..<end], as: UTF8.self)))
            if let path = path(of: value, origin: origin) { paths.append(path) }
            index = end + 1
        }
        return paths
    }

    /// `value` as path and query when it is `origin`, or `origin` followed by
    /// `/` or `?`. A bare prefix test would accept
    /// `http://localhost:8080.evil.example/x`.
    private static func path(of value: String, origin: String) -> String? {
        var rest: Substring
        if value == origin {
            rest = "/"
        } else if value.hasPrefix(origin + "/") {
            rest = value.dropFirst(origin.count)
        } else if value.hasPrefix(origin + "?") {
            rest = "/" + value.dropFirst(origin.count)
        } else {
            return nil
        }
        if let hash = rest.firstIndex(of: "#") { rest = rest[..<hash] }
        return String(rest)
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C
    }
}

/// Records each mail in an ``Outbox``.
struct OutboxDelivery: MailDelivery {
    let outbox: Outbox

    /// Read for `app.cumulus.baseURL` at delivery. The application's storage
    /// holds this delivery and this delivery holds the application, a cycle
    /// that `Application.shutdown()` and `asyncShutdown()` break: both clear
    /// the storage.
    let application: Application

    func deliver(_ mail: Mail, from: EmailAddress, client: any Client, logger: Logger)
        async throws(MailDeliveryError)
    {
        let origin = application.cumulus.baseURL.origin
        outbox.append(
            SentMail(
                mail: mail, from: from, linkPaths: SentMail.linkPaths(in: mail.html, origin: origin)))
    }
}
