import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// One stored property of a `@Model` or `@Embedded` struct, as read from
/// its declaration.
struct StoredProperty {
    /// The name as written, backticks included — what generated code spells.
    let name: String
    /// The name without backticks — the BSON key.
    let key: String
    /// The type to decode: the wrapped type when `isOptional`.
    let decodedType: String
    let isOptional: Bool
    let isArray: Bool
    /// The initializer expression, verbatim, when the property declares one.
    let defaultValue: String?
}

/// The code both macros generate from a struct's stored properties.
struct StoredProperties {
    let properties: [StoredProperty]

    /// `"public "`/`"package "` when the struct is, else `""` — every
    /// emitted member must match, or a public struct fails its public
    /// protocol requirements.
    let access: String

    /// Scans `structDecl`'s stored properties, reporting every one whose
    /// type cannot be read from the syntax; `nil` when any was reported.
    init?(of structDecl: StructDeclSyntax, macro: String, in context: some MacroExpansionContext) {
        var properties: [StoredProperty] = []
        var readable = true
        for member in structDecl.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                !variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) })
            else { continue }
            if variable.bindings.count > 1 {
                for binding in variable.bindings {
                    Self.reportUnreadable(binding, macro: macro, in: context)
                }
                readable = false
                continue
            }
            guard let binding = variable.bindings.first, !Self.isComputed(binding) else { continue }
            guard let property = Self.read(binding) else {
                Self.reportUnreadable(binding, macro: macro, in: context)
                readable = false
                continue
            }
            properties.append(property)
        }
        guard readable else { return nil }
        self.properties = properties
        self.access =
            structDecl.modifiers
            .first { [.keyword(.public), .keyword(.package)].contains($0.name.tokenKind) }
            .map { "\($0.name.text) " } ?? ""
    }

    /// A binding with a getter (or any accessor but `willSet`/`didSet`) is
    /// computed and not stored.
    private static func isComputed(_ binding: PatternBindingSyntax) -> Bool {
        switch binding.accessorBlock?.accessors {
        case nil: false
        case .getter: true
        case .accessors(let accessors):
            !accessors.allSatisfy {
                [.keyword(.willSet), .keyword(.didSet)].contains($0.accessorSpecifier.tokenKind)
            }
        }
    }

    private static func read(_ binding: PatternBindingSyntax) -> StoredProperty? {
        guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else { return nil }
        let name = pattern.identifier.text
        let key = name.hasPrefix("`") ? String(name.dropFirst().dropLast()) : name
        let defaultValue = binding.initializer?.value.trimmedDescription
        if let annotated = binding.typeAnnotation?.type {
            if annotated.is(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return nil }
            let wrapped = optionalWrappedType(annotated)
            let decoded = wrapped ?? annotated.trimmedDescription
            return StoredProperty(
                name: name, key: key, decodedType: decoded, isOptional: wrapped != nil,
                isArray: wrapped == nil && isArray(annotated), defaultValue: defaultValue)
        }
        guard let value = binding.initializer?.value, let inferred = literalType(value) else { return nil }
        return StoredProperty(
            name: name, key: key, decodedType: inferred, isOptional: false, isArray: false,
            defaultValue: defaultValue)
    }

    /// `T?` and `Optional<T>` → `T`; anything else → `nil`.
    private static func optionalWrappedType(_ type: TypeSyntax) -> String? {
        if let optional = type.as(OptionalTypeSyntax.self) {
            return optional.wrappedType.trimmedDescription
        }
        if let identifier = type.as(IdentifierTypeSyntax.self), identifier.name.text == "Optional",
            let arguments = identifier.genericArgumentClause?.arguments, arguments.count == 1,
            let argument = arguments.first
        {
            return argument.argument.trimmedDescription
        }
        return nil
    }

    /// `[T]` and `Array<T>`: stored, but not composed into paths.
    private static func isArray(_ type: TypeSyntax) -> Bool {
        if type.is(ArrayTypeSyntax.self) { return true }
        return type.as(IdentifierTypeSyntax.self)?.name.text == "Array"
    }

    /// The type of a literal initializer; `nil` for anything else (`-1`,
    /// `.draft`, `[]`, `Foo()` all need an annotation).
    private static func literalType(_ value: ExprSyntax) -> String? {
        if value.is(StringLiteralExprSyntax.self) { return "String" }
        if value.is(IntegerLiteralExprSyntax.self) { return "Int" }
        if value.is(FloatLiteralExprSyntax.self) { return "Double" }
        if value.is(BooleanLiteralExprSyntax.self) { return "Bool" }
        return nil
    }

    private static func reportUnreadable(
        _ binding: PatternBindingSyntax, macro: String, in context: some MacroExpansionContext
    ) {
        context.diagnose(
            Diagnostic(
                node: binding,
                message: MacroDiagnostic.unreadableProperty(binding.pattern.trimmedDescription, macro: macro))
        )
    }

    // MARK: Emitters

    /// `CodingKeys`; `idKey` renames a property called `id` (`@Model`'s
    /// `"_id"`).
    func codingKeys(idKey: String?) -> String {
        let cases = properties.map { property in
            if let idKey, property.key == "id" { return "\(property.name) = \"\(idKey)\"" }
            return property.name
        }
        return "\(access)enum CodingKeys: String, CodingKey {\n    case \(cases.joined(separator: ", "))\n}"
    }

    /// `init(from:)`: a declared default applies when the key is missing.
    var initFromDecoder: String {
        var lines = ["let c = try decoder.container(keyedBy: CodingKeys.self)"]
        for property in properties {
            let call =
                property.isOptional || property.defaultValue != nil ? "decodeIfPresent" : "decode"
            var line =
                "\(property.name) = try c.\(call)(\(property.decodedType).self, forKey: .\(property.name))"
            if let defaultValue = property.defaultValue { line += " ?? \(defaultValue)" }
            lines.append(line)
        }
        return block("\(access)init(from decoder: any Decoder) throws", lines)
    }

    /// `encode(to:)`: a `nil` optional leaves its key out, as synthesized
    /// `Encodable` does.
    var encodeToEncoder: String {
        var lines = ["var c = encoder.container(keyedBy: CodingKeys.self)"]
        for property in properties {
            let call = property.isOptional ? "encodeIfPresent" : "encode"
            lines.append("try c.\(call)(\(property.name), forKey: .\(property.name))")
        }
        return block("\(access)func encode(to encoder: any Encoder) throws", lines)
    }

    /// Properties a KeyPath may continue through into an `@Embedded` value:
    /// not optional (ADR 0013 §6), not an array.
    func composable(excludingID: Bool) -> [StoredProperty] {
        properties.filter { !$0.isOptional && !$0.isArray && !(excludingID && $0.key == "id") }
    }

    /// `fieldPath(_:)`: a direct comparison per stored property, then one
    /// composition attempt per composable property.
    func fieldPath(type: String, idKey: String?) -> String {
        var lines: [String] = []
        for property in properties {
            let path = property.key == "id" ? idKey ?? property.key : property.key
            lines += ["if keyPath == \\\(type).\(property.name) {", "    return \"\(path)\"", "}"]
        }
        for property in composable(excludingID: idKey != nil) {
            let arguments = "keyPath, through: \\\(type).\(property.name), prefix: \"\(property.key)\""
            lines += [
                "if let path = CumulusData._cumulusEmbeddedFieldPath(\(arguments)) {", "    return path", "}",
            ]
        }
        lines.append("return nil")
        return block(
            "\(access)static func fieldPath(_ keyPath: PartialKeyPath<\(type)>) -> CumulusData.FieldPath?",
            lines)
    }

    /// `@Embedded`'s `fieldKeyPaths`: every direct path, then every path
    /// composed through a nested `@Embedded` value.
    func fieldKeyPaths(type: String) -> String {
        let direct = "[" + properties.map { "\\\(type).\($0.name)" }.joined(separator: ", ") + "]"
        let composed = composable(excludingID: false)
        var lines: [String]
        if composed.isEmpty {
            lines = ["return \(direct)"]
        } else {
            lines = ["var paths: [PartialKeyPath<\(type)>] = \(direct)"]
            for property in composed {
                lines.append(
                    "paths += CumulusData._cumulusEmbeddedKeyPaths(through: \\\(type).\(property.name))")
            }
            lines.append("return paths")
        }
        return block("\(access)static var fieldKeyPaths: [PartialKeyPath<\(type)>]", lines)
    }

    /// `header { lines }`, each line indented one level.
    private func block(_ header: String, _ lines: [String]) -> String {
        "\(header) {\n" + lines.map { "    \($0)\n" }.joined() + "}"
    }
}

/// Parses the generated source of one extension.
func extensionDecl(_ source: String) -> ExtensionDeclSyntax {
    DeclSyntax(stringLiteral: source).cast(ExtensionDeclSyntax.self)
}

/// Indents each member by four spaces and separates them with blank lines.
func extensionBody(_ members: [String]) -> String {
    members.map { member in
        member.split(separator: "\n", omittingEmptySubsequences: false).map { "    \($0)" }
            .joined(separator: "\n")
    }.joined(separator: "\n\n")
}
