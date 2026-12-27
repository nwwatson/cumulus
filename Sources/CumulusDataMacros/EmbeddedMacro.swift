import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// `@Embedded`: conforms a struct to `CumulusData.Embedded` — `@Model`'s
/// Codable and `fieldPath(_:)` minus the collection and the `_id` rename,
/// plus the `fieldKeyPaths` a parent composes with (ADR 0013 §6) and the
/// `fieldDefaults` it reads (ADR 0102 §2).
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
        let properties = StoredProperties(of: structDecl, macro: "Embedded", in: context)
        guard !properties.reportedAny else { return [] }
        let typeName = type.trimmedDescription
        let members: [String] =
            [
                properties.codingKeys(idKey: nil),
                properties.initFromDecoder(idKey: nil, in: context),
                properties.encodeToEncoder,
                properties.fieldKeyPaths(type: typeName, idKey: nil),
                properties.fieldPath(type: typeName, idKey: nil),
            ] + properties.fieldDefaults(type: typeName, idKey: nil)
        // The compiler passes `protocols` empty when the struct already
        // declares `Embedded`; a second conformance would be a redundant one.
        let conformance = protocols.isEmpty ? "" : ": CumulusData.Embedded"
        return [extensionDecl("extension \(typeName)\(conformance) {\n\(extensionBody(members))\n}")]
    }
}
