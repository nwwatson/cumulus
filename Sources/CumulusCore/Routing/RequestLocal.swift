/// A value scoped to one request: set by a before filter, read by the action
/// and the template it renders.
///
/// Rails analogue: an attribute of `ActiveSupport::CurrentAttributes`
/// (`Current.site`). It diverges deliberately: Swift has no runtime
/// metaprogramming, and a wrapper-style `@RequestLocal static var` does not
/// compile in Swift 6 mode, so each local is a `static let` and is read and
/// written through ``value`` (ADR 0010 §4):
///
/// ```swift
/// enum Current {
///     static let site = RequestLocal<SiteContext>()
/// }
///
/// // in a BeforeFilter:  Current.site.value = SiteContext(name: "Prose")
/// // in a template:      { Current.site.value.name }
/// ```
///
/// It is a class because its identity is the storage key: a `static let`
/// makes exactly one per process. Reading a value outside a ``RequestScope``,
/// or before anything set it, traps with a message naming the declaration
/// site — `fatalError` rather than `preconditionFailure` so the message
/// survives `-O`.
public final class RequestLocal<Value: Sendable>: Sendable {
    let file: String
    let line: Int

    /// Declares a request local; the defaults capture the declaration site
    /// for the trap messages.
    public init(file: String = #fileID, line: Int = #line) {
        self.file = file
        self.line = line
    }

    /// The value for the current request. Traps outside a scope, and on read
    /// before a filter set it.
    public var value: Value {
        get {
            guard let box = RequestScope.current else { fatalError(unscopedMessage("read")) }
            guard let stored = box.values.withLock({ $0[ObjectIdentifier(self)] }) else {
                fatalError(unsetMessage)
            }
            // Only `Value` is ever stored under this instance's identity (see `set`).
            return stored as! Value
        }
        set {
            guard let box = RequestScope.current else { fatalError(unscopedMessage("set")) }
            box.values.withLock { $0[ObjectIdentifier(self)] = newValue }
        }
    }

    func unscopedMessage(_ verb: String) -> String {
        "RequestLocal<\(Value.self)> declared at \(file):\(line) was \(verb) outside a request scope; "
            + "only before filters, the action and the render it returns run inside one — "
            + "wrap other callers in RequestScope.run"
    }

    var unsetMessage: String {
        "RequestLocal<\(Value.self)> declared at \(file):\(line) was read before anything set it; "
            + "set .value in a BeforeFilter on the route's Group"
    }
}
