/// A field type a `cumulus g model` or `g scaffold` field spec may name
/// (ADR 0033 "Field specs"). The set is closed: an enum, a `date` or any
/// other type is a usage error, and such a field is written by hand.
///
/// Rails analogue: the column types `bin/rails generate model` accepts
/// (`string`, `text`, `integer`, `float`, `boolean`, `datetime`,
/// `references`).
enum FieldType: String, CaseIterable, Equatable {
    case string
    case text
    case int
    case double
    case bool
    case datetime
    case references

    /// The accepted spellings, in the order a usage error lists them.
    static var accepted: [String] { allCases.map(\.rawValue) }

    /// The Swift type a required field of this type has.
    var swiftType: String {
        switch self {
        case .string, .text: "String"
        case .int: "Int"
        case .double: "Double"
        case .bool: "Bool"
        case .datetime: "Date"
        case .references: "ObjectID"
        }
    }
}

/// An index or uniqueness modifier, the third part of a field spec.
enum FieldModifier: String, Equatable {
    /// `Index(\.x, unique: true)` and `.unique(\.x)`. Rails spells it `uniq`.
    case unique
    /// `Index(\.x)`.
    case index
}

/// One parsed `name[:type[?]][:modifier]` argument (ADR 0033 "Field specs").
///
/// Rails analogue: `Rails::Generators::GeneratedAttribute`. The
/// divergences: `?` makes the field optional, which is also its presence
/// rule (a required `String` gets `.presence`), and the name is camelCased
/// for Swift (`published_at` → `publishedAt`).
struct FieldSpec: Equatable {
    /// The name as typed: `published_at`, `category`.
    let typedName: String
    /// The Swift property name: `publishedAt`, `categoryID` for a
    /// reference.
    let name: String
    /// The field's type.
    let type: FieldType
    /// Whether the field is `Optional` (`?` after the type).
    let isOptional: Bool
    /// The index modifier, if any.
    let modifier: FieldModifier?

    /// The Swift type of the property: `String`, `Date?`.
    var swiftType: String { type.swiftType + (isOptional ? "?" : "") }

    /// Whether the model validates `.presence` of the field: a required
    /// `String` (ADR 0027 decision 3 makes blank nil only for optionals).
    var requiresPresence: Bool { !isOptional && (type == .string || type == .text) }

    /// The names a field may not take: the model's generated members.
    static let reservedNames: Set<String> = ["id", "createdAt", "updatedAt"]

    /// Swift keywords, which cannot name a property without backticks.
    static let keywords: Set<String> = [
        "associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func", "import", "init",
        "inout", "internal", "let", "open", "operator", "private", "precedencegroup", "protocol", "public",
        "rethrows", "static", "struct", "subscript", "typealias", "var", "break", "case", "catch", "continue",
        "default", "defer", "do", "else", "fallthrough", "for", "guard", "if", "in", "repeat", "return",
        "throw", "switch", "where", "while", "as", "false", "is", "nil", "self", "super", "throws", "true",
        "try", "await", "async", "any", "some", "consume", "copy", "borrowing", "consuming",
    ]

    /// Who owns the fields: a model has generated members, indexes and a
    /// form; a job (`g job`) has none of them.
    enum Owner: Equatable {
        /// `g model` and `g scaffold`.
        case model
        /// `g job`: the field is `name[:type[?]]`; `id`, `createdAt` and
        /// `updatedAt` are ordinary names, `bool?` is allowed, and a
        /// modifier is refused.
        case job
    }

    /// Parses one spec. The second `:` part is always the type, so
    /// `slug:unique` is an unknown type; a bare name is a `string`.
    static func parse(_ spec: String, for owner: Owner = .model) throws(FieldSpecError) -> FieldSpec {
        let parts = spec.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if owner == .job, parts.count >= 3 { throw .jobFieldModifier(spec) }
        guard parts.count <= 3 else { throw .tooManyParts(spec) }
        let typed = parts[0]
        guard !typed.isEmpty else { throw .emptyName(spec) }
        guard let first = typed.first, first.isASCII, first.isLowercase,
            typed.allSatisfy(GeneratorNames.isIdentifierCharacter)
        else { throw .invalidName(typed) }
        let camel = camelCased(typed)
        guard owner == .job || !reservedNames.contains(camel) else { throw .reservedName(typed) }
        guard !keywords.contains(camel) else { throw .keyword(typed) }

        var typeText = parts.count > 1 ? parts[1] : "string"
        let isOptional = typeText.hasSuffix("?")
        if isOptional { typeText.removeLast() }
        guard let type = FieldType(rawValue: typeText) else {
            throw .unknownType(spec: spec, type: typeText)
        }
        guard owner == .job || !(type == .bool && isOptional) else { throw .optionalBool(spec) }

        var modifier: FieldModifier?
        if parts.count == 3 {
            guard let parsed = FieldModifier(rawValue: parts[2]) else {
                throw .unknownModifier(spec: spec, modifier: parts[2])
            }
            modifier = parsed
        }
        let name = type == .references ? camel + "ID" : camel
        return FieldSpec(typedName: typed, name: name, type: type, isOptional: isOptional, modifier: modifier)
    }

