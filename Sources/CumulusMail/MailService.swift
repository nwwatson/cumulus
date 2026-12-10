import CumulusCore
import CumulusQueue
import Vapor

/// The application's mail settings: how mail is delivered and who sends it.
/// Reached as `app.cumulus.mail` and `req.mail`.
///
/// Rails analogue: `config.action_mailer` (`delivery_method`) plus
/// `ApplicationMailer`'s `default from:`.
///
/// ```swift
/// // configure.swift
/// app.cumulus.mail.defaultFrom = EmailAddress(Environment.get("MAIL_FROM") ?? "noreply@localhost")
/// ```
public struct MailService: Sendable {
    /// The application these settings belong to.
    package let application: Application

    /// How mail leaves the app. Defaults to ``LogDelivery`` (`.log`), which
    /// logs each mail and sends nothing.
    ///
    /// Outside development and testing, an app with a ``defaultFrom`` refuses
    /// to boot while this is `.log`, with
    /// ``MailConfigurationError/logDelivery(environment:)``, except
    /// `App assets build` (ADR 0052). Set a delivery that sends, such as
    /// `.sendGrid(apiKey:)`, for every such environment.
    ///
    /// Rails analogue: `config.action_mailer.delivery_method`.
    public var delivery: any MailDelivery {
        get { application.storage[MailDeliveryKey.self] ?? .log }
        nonmutating set { application.storage[MailDeliveryKey.self] = newValue }
    }

    /// The sender of every mail. `nil` until the app sets it, and
    /// `deliverNow(on:)` refuses with ``MailDeliveryError/noSender`` without
    /// one (ADR 0043 decision 1).
    ///
    /// Setting a sender also registers the job behind `deliverLater(on:)`,
    /// registers `cumulus_jobs` with `db prepare`, and makes `App serve` run
    /// the job workers that send queued mail. Set it in `configure(_:)`, not
    /// later, so every process of the app knows the job; setting `nil`
    /// registers nothing.
    ///
    /// With a sender set at boot, every environment other than development
    /// and testing refuses to boot while ``delivery`` is `.log`
    /// (``MailConfigurationError/logDelivery(environment:)``, ADR 0052). An
    /// app that sends no mail leaves this unset and boots with `.log`.
    ///
    /// Rails analogue: `default from:`.
    public var defaultFrom: EmailAddress? {
        get { application.storage[DefaultFromKey.self] }
        nonmutating set {
            application.storage[DefaultFromKey.self] = newValue
            if newValue != nil {
                application.cumulus.queue.registerFrameworkJob(DeliverMailJob.self)
                installLogDeliveryBootHandler()
            }
        }
    }
}

extension Application.Cumulus {
    /// The application's mail settings (see ``MailService``).
    ///
    /// Rails analogue: `config.action_mailer`.
    public var mail: MailService {
        MailService(application: application)
    }
}

extension Request {
    /// The application's mail settings, as `app.cumulus.mail`; what a
    /// controller hands to `deliverNow(on:)`.
    public var mail: MailService {
        application.cumulus.mail
    }
}

private struct MailDeliveryKey: StorageKey {
    typealias Value = any MailDelivery
}

private struct DefaultFromKey: StorageKey {
    typealias Value = EmailAddress
}
