/// Writes `app/models/<Name>.swift` for `cumulus g model` and `g scaffold`
/// (ADR 0033). Rails analogue: the `model.rb` template of
/// `bin/rails generate model`, with the struct's fields standing in for the
/// migration.
enum ModelEmitter {
    /// The model file: the `@Model` struct with `id`, the fields and the
    /// timestamps, its `indexes` and `validations` when there are any, and
    /// `init()` with every field empty, nil, zero, false or now.
    static func model(_ names: GeneratorNames, fields: [FieldSpec]) -> String {
        let type = names.singular
        var lines = [
            "import CumulusData",
            "import Foundation",
            "",
        ]
        lines += SwiftLayout.docComment(
            "\(SwiftLayout.article(names.lowerSingular, capitalized: true)) \(names.lowerSingular). Rails analogue: "
                + "`app/models/\(names.singularSnake).rb`, from `bin/rails generate model`.",
            indent: 0)
        lines += [
            "@Model(\"\(names.collection)\")",
            "struct \(type): Equatable {",
            "    var id: ObjectID",
        ]
        lines += fields.map { "    var \($0.name): \($0.swiftType)" }
        lines += ["    var createdAt: Date", "    var updatedAt: Date"]

        let indexes = indexes(fields)
        if !indexes.isEmpty {
            lines.append("")
            lines += SwiftLayout.computedArray("static var indexes: [Index<\(type)>]", indexes, indent: 4)
        }
        let validations = validations(fields)
        if !validations.isEmpty {
            lines.append("")
            lines += SwiftLayout.computedArray(
                "static var validations: [ValidationRule<\(type)>]", validations, indent: 4)
        }
        lines += ["}", "", "extension \(type) {"]
        lines += SwiftLayout.docComment(
            "\(SwiftLayout.article(names.lowerSingular, capitalized: true)) \(names.lowerSingular) with every field "
                + "empty or nil: the new form's starting point. Rails analogue: `\(type).new`.",
            indent: 4)
        lines += ["    init() {", "        let now = Date()"]
        let arguments =
            ["id: ObjectID()"] + fields.map { "\($0.name): \(defaultValue($0))" }
            + ["createdAt: now", "updatedAt: now"]
        lines += SwiftLayout.call("self.init(", arguments, close: ")", indent: 8)
        lines += ["    }", "}"]
        return lines.joined(separator: "\n") + "\n"
    }

    /// The `Index` values: a reference always gets one (unique with
    /// `unique`); otherwise `unique` and `index` add one each. A `unique`
    /// optional field's index is also sparse, so any number of records can
    /// leave it nil, as `.unique` allows (ADR 0034 decision 2).
    static func indexes(_ fields: [FieldSpec]) -> [String] {
        fields.compactMap { field in
            let unique =
                field.modifier == .unique
                ? (field.isOptional ? ", unique: true, sparse: true" : ", unique: true") : ""
            guard field.type == .references || field.modifier != nil else { return nil }
            return "Index(\\.\(field.name)\(unique))"
        }
    }

    /// `.presence` for every required `String`, then `.unique` for every
    /// `unique` field.
    static func validations(_ fields: [FieldSpec]) -> [String] {
        fields.filter(\.requiresPresence).map { ".presence(\\.\($0.name))" }
            + fields.filter { $0.modifier == .unique }.map { ".unique(\\.\($0.name))" }
    }

    /// What `init()` gives a field: nil for an optional, otherwise `""`, `0`,
    /// `false`, `now` or a new `ObjectID()`.
    static func defaultValue(_ field: FieldSpec) -> String {
        guard !field.isOptional else { return "nil" }
        switch field.type {
        case .string, .text: return "\"\""
        case .int, .double: return "0"
        case .bool: return "false"
        case .datetime: return "now"
        case .references: return "ObjectID()"
        }
    }
}

/// Line layout for emitted Swift, so the output passes a generated app's
/// `swift format lint --strict` (`lineLength: 110`) whatever the names.
enum SwiftLayout {
    /// The generated app's `.swift-format` line length.
    static let lineLength = 110

    /// `text` as `///` lines of at most 80 columns, words kept whole and a
    /// code span kept on one line unless it alone is too long.
    static func docComment(_ text: String, indent: Int, width: Int = 80) -> [String] {
        let prefix = String(repeating: " ", count: indent) + "///"
        var lines: [String] = []
        var line = prefix
        for word in codeSpanWords(text, longest: width - prefix.count - 1) {
            if line != prefix, line.count + 1 + word.count > width {
                lines.append(line)
                line = prefix
            }
            line += " " + word
        }
        lines.append(line)
        return lines
    }

    /// `text`'s space-separated words, with the words of one backtick code
    /// span joined back together when the span is at most `longest` long.
    private static func codeSpanWords(_ text: String, longest: Int) -> [String] {
        var words: [String] = []
        var span: [String] = []
        for word in text.split(separator: " ").map(String.init) {
            if span.isEmpty, word.filter({ $0 == "`" }).count % 2 == 0 {
                words.append(word)
                continue
            }
            span.append(word)
            if span.count > 1, word.contains("`") {
                let joined = span.joined(separator: " ")
                words += joined.count <= longest ? [joined] : span
                span = []
            }
        }
        return words + span
    }

