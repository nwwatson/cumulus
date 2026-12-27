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
/// makes exactly one per process.
///
/// A local declared with a default reads as that default wherever nothing set
/// it, so a layout shared by every page can read it (ADR 0104):
///
/// ```swift
/// static let user = RequestLocal<User?>(default: nil)
/// ```
///
/// Without a default, reading a value outside a ``RequestScope``, or before
/// anything set it, ends the process with a message naming the declaration
/// site — `fatalError` rather than `preconditionFailure` so the message
/// survives `-O`. Setting any local outside a scope ends it too.
public final class RequestLocal<Value: Sendable>: Sendable {
    let file: String
    let line: Int
    /// What an unset local reads as; `none` when it was declared without a
    /// default. Two optionals deep for a `RequestLocal<User?>`, so a default
    /// of `nil` is not mistaken for no default.
    private let fallback: Value?

    /// Declares a request local; `file` and `line` capture the declaration
    /// site for the trap messages. Reading it before anything set it traps.
    public init(file: String = #fileID, line: Int = #line) {
        self.file = file
        self.line = line
        self.fallback = nil
    }

    /// Declares a request local that reads as `value` until something sets
    /// it, outside a request scope too, and so never traps on read. Rails
    /// analogue: `attribute :user, default: nil` (ADR 0104).
    public init(default value: Value, file: String = #fileID, line: Int = #line) {
        self.file = file
        self.line = line
        self.fallback = .some(value)
    }

    /// The value for the current request. Unset, it reads as the default;
    /// with no default, reading it traps, outside a scope or before a filter
    /// set it. Setting it outside a scope always traps.
    public var value: Value {
        get {
            guard let box = RequestScope.current else {
                if let fallback { return fallback }
                fatalError(unscopedMessage("read"))
            }
            guard let stored = box.values.withLock({ $0[ObjectIdentifier(self)] }) else {
                if let fallback { return fallback }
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
