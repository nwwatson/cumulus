import CumulusView
import Foundation
import Vapor

extension Request {
    /// The messages for the *next* rendered page.
    ///
    /// Rails analogue: `flash` in a controller. Set it in a filter or an
    /// action that redirects:
    ///
    /// ```swift
    /// req.flash.alert = "Please sign in to continue."
    /// throw Abort.redirect(to: Routes.adminSession.newPath())
    /// ```
    ///
    /// A page rendered in this same request does not show it (use
    /// `render(page, notice:, alert:)` for that) and does not delete it.
    /// Reading it returns what this request has set, never the message that
    /// arrived; templates read that as `context.flash`. It is stored in a
    /// signed cookie named `flash` with no expiry date (ADR 0029 decision 2).
    ///
    /// When `app.cumulus.secrets.configure()` was not called, setting it
    /// logs an error and stores nothing.
    public var flash: FlashMessages {
        get { storage[PendingFlashKey.self] ?? FlashMessages() }
        set {
            guard case .ready = application.cumulus.secrets.state else {
                logger.error("flash was not sent: call try app.cumulus.secrets.configure() in configure")
                return
            }
            storage[PendingFlashKey.self] = newValue
        }
    }

    /// The flash the browser sent, verified; empty when there is none or it
    /// does not verify. This request's writes are not included.
    var incomingFlash: FlashMessages {
        guard let json = signedCookies.incoming(FlashCookie.name) else { return FlashMessages() }
        return FlashCookie.decode(json)
    }

    /// Marks the incoming flash as shown, so the response deletes it.
    func consumeFlash() {
        storage[FlashConsumedKey.self] = true
    }

    /// Whether a rendered page showed the incoming flash.
    var flashConsumed: Bool {
        storage[FlashConsumedKey.self] ?? false
    }
}

/// The flash cookie's name and JSON shape.
enum FlashCookie {
    static let name = "flash"

    private struct Payload: Codable {
        var notice: String?
        var alert: String?
    }

    static func encode(_ flash: FlashMessages) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(Payload(notice: flash.notice, alert: flash.alert))) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    static func decode(_ json: String) -> FlashMessages {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: Data(json.utf8)) else {
            return FlashMessages()
        }
        return FlashMessages(notice: payload.notice, alert: payload.alert)
    }
}

private struct PendingFlashKey: StorageKey {
    typealias Value = FlashMessages
}

private struct FlashConsumedKey: StorageKey {
    typealias Value = Bool
}
