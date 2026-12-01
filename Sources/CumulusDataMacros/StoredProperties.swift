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
    /// Declared with `let`: it cannot be assigned after initialization, so
    /// `stampTimestamps` leaves it alone.
    let isLet: Bool
    /// The initializer expression, verbatim, when the property declares one.
    let defaultValue: String?
    /// The identifier tokens (backticks stripped) of `defaultValue`, empty
    /// when the default was rewritten to `Self.<static>`. `init(from:)`
    /// renames its generated locals when a default mentions one.
    let defaultIdentifiers: Set<String>

    init(
        name: String, key: String, decodedType: String, isOptional: Bool, isArray: Bool,
        isLet: Bool = false, defaultValue: String?, defaultIdentifiers: Set<String> = []
    ) {
        self.name = name
        self.key = key
        self.decodedType = decodedType
        self.isOptional = isOptional
        self.isArray = isArray
        self.isLet = isLet
        self.defaultValue = defaultValue
        self.defaultIdentifiers = defaultIdentifiers
    }
}

/// The code both macros generate from a struct's stored properties.
struct StoredProperties {
    let properties: [StoredProperty]

    /// `"public "`/`"package "` when the struct is, else `""` — every
    /// emitted member must match, or a public struct fails its public
    /// protocol requirements.
    let access: String

    /// Whether the scan reported a diagnostic; the macro then emits nothing.
    let reportedAny: Bool

    /// The names (backticks stripped) of the bindings the scan reported, so
    /// `@Model` does not also say `id` is missing when it was refused for
    /// another reason.
    let reportedNames: Set<String>

