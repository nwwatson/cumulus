import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// `@Embedded`: conforms a struct to `CumulusData.Embedded` — `@Model`'s
/// Codable and `fieldPath(_:)` minus the collection and the `_id` rename,
/// plus the `fieldKeyPaths` a parent composes with (ADR 0013 §6).
struct EmbeddedMacro: ExtensionMacro {
    static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard let structDecl = declaration.as(StructDeclSyntax.self) else {
            context.diagnose(Diagnostic(node: node, message: MacroDiagnostic.notAStruct("Embedded")))
            return []
        }
        guard let properties = StoredProperties(of: structDecl, macro: "Embedded", in: context) else {
            return []
        }
        let typeName = type.trimmedDescription
        let members = [
            properties.codingKeys(idKey: nil),
            properties.initFromDecoder,
            properties.encodeToEncoder,
            properties.fieldKeyPaths(type: typeName),
            properties.fieldPath(type: typeName, idKey: nil),
        ]
        return [extensionDecl("extension \(typeName): CumulusData.Embedded {\n\(extensionBody(members))\n}")]
    }
}
