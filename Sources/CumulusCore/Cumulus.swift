import Vapor

/// Cumulus — a Rails-style full-stack layer on Vapor.
/// See docs/PRD.md for scope; docs/adr/ for the decisions behind it.
public enum Cumulus {
    public static let version = "0.0.1"
}

extension Application {
    /// The `app.cumulus` namespace: where each Cumulus subsystem hangs its
    /// application-level configuration (`app.cumulus.database` from
    /// CumulusData, ADR 0013 §10; `app.cumulus.routes(_:)`, ADR 0010;
    /// `app.cumulus.secrets`, ADR 0029; `app.cumulus.baseURL`, ADR 0042;
    /// `app.cumulus.streams`, ADR 0071; `app.cumulus.trustedProxies`, ADR 0070;
    /// `app.cumulus.attachments`, ADR 0069; `app.cumulus.assets`, ADR 0097;
    /// `app.cumulus.mail` from CumulusMail, ADR 0042).
    /// CumulusCore owns the namespace; other targets extend it. Rails
    /// analogue: `Rails.application.config`.
    ///
    /// Inside an `extension Application` body, bare `Cumulus` names this
    /// nested type; spell the top-level version enum `CumulusCore.Cumulus`
    /// there.
    public struct Cumulus: Sendable {
        /// The application this namespace configures.
        public let application: Application
    }

    /// Cumulus's per-application configuration namespace (see ``Cumulus``).
    public var cumulus: Cumulus {
        Cumulus(application: self)
    }
}
