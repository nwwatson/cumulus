/// Why `app.cumulus.database.connect()` refused to produce a ``Database``.
/// Rails analogue: `ActiveRecord::ConnectionNotEstablished` and
/// `ActiveRecord::DatabaseConfigurations::InvalidConfigurationError`.
///
/// Every URL carried here is already redacted — host, port and database
/// only, never credentials or query parameters — so a message is safe to
/// log or print at boot.
public enum DatabaseError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The environment requires `variable` (`MONGO_URL`) and it is unset or
    /// empty. Every environment except `development` and `testing` requires
    /// it.
    case missingURL(variable: String, environment: String)

    /// The URL could not be parsed, or names no database. `reason` describes
    /// the problem without echoing the URL, which may hold a password.
    case invalidURL(reason: String)

    /// `connect()` was already called on this application; a second call
    /// would open a second pool. `url` is the connected (redacted) URL.
    case alreadyConnected(url: String)

    /// The server at `url` (redacted) could not be reached or refused the
    /// handshake; `reason` is the driver's description of the failure.
    ///
    /// Boot makes one connection attempt. A refused port or an unknown host
    /// fails at once; an unroutable host fails after NIO's 10-second
    /// connect timeout. There is no retry loop at boot.
    case unreachable(url: String, reason: String)

    public var description: String {
        switch self {
        case .missingURL(let variable, let environment):
            return
                "\(variable) is not set; the \(environment) environment requires it "
                + "(e.g. \(variable)=mongodb://host:27017/<database>)"
        case .invalidURL(let reason):
            return "invalid MongoDB URL: \(reason)"
        case .alreadyConnected(let url):
            return
                "app.cumulus.database.connect() was already called (connected to \(url)); "
                + "connect once, in configure(_:)"
        case .unreachable(let url, let reason):
            return "could not connect to MongoDB at \(url): \(reason)"
        }
    }
}
