/// Why a model is invalid: messages in the order the rules added them, each
/// on a field or on the model as a whole.
///
/// ```swift
/// invalid.errors[\.title]       // ["can't be blank"]
/// invalid.errors.fullMessages   // ["Title can't be blank", "Slug has already been taken"]
/// ```
///
/// Rails analogue: `record.errors` (`ActiveModel::Errors`). The divergence:
/// it travels on the thrown ``ValidationFailed`` rather than living on the
/// model (ADR 0026 §2), and a field is a KeyPath resolved to its stored path
/// (ADR 0026 §3), so a misspelt field does not compile.
public struct ValidationErrors<M: Model>: Sendable, Equatable {
    /// One message; a `nil` field is a base error.
    struct Entry: Sendable, Equatable {
        var field: FieldPath?
        var message: String
    }

    /// In insertion order.
    private(set) var entries: [Entry] = []

    init() {}

    /// Whether nothing was added. Rails analogue: `errors.empty?`.
    public var isEmpty: Bool { entries.isEmpty }

    /// The messages on one field, in the order they were added; `[]` for a
    /// field without any. Rails analogue: `errors[:title]`.
    ///
    /// A KeyPath that is not a stored field traps, as in every path-taking
    /// API (ADR 0013 §2).
    public subscript(_ keyPath: PartialKeyPath<M>) -> [String] {
        let field = FieldPath(Condition<M>.path(keyPath))
        return entries.filter { $0.field == field }.map(\.message)
    }

    /// Every message as a sentence, in the order they were added: a field's
    /// messages follow its humanized name (`Meta description is too long …`),
    /// a base message stands alone. Rails analogue: `errors.full_messages`.
    public var fullMessages: [String] {
        entries.map { entry in
            guard let field = entry.field else { return entry.message }
            return Self.humanized(field) + " " + entry.message
        }
    }

    /// Adds `message` on a field, for a ``ValidationRule/custom(_:)`` rule.
    /// Rails analogue: `errors.add(:title, "must be …")`.
    ///
    /// A KeyPath that is not a stored field traps, as in every path-taking
    /// API (ADR 0013 §2).
    public mutating func add(_ keyPath: PartialKeyPath<M>, _ message: String) {
        add(field: FieldPath(Condition<M>.path(keyPath)), message)
    }

    /// Adds `message` on the model as a whole. Rails analogue:
    /// `errors.add(:base, "…")`.
    public mutating func add(base message: String) {
        entries.append(Entry(field: nil, message: message))
    }

    /// What the rules and the duplicate-key mapping call, with a path they
    /// have already resolved.
    mutating func add(field: FieldPath, _ message: String) {
        entries.append(Entry(field: field, message: message))
    }

    /// `metaDescription` → `Meta description`, `seo.title` → `Seo title`.
    /// Rails' `humanize`, except that a trailing `ID` is kept (`Author id`;
    /// ADR 0026 §3).
    static func humanized(_ field: FieldPath) -> String {
        let text = field.string.split(separator: ".").flatMap(words).joined(separator: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// One path segment's words, lower-cased: split at `_`, before an
    /// upper-case letter that follows a lower-case letter or a digit, and
    /// before the last upper-case letter of a run that a lower-case letter
    /// follows (`HTMLBody` → `html`, `body`).
    private static func words(_ segment: Substring) -> [String] {
        let characters = Array(segment)
        var words: [String] = []
        var word = ""
        for (index, character) in characters.enumerated() {
            let previous = index > 0 ? characters[index - 1] : nil
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            let startsWord =
                character.isUppercase
                && (previous?.isLowercase == true || previous?.isNumber == true
                    || (previous?.isUppercase == true && next?.isLowercase == true))
            if character == "_" || startsWord {
                if !word.isEmpty { words.append(word) }
                word = ""
            }
            if character != "_" { word += character.lowercased() }
        }
        if !word.isEmpty { words.append(word) }
        return words
    }
}