    /// Scans `structDecl`'s stored properties, reporting every declaration
    /// the macro cannot read: several bindings in one declaration, a `let`
    /// with an initializer, and a type that cannot be read from the syntax.
    init(of structDecl: StructDeclSyntax, macro: String, in context: some MacroExpansionContext) {
        var properties: [StoredProperty] = []
        var reportedNames: Set<String> = []
        var reportedAny = false
        let statics = Self.staticPropertyNames(of: structDecl)
        for member in structDecl.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                !variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) })
            else { continue }
            if variable.bindings.count > 1 {
                let names = variable.bindings.map { Self.name(of: $0) }
                context.diagnose(
                    Diagnostic(
                        node: variable.bindings,
                        message: MacroDiagnostic.multipleBindings(names, macro: macro)))
                reportedNames.formUnion(names.map(Self.stripBackticks))
                reportedAny = true
                continue
            }
            guard let binding = variable.bindings.first, !Self.isComputed(binding) else { continue }
            var refused = false
            if variable.bindingSpecifier.tokenKind == .keyword(.let), binding.initializer != nil {
                context.diagnose(
                    Diagnostic(
                        node: binding,
                        message: MacroDiagnostic.letWithDefault(Self.name(of: binding), macro: macro)))
                refused = true
            }
            let isLet = variable.bindingSpecifier.tokenKind == .keyword(.let)
            guard let property = Self.read(binding, isLet: isLet, statics: statics) else {
                Self.reportUnreadable(binding, macro: macro, in: context)
                reportedNames.insert(Self.stripBackticks(Self.name(of: binding)))
                reportedAny = true
                continue
            }
            if refused {
                reportedNames.insert(Self.stripBackticks(Self.name(of: binding)))
                reportedAny = true
                continue
            }
            properties.append(property)
        }
        self.properties = properties
        self.reportedAny = reportedAny
        self.reportedNames = reportedNames
        self.access =
            structDecl.modifiers
            .first { [.keyword(.public), .keyword(.package)].contains($0.name.tokenKind) }
            .map { "\($0.name.text) " } ?? ""
    }

    /// `@Model`'s `id`: a non-optional `ObjectID` (or `CumulusData.ObjectID`);
    /// a default is allowed, the writer's business. The type text is compared
    /// without whitespace, so `CumulusData . ObjectID` still counts.
    var hasObjectID: Bool {
        properties.contains { property in
            guard property.key == "id", !property.isOptional else { return false }
            return ["ObjectID", "CumulusData.ObjectID"].contains(
                property.decodedType.filter { !$0.isWhitespace })
        }
    }

    private static func name(of binding: PatternBindingSyntax) -> String {
        binding.pattern.trimmedDescription
    }

    /// `` `default` `` → `default`; a name without backticks is unchanged.
    private static func stripBackticks(_ name: String) -> String {
        name.hasPrefix("`") && name.hasSuffix("`") && name.count >= 2
            ? String(name.dropFirst().dropLast()) : name
    }

    /// The names (backticks stripped) of every `static` property declared
    /// directly in the struct's body, stored or computed. Statics declared in
    /// extensions are invisible to a macro and are not found.
    private static func staticPropertyNames(of structDecl: StructDeclSyntax) -> Set<String> {
        var names: Set<String> = []
        for member in structDecl.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) })
            else { continue }
            for binding in variable.bindings {
                if let pattern = binding.pattern.as(IdentifierPatternSyntax.self) {
                    names.insert(stripBackticks(pattern.identifier.text))
                }
            }
        }
        return names
    }

    /// A default that is exactly one bare identifier naming a static of the
    /// struct is emitted as `Self.<name>`: inside `init(from:)` a bare name
    /// would be an instance-context reference to a static member. Any other
    /// default is copied verbatim, with its identifier tokens recorded.
    private static func defaultValue(
        of binding: PatternBindingSyntax, statics: Set<String>
    ) -> (text: String, identifiers: Set<String>)? {
        guard let value = binding.initializer?.value else { return nil }
        if let reference = value.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil,
            statics.contains(stripBackticks(reference.baseName.text))
        {
            return ("Self.\(reference.baseName.text)", [])
        }
        var identifiers: Set<String> = []
        for token in value.tokens(viewMode: .sourceAccurate) {
            if case .identifier(let text) = token.tokenKind { identifiers.insert(stripBackticks(text)) }
        }
        return (value.trimmedDescription, identifiers)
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

    private static func read(
        _ binding: PatternBindingSyntax, isLet: Bool, statics: Set<String>
    ) -> StoredProperty? {
        guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else { return nil }
        let name = pattern.identifier.text
        let key = stripBackticks(name)
        let parsedDefault = defaultValue(of: binding, statics: statics)
        let defaultValue = parsedDefault?.text
        let defaultIdentifiers = parsedDefault?.identifiers ?? []
        if let annotated = binding.typeAnnotation?.type {
            if annotated.is(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return nil }
            let wrapped = optionalWrappedType(annotated)
            let decoded = wrapped ?? annotated.trimmedDescription
            return StoredProperty(
                name: name, key: key, decodedType: decoded, isOptional: wrapped != nil,
                isArray: wrapped == nil && isArray(annotated), isLet: isLet, defaultValue: defaultValue,
                defaultIdentifiers: defaultIdentifiers)
        }
        guard let value = binding.initializer?.value, let inferred = literalType(value) else { return nil }
        return StoredProperty(
            name: name, key: key, decodedType: inferred, isOptional: false, isArray: false,
            isLet: isLet, defaultValue: defaultValue, defaultIdentifiers: defaultIdentifiers)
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

    /// `init(from:)`: a declared default applies when the key is missing —
    /// except for `@Model`'s `id` (`idKey` non-nil), whose default mints an
    /// id for a new value and must never stand in for a stored document's
    /// `_id`. Assignments go through `self.` so a property named like the
    /// local container `c` is not shadowed.
    ///
    /// The container is `c` and the parameter `decoder` — unless a copied
    /// default mentions an identifier of that spelling, which would resolve
    /// to the generated local instead of the writer's declaration. Then that
    /// one name comes from `context.makeUniqueName`. (`encode(to:)` copies no
    /// default, so it never needs a rename.)
    func initFromDecoder(idKey: String?, in context: some MacroExpansionContext) -> String {
        var mentioned: Set<String> = []
        for property in properties where !(idKey != nil && property.key == "id") {
            mentioned.formUnion(property.defaultIdentifiers)
        }
        let container = mentioned.contains("c") ? context.makeUniqueName("c").text : "c"
        let decoder = mentioned.contains("decoder") ? context.makeUniqueName("decoder").text : "decoder"
        var lines = ["let \(container) = try \(decoder).container(keyedBy: CodingKeys.self)"]
        for property in properties {
            let required = idKey != nil && property.key == "id"
            let defaultValue = required ? nil : property.defaultValue
            let call = property.isOptional || defaultValue != nil ? "decodeIfPresent" : "decode"
            var line =
                "self.\(property.name) = try \(container).\(call)(\(property.decodedType).self, forKey: .\(property.name))"
            if let defaultValue { line += " ?? \(defaultValue)" }
            lines.append(line)
        }
        return block("\(access)init(from \(decoder): any Decoder) throws", lines)
    }

    /// `encode(to:)`: a `nil` optional leaves its key out, as synthesized
    /// `Encodable` does.
    var encodeToEncoder: String {
        var lines = ["var c = encoder.container(keyedBy: CodingKeys.self)"]
        for property in properties {
            let call = property.isOptional ? "encodeIfPresent" : "encode"
            lines.append("try c.\(call)(self.\(property.name), forKey: .\(property.name))")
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

    /// `stampTimestamps(at:creating:)` (ADR 0026 §8), or `nil` when the
    /// struct declares neither conventional timestamp in a stampable form —
    /// the protocol's no-op default then stands. A property is stamped when
    /// its key is `createdAt` or `updatedAt`, it is a non-optional `var`, and
    /// its type is `Date` or `Foundation.Date` (compared without whitespace,
    /// as `hasObjectID` compares). The parameter is spelled as the first
    /// stamped property's type is, so the expansion names nothing the
    /// struct's own file does not already resolve.
    var stampTimestamps: String? {
        func stampable(_ key: String) -> StoredProperty? {
            properties.first { property in
                property.key == key && !property.isLet && !property.isOptional
                    && ["Date", "Foundation.Date"].contains(property.decodedType.filter { !$0.isWhitespace })
            }
        }
        let createdAt = stampable("createdAt")
        let updatedAt = stampable("updatedAt")
        guard let dateType = (createdAt ?? updatedAt)?.decodedType else { return nil }
        var lines: [String] = []
        if let createdAt {
            lines += ["if creating {", "    self.\(createdAt.name) = now", "}"]
        }
        if let updatedAt {
            lines.append("self.\(updatedAt.name) = now")
        }
        return block("\(access)mutating func stampTimestamps(at now: \(dateType), creating: Bool)", lines)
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