    /// A call that fits on one line, or `open` then its arguments filled
    /// greedily at `indent + 4` and `close` after the last, as swift-format
    /// lays it out.
    static func call(_ open: String, _ arguments: [String], close: String, indent: Int) -> [String] {
        let pad = String(repeating: " ", count: indent)
        let single = pad + open + arguments.joined(separator: ", ") + close
        if single.count <= lineLength { return [single] }
        return [pad + open] + fill(arguments, indent: indent + 4, last: close)
    }

    /// A call with one argument per line after `open`, `close` after the
    /// last.
    static func callPerLine(_ open: String, _ arguments: [String], close: String, indent: Int) -> [String] {
        let pad = String(repeating: " ", count: indent + 4)
        return [String(repeating: " ", count: indent) + open]
            + arguments.enumerated().map { index, argument in
                pad + argument + (index == arguments.count - 1 ? close : ",")
            }
    }

    /// `items` joined by `, ` into lines of at most `lineLength` columns at
    /// `indent`, each line but the last ending in `,`, the last in `last`.
    static func fill(_ items: [String], indent: Int, last: String) -> [String] {
        let pad = String(repeating: " ", count: indent)
        var lines: [String] = []
        var line = ""
        for (index, item) in items.enumerated() {
            let suffix = index == items.count - 1 ? last : ","
            if line.isEmpty {
                line = pad + item
            } else if (line + ", " + item + suffix).count <= lineLength {
                line += ", " + item
            } else {
                lines.append(line + ",")
                line = pad + item
            }
        }
        lines.append(line + last)
        return lines
    }

    /// `declaration { [a, b] }` on one line when it fits; otherwise the
    /// array on its own line; otherwise one element group per line with a
    /// trailing comma, as swift-format lays out a long array literal.
    static func computedArray(_ declaration: String, _ elements: [String], indent: Int) -> [String] {
        let pad = String(repeating: " ", count: indent)
        let array = "[" + elements.joined(separator: ", ") + "]"
        let single = pad + declaration + " { " + array + " }"
        if single.count <= lineLength { return [single] }
        let inner = pad + "    " + array
        if inner.count <= lineLength { return [pad + declaration + " {", inner, pad + "}"] }
        return [pad + declaration + " {", pad + "    ["]
            + fill(elements, indent: indent + 8, last: ",")
            + [pad + "    ]", pad + "}"]
    }

    /// `expression` at `indent`: on one line when it fits, otherwise broken
    /// after a call's open parenthesis with its arguments filled at
    /// `indent + 4`, an argument that still does not fit broken the same
    /// way (or before a member's dot), and the close parenthesis kept on
    /// the last argument, as swift-format lays out nested calls.
    static func layout(_ expression: SwiftExpression, indent: Int, suffix: String = "") -> [String] {
        let pad = String(repeating: " ", count: indent)
        let single = pad + expression.flat + suffix
        if single.count > lineLength, case .member(let base, let member) = expression {
            return [pad + base, pad + "    " + member + suffix]
        }
        guard single.count > lineLength, case .call(let open, let arguments, let close) = expression else {
            return [single]
        }
        var lines = [pad + open]
        let inner = String(repeating: " ", count: indent + 4)
        var line = ""
        for (index, argument) in arguments.enumerated() {
            let end = index == arguments.count - 1 ? close + suffix : ","
            let flat = argument.flat + end
            if !line.isEmpty, (line + " " + flat).count <= lineLength {
                line += " " + flat
                continue
            }
            if !line.isEmpty { lines.append(line) }
            if (inner + flat).count <= lineLength {
                line = inner + flat
            } else {
                lines += layout(argument, indent: indent + 4, suffix: end)
                line = ""
            }
        }
        if !line.isEmpty { lines.append(line) }
        return lines
    }

    /// `a` or `an` before `word`; `A` or `An` when `capitalized`.
    static func article(_ word: String, capitalized: Bool = false) -> String {
        let article = word.first.map { "aeio".contains($0) } == true ? "an" : "a"
        return capitalized ? GeneratorNames.upperFirst(article) : article
    }
}

/// A Swift expression as ``SwiftLayout/layout(_:indent:suffix:)`` breaks
/// it: plain text, a member that may go on a line of its own, or a call whose
/// arguments may.
indirect enum SwiftExpression {
    /// Text that is never broken.
    case text(String)
    /// `base`, then `member` (starting with `.`).
    case member(String, String)
    /// `open` (ending in `(`), the arguments, then `close` (`)`, `))`).
    case call(String, [SwiftExpression], String)

    /// The expression on one line.
    var flat: String {
        switch self {
        case .text(let text): text
        case .member(let base, let member): base + member
        case .call(let open, let arguments, let close):
            open + arguments.map(\.flat).joined(separator: ", ") + close
        }
    }
}
