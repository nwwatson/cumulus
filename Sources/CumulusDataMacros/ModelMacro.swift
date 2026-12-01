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
        guard !properties.reportedAny, properties.hasObjectID else { return [] }

        let typeName = type.trimmedDescription
        var members = [
            "\(properties.access)static var collection: String {\n    \(collection)\n}",
            properties.codingKeys(idKey: "_id"),
            properties.initFromDecoder(idKey: "_id", in: context),
            properties.encodeToEncoder,
            properties.fieldPath(type: typeName, idKey: "_id"),
        ]
        if let stamper = properties.stampTimestamps { members.append(stamper) }
        // The compiler passes `protocols` empty when the struct already
        // declares `Model`; a second conformance would be a redundant one.
        let conformance = protocols.isEmpty ? "" : ": CumulusData.Model"
        return [extensionDecl("extension \(typeName)\(conformance) {\n\(extensionBody(members))\n}")]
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