    /// Parses every spec in order, then refuses two that give one Swift name
    /// (`title:string title:text`, `category:references categoryID`).
    static func parse(all specs: [String], for owner: Owner = .model) throws(FieldSpecError) -> [FieldSpec] {
        var fields: [FieldSpec] = []
        for spec in specs {
            let field = try parse(spec, for: owner)
            guard !fields.contains(where: { $0.name == field.name }) else { throw .duplicateName(field.name) }
            fields.append(field)
        }
        return fields
    }

    /// `published_at` → `publishedAt`; a name without `_` is kept as typed
    /// (`bodyHTML`).
    static func camelCased(_ name: String) -> String {
        let pieces = name.split(separator: "_")
        guard let head = pieces.first else { return name }
        return String(head) + pieces.dropFirst().map { GeneratorNames.upperFirst(String($0)) }.joined()
    }
}

/// Why a field spec was refused. The commands report each as a usage error
/// (exit 64) before reading any file.
enum FieldSpecError: Error, Equatable, CustomStringConvertible {
    /// `:string`: no name before the first `:`.
    case emptyName(String)
    /// A name that is not a lower-case-first Swift identifier: `Title`, `_x`,
    /// `1x`, `a-b`.
    case invalidName(String)
    /// `id`, `createdAt` or `updatedAt`, which every model already has.
    case reservedName(String)
    /// A Swift keyword such as `class`.
    case keyword(String)
    /// A type outside ``FieldType``.
    case unknownType(spec: String, type: String)
    /// `bool?`: a checkbox cannot send nil.
    case optionalBool(String)
    /// A third part other than `unique` or `index`.
    case unknownModifier(spec: String, modifier: String)
    /// More than three `:`-separated parts.
    case tooManyParts(String)
    /// Two specs that give the same Swift property name.
    case duplicateName(String)
    /// A job field with more than a name and a type.
    case jobFieldModifier(String)

    var description: String {
        switch self {
        case .emptyName(let spec):
            return "'\(spec)' has no field name before ':'"
        case .invalidName(let name):
            return
                "'\(name)' is not a field name: use a Swift identifier that starts with a lower-case letter"
        case .reservedName(let name):
            return "'\(name)' is generated for every model; id, createdAt and updatedAt cannot be fields"
        case .keyword(let name):
            return "'\(name)' is a Swift keyword and cannot be a field name"
        case .unknownType(let spec, let type):
            var message =
                "unknown field type '\(type)' in '\(spec)'; accepted types: "
                + FieldType.accepted.joined(separator: ", ") + " (add ? for optional)"
            if type == "date" {
                message += "; there is no date type, use datetime"
            } else if type.lowercased() == "objectid" {
                message +=
                    "; for an ObjectID write name:references, which adds ID to the name "
                    + "(newsletter:references declares newsletterID: ObjectID)"
            } else if type.contains(".") || type.first?.isUppercase == true {
                message += "; enums are written by hand"
            }
            return message
        case .optionalBool(let spec):
            return "'\(spec)': a checkbox cannot send nil; use bool"
        case .unknownModifier(let spec, let modifier):
            return "unknown modifier '\(modifier)' in '\(spec)'; accepted modifiers: unique, index"
        case .tooManyParts(let spec):
            return "'\(spec)' has too many ':' parts; write name[:type[?]][:modifier]"
        case .duplicateName(let name):
            return "two fields are named '\(name)'"
        case .jobFieldModifier(let spec):
            return "'\(spec)' has more than a name and a type; a job's field is name[:type[?]], "
                + "with no unique or index"
        }
    }
}
