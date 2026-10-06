import Synchronization

/// The per-request scope every ``RequestLocal`` lives in.
///
/// Rails analogue: the reset boundary around `ActiveSupport::CurrentAttributes`
/// — Rails clears `Current` before and after each request; here the scope is
/// a `TaskLocal` binding, so it ends when `run` returns and concurrent
/// requests never share one (ADR 0010 §4).
///
/// The router opens one scope per request around the before filters, the
/// action and `encodeResponse(for:)`. Code that renders a template outside a
/// request (tests, later mailers) wraps the call in `RequestScope.run` itself.
public enum RequestScope {
    /// The values set in one scope, keyed by their ``RequestLocal``'s identity.
    final class Box: Sendable {
        let values = Mutex<[ObjectIdentifier: any Sendable]>([:])
    }

    @TaskLocal static var current: Box?

    /// Runs `body` inside a fresh scope, with no ``RequestLocal`` set.
    public static func run<T>(_ body: () async throws -> T) async rethrows -> T {
        try await $current.withValue(Box()) { try await body() }
    }

    /// Runs `body` inside a fresh scope, with no ``RequestLocal`` set.
    public static func run<T>(_ body: () throws -> T) rethrows -> T {
        try $current.withValue(Box()) { try body() }
    }
}
