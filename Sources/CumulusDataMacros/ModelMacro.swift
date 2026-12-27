import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// `@Model("collection")`: conforms a struct to `CumulusData.Model` in an
/// extension, so the struct's memberwise initializer survives (ADR 0013).
struct ModelMacro: ExtensionMacro {
    static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard let structDecl = declaration.as(StructDeclSyntax.self) else {
            context.diagnose(Diagnostic(node: node, message: MacroDiagnostic.notAStruct("Model")))
            return []
        }
        guard let collection = collectionLiteral(node) else {
            context.diagnose(Diagnostic(node: node, message: MacroDiagnostic.collectionNotALiteral))
            return []
        }
        let properties = StoredProperties(of: structDecl, macro: "Model", in: context)
        if !properties.hasObjectID && !properties.reportedNames.contains("id") {
            context.diagnose(
                Diagnostic(node: structDecl.name, message: MacroDiagnostic.missingID(structDecl.name.text)))
        }
        // Checked even when another diagnostic fired, so all are reported.
        let readonly = readonlyFields(of: structDecl, type: type, in: context)
        guard !properties.reportedAny, properties.hasObjectID, readonly != .refused else { return [] }

        let typeName = type.trimmedDescription
        var members = [
            "\(properties.access)static var collection: String {\n    \(collection)\n}",
            properties.codingKeys(idKey: "_id"),
            properties.initFromDecoder(idKey: "_id", in: context),
            properties.encodeToEncoder,
            properties.fieldKeyPaths(type: typeName, idKey: "_id"),
            properties.fieldPath(type: typeName, idKey: "_id"),
        ]
        members += properties.fieldDefaults(type: typeName, idKey: "_id")
        if readonly == .absent {
            members.append(
                "\(properties.access)static var readonlyFields: [PartialKeyPath<\(typeName)>] {\n    []\n}")
        }
        // The instance twin makes an instance `readonlyFields` in a
        // same-module extension a redeclaration error too, so it cannot be
        // silently ignored (ADR 0062 §1). Emitted whenever the static member
        // is settled, by the body or by the macro.
        members.append(
            "@available(*, unavailable, message: \"declare 'static var readonlyFields: [PartialKeyPath<\(typeName)>]' in the struct body\")\n\(properties.access)var readonlyFields: Never {\n    fatalError()\n}"
        )
        if let stamper = properties.stampTimestamps { members.append(stamper) }
        // The compiler passes `protocols` empty when the struct already
        // declares `Model`; a second conformance would be a redundant one.
        let conformance = protocols.isEmpty ? "" : ": CumulusData.Model"
        return [extensionDecl("extension \(typeName)\(conformance) {\n\(extensionBody(members))\n}")]
    }

    /// How the struct body settles `readonlyFields` (ADR 0062).
    private enum ReadonlyFields {
        /// Nothing named `readonlyFields`: the macro emits the empty list
        /// and the unavailable instance twin.
        case absent
        /// Declared with an accepted spelling: the macro emits only the
        /// unavailable instance twin.
        case declared
        /// Some member of that name is spelled otherwise and was reported.
        case refused
    }

    /// Classifies the struct body's members named `readonlyFields`,
    /// reporting each one that is not a `static var`/`static let` annotated
    /// `[PartialKeyPath<R>]` (also `Array<…>`, with optional `Swift.`
    /// prefixes), where `R` is `Self`, the struct's name or its full type
    /// name. The check is syntactic and exact: it accepts only spellings
    /// certain to satisfy the requirement. It is not what makes a miss
    /// impossible — with no default on `Model`, an accepted declaration that
    /// does not satisfy the requirement fails to conform — but it puts the
    /// error on the developer's own line with the remedy.
    private static func readonlyFields(
        of structDecl: StructDeclSyntax, type: some TypeSyntaxProtocol,
        in context: some MacroExpansionContext
    ) -> ReadonlyFields {
        let name = "readonlyFields"
        let roots = ["Self", structDecl.name.text, type.trimmedDescription.filter { !$0.isWhitespace }]
        var accepted: Set<String> = []
        for root in roots {
            for element in ["PartialKeyPath<\(root)>", "Swift.PartialKeyPath<\(root)>"] {
                accepted.formUnion(["[\(element)]", "Array<\(element)>", "Swift.Array<\(element)>"])
            }
        }
        let diagnostic = MacroDiagnostic.readonlyFieldsSpelling(structDecl.name.text)

        var result = ReadonlyFields.absent
        for member in structDecl.memberBlock.members {
            if let variable = member.decl.as(VariableDeclSyntax.self) {
                let isStatic = variable.modifiers.contains { $0.name.tokenKind == .keyword(.static) }
                for binding in variable.bindings
                where stripBackticks(binding.pattern.trimmedDescription) == name {
                    let annotation = binding.typeAnnotation?.type.trimmedDescription.filter {
                        !$0.isWhitespace
                    }
                    if isStatic, let annotation, accepted.contains(annotation) {
                        if result == .absent { result = .declared }
                    } else {
                        context.diagnose(Diagnostic(node: binding.pattern, message: diagnostic))
                        result = .refused
                    }
                }
            } else if let named = member.decl.asProtocol(NamedDeclSyntax.self),
                stripBackticks(named.name.text) == name
            {
                context.diagnose(Diagnostic(node: named.name, message: diagnostic))
                result = .refused
            }
        }
        return result
    }

    /// `` `readonlyFields` `` → `readonlyFields`; a name without backticks
    /// is unchanged.
    private static func stripBackticks(_ name: String) -> String {
        name.hasPrefix("`") && name.hasSuffix("`") && name.count >= 2
            ? String(name.dropFirst().dropLast()) : name
    }

    /// The single string-literal argument, as written; `nil` for anything
    /// else, including a literal with interpolation.
    private static func collectionLiteral(_ node: AttributeSyntax) -> String? {
        guard let arguments = node.arguments?.as(LabeledExprListSyntax.self), arguments.count == 1,
            let argument = arguments.first, argument.label == nil,
            let literal = argument.expression.as(StringLiteralExprSyntax.self),
            literal.segments.allSatisfy({ $0.is(StringSegmentSyntax.self) })
        else { return nil }
        return literal.trimmedDescription
    }
}
