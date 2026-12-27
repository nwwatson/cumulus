/// A query that Cumulus did not send, because one of its KeyPaths names no
/// field MongoDB could look at (ADR 0111). It is thrown where the query runs
/// (`all(on:)`, `count(on:)`, `updateAll`, …), not where it is built, so the
/// mistake fails that request or job and not the server.
///
/// ```swift
/// try await Post.sort(\.readingMinutes).all(on: db)   // a computed property: throws
/// ```
///
/// Rails analogue: `ActiveRecord::StatementInvalid` ("no such column"), also
/// raised when the relation runs. The divergence: a misspelt field does not
/// compile, so only a property that exists and is not queryable gets here,
/// and it is found before anything is sent.
///
/// `create` and `save` throw it too, when a validation rule or `errors.add`
/// names such a field (ADR 0112).
public struct UnqueryableField<M: Model>: Error, Sendable, Equatable, CustomStringConvertible {
    /// Why a KeyPath cannot be used.
    public enum Reason: Sendable, Hashable {
        /// It is a computed property, or a path into an array element or
        /// through an optional value (ADR 0013 §2, ADR 0021).
        case notStored
        /// It is an ``EncryptedString``, whose ciphertext matches nothing
        /// (ADR 0073 decision 6).
        case encrypted
    }

    /// The KeyPath as Swift prints it. Swift names a computed property only
    /// where it can find the program's symbols; elsewhere it prints
    /// `<computed 0x… (Int)>`, with the property's type.
    public let keyPath: String
    public let reason: Reason

    package init(keyPath: String, reason: Reason) {
        self.keyPath = keyPath
        self.reason = reason
    }

    /// Names the model and the KeyPath, and says what is wrong.
    public var description: String {
        switch reason {
        case .notStored:
            "\(M.self) has no stored field for \(keyPath). A computed property, a path into an array "
                + "element and a path through an optional value cannot be queried."
        case .encrypted:
            "\(keyPath) is an EncryptedString: it cannot be queried, sorted, updated, indexed or validated "
                + "by KeyPath, because its ciphertext matches nothing. Only create and save write it."
        }
    }
}
