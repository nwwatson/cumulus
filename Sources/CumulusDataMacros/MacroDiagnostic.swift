import SwiftDiagnostics

/// Every error `@Model` and `@Embedded` report. Each is anchored at the
/// offending syntax so the compiler shows it on the user's own line, and
/// the macro emits no extension after reporting one.
struct MacroDiagnostic: DiagnosticMessage {
    let message: String
    let diagnosticID: MessageID
    var severity: DiagnosticSeverity { .error }

    private init(_ id: String, _ message: String) {
        self.message = message
        self.diagnosticID = MessageID(domain: "CumulusData", id: id)
    }

    /// The macro is attached to a class, enum, actor or extension.
    static func notAStruct(_ macro: String) -> MacroDiagnostic {
        MacroDiagnostic("notAStruct", "'@\(macro)' can only be applied to a struct")
    }

    /// `@Model(name)` with anything but a plain string literal.
    static let collectionNotALiteral = MacroDiagnostic(
        "collectionNotALiteral", "'@Model' needs its collection name as a string literal")

    /// `@Model` on a struct without a stored instance property
    /// `id: ObjectID` (also spelled `CumulusData.ObjectID`, and which may
    /// carry a default): none declared, `id` computed or `static`, or `id`
    /// of another type (`String`, `ObjectId`, `ObjectID?`).
    static func missingID(_ typeName: String) -> MacroDiagnostic {
        MacroDiagnostic(
            "missingID", "'@Model' struct '\(typeName)' needs a stored property 'id: ObjectID'")
    }

    /// A stored property whose type the macro cannot read from the syntax.
    static func unreadableProperty(_ name: String, macro: String) -> MacroDiagnostic {
        MacroDiagnostic(
            "unreadableProperty",
            "stored property '\(name)' needs a type annotation or a literal initializer '@\(macro)' can read")
    }

    /// One declaration with several bindings (`var a, b: Int`): the macro
    /// reads one stored property per declaration.
    static func multipleBindings(_ names: [String], macro: String) -> MacroDiagnostic {
        let list = names.map { "'\($0)'" }.joined(separator: ", ")
        return MacroDiagnostic(
            "multipleBindings",
            "'@\(macro)' reads one stored property per declaration; declare \(list) separately")
    }

    /// A `let` with an initializer: it cannot be assigned in `init(from:)`.
    static func letWithDefault(_ name: String, macro: String) -> MacroDiagnostic {
        MacroDiagnostic(
            "letWithDefault",
            "stored property '\(name)' is a 'let' with a default value, which '@\(macro)' cannot decode; declare it with 'var'"
        )
    }

    /// A member named `readonlyFields` in a `@Model` struct body that is not
    /// a `static var` or `static let` annotated `[PartialKeyPath<Self>]` or
    /// `[PartialKeyPath<T>]` (ADR 0062 §2). Swift 6 refuses the `static let`
    /// on concurrency grounds, so the message names `static var` only.
    static func readonlyFieldsSpelling(_ typeName: String) -> MacroDiagnostic {
        MacroDiagnostic(
            "readonlyFieldsSpelling",
            "'readonlyFields' must be declared as 'static var readonlyFields: [PartialKeyPath<\(typeName)>]'; '@Model' cannot check any other spelling against the 'Model' requirement"
        )
    }
}
