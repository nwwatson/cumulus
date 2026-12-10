import CumulusCore
import CumulusQueue
import Vapor

extension Mail {
    /// Stores this mail as a job and returns; a worker sends it with
    /// ``deliverNow(on:)`` as soon as one is free, retrying a failure the
    /// provider may recover from (ADR 0042 decision 6).
    ///
    /// ```swift
    /// try await subscriberMailer.confirmation(subscriber, token: token).deliverLater(on: req.queue)
    /// ```
    ///
    /// Rails analogue: `deliver_later`, which runs `ActionMailer::MailDeliveryJob`.
    /// It diverges where Swift cannot rebuild a mail from a mailer's name and
    /// arguments: the rendered mail is stored, so the message shows the data as
    /// of enqueue, not as of delivery. Delivery is at least once, so a mail can
    /// be sent twice. A stored mail is data at rest: the recipient, subject and
    /// body (and any token in them) stay in `cumulus_jobs` until sent, and in a
    /// failed job after that.
    ///
    /// The app needs no registration of its own, but it must set
    /// `app.cumulus.mail.defaultFrom` in `configure(_:)`: that registers the
    /// job and starts the workers under `App serve`. Without a sender this
    /// throws ``MailDeliveryError/noSender``, storing nothing. A recipient,
    /// subject or ``listUnsubscribe`` holding a control character other than
    /// tab throws ``MailDeliveryError/unsafeHeaderValue(field:)`` here, storing
    /// nothing (ADR 0043 decision 2); the sender is checked at delivery.
    /// `rejected`, `noSender` and `unsafeHeaderValue` at delivery fail the job
    /// without retry; the other delivery errors are retried with the queue's
    /// backoff. In a test, `performEnqueued()` delivers it.
    ///
    /// A mailer that declines returns `nil`, and optional chaining enqueues
    /// nothing:
    ///
    /// ```swift
    /// try await digestMailer.digest(subscriber, posts: posts)?.deliverLater(on: req.queue)
    /// ```
    public func deliverLater(on queue: JobQueue) async throws {
        // Registration stays after the sender is cleared, so check both; and
        // check the type, since an app job may claim the stored name.
        guard queue.application.cumulus.mail.defaultFrom != nil,
            let registered = queue.registeredType(named: DeliverMailJob.name),
            ObjectIdentifier(registered) == ObjectIdentifier(DeliverMailJob.self)
        else {
            throw MailDeliveryError.noSender
        }
        try checkHeaderValues(from: nil)
        try await queue.enqueue(DeliverMailJob(mail: self))
    }
}
