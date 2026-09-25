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
        let scanned = StoredProperties(of: structDecl, macro: "Model", in: context)
        let hasID = structDecl.memberBlock.members.contains { member in
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                !variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }),
                variable.bindings.count == 1, let binding = variable.bindings.first
            else { return false }
            return binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "id"
                && binding.typeAnnotation?.type.trimmedDescription == "ObjectID"
                && binding.initializer == nil && binding.accessorBlock == nil
        }
        if !hasID {
            context.diagnose(
                Diagnostic(node: structDecl.name, message: MacroDiagnostic.missingID(structDecl.name.text)))
        }
        guard let properties = scanned, hasID else { return [] }

        let typeName = type.trimmedDescription
        let members = [
            "\(properties.access)static var collection: String {\n    \(collection)\n}",
            properties.codingKeys(idKey: "_id"),
            properties.initFromDecoder,
            properties.encodeToEncoder,
            properties.fieldPath(type: typeName, idKey: "_id"),
        ]
        return [extensionDecl("extension \(typeName): CumulusData.Model {\n\(extensionBody(members))\n}")]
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
