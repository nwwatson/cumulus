import CumulusCore
import Vapor

/// Why the app refused to boot over its mail settings (ADR 0042 decision 7,
/// as narrowed by ADR 0052). Thrown at boot, so the server does not start.
///
/// Rails has no equivalent: `delivery_method` defaults to `:smtp`, and a
/// misconfigured server fails at send time.
public enum MailConfigurationError: Error, Equatable, CustomStringConvertible {
    /// `app.cumulus.mail.defaultFrom` is set and `app.cumulus.mail.delivery`
    /// is ``LogDelivery`` (`.log`) in `environment`, which is neither
    /// development nor testing.
    case logDelivery(environment: String)

    public var description: String {
        switch self {
        case .logDelivery(let environment):
            "app.cumulus.mail.delivery is .log in the \(environment) environment "
                + "and app.cumulus.mail.defaultFrom is set. "
                + "The log delivery sends nothing, and at info level it writes each mail's text part, "
                + "with any sign-in link in it, to the log. "
                + "In configure, set a delivery that sends, such as "
                + "app.cumulus.mail.delivery = .sendGrid(apiKey: key), "
                + "or leave app.cumulus.mail.defaultFrom unset if this app sends no mail."
        }
    }
}

extension MailService {
    /// Installs ``LogDeliveryBootHandler`` once per application. Called by the
    /// ``defaultFrom`` setter when it is given a sender.
    func installLogDeliveryBootHandler() {
        guard application.storage[LogDeliveryBootHandlerInstalledKey.self] != true else { return }
        application.storage[LogDeliveryBootHandlerInstalledKey.self] = true
        application.lifecycle.use(LogDeliveryBootHandler())
    }
}

/// Refuses to boot outside development and testing when the app has a sender
/// and its delivery is ``LogDelivery`` (ADR 0042 decision 7, narrowed by ADR
/// 0052), so no mail is reported sent while it is only logged. An app with no
/// sender boots: it cannot send (ADR 0043 decision 1). `App assets build` is
/// exempt, as for the base URL.
///
/// Only the sync `didBoot` is implemented: the async default forwards to it,
/// and `VaporTesting`'s `app.testing()` calls only the sync path.
struct LogDeliveryBootHandler: LifecycleHandler {
    func didBoot(_ application: Application) throws {
        let environment = application.environment
        guard environment != .development, environment != .testing,
            !AssetBootHandler.isAssetsCommand(environment.arguments),
            application.cumulus.mail.defaultFrom != nil,
            application.cumulus.mail.delivery is LogDelivery
        else { return }
        throw MailConfigurationError.logDelivery(environment: environment.name)
    }
}

private struct LogDeliveryBootHandlerInstalledKey: StorageKey {
    typealias Value = Bool
}
