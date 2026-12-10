import CumulusCore
import CumulusQueue
import Vapor

/// The queue job behind ``Mail/deliverLater(on:)``: one rendered mail,
/// stored under `Cumulus.DeliverMail` and sent with ``Mail/deliverNow(on:)``
/// by whichever worker claims it (ADR 0042 decision 6).
///
/// `package`, not app-facing: the framework registers it when the app sets
/// `app.cumulus.mail.defaultFrom`, so an app never lists it in
/// `app.cumulus.queue.jobs`. The stored name is written into every queued
/// mail and must not change; the Swift type may be renamed.
package struct DeliverMailJob: Job {
    package static var name: String { "Cumulus.DeliverMail" }

    /// The mail to send, as rendered at enqueue.
    package var mail: Mail

    package init(mail: Mail) {
        self.mail = mail
    }

    /// Sends the mail. A refusal no retry can fix (`rejected`, `noSender`,
    /// `unsafeHeaderValue`; ADR 0043 decision 5) is thrown as an
    /// ``UnretryableError``; every other delivery error is thrown unchanged
    /// and left to the queue's retry.
    package func perform(_ job: JobContext) async throws {
        do {
            try await mail.deliverNow(on: job.application.cumulus.mail)
        } catch {
            switch error {
            case .rejected, .noSender, .unsafeHeaderValue:
                throw UndeliverableMail(error: error)
            case .unavailable, .transport, .notWritten:
                throw error
            }
        }
    }
}

/// A delivery error no retry can fix, so the queue fails the job at once.
/// Internal: `MailDeliveryError` itself cannot be an `UnretryableError`,
/// because three of its cases are retried. Forwards the error's description,
/// which is what the queue stores as the job's `lastError` and which never
/// holds a header value (ADR 0043 decision 3).
struct UndeliverableMail: UnretryableError, CustomStringConvertible {
    let error: MailDeliveryError

    var description: String { error.description }
}
