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

    /// `@Model` on a struct without `id: ObjectID`.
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
}
