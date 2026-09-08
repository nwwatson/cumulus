/// Append-only buffer compiled templates render into.
/// Generated code calls `raw` for static template chunks (already trusted)
/// and `text` for `{ expr }` interpolations (always escaped).
public struct HTMLBuffer: Sendable {
    public private(set) var content: String

    public init() {
        self.content = ""
        self.content.reserveCapacity(1024)
    }

    /// Static template chunks and framework-generated markup.
    public mutating func raw(_ html: String) {
        content += html
    }

    /// Explicitly trusted dynamic markup (sanitized rich text, etc.).
    public mutating func raw(_ html: SafeHTML) {
        content += html.value
    }

    /// Escaped dynamic output — the default for all interpolation.
    public mutating func text(_ string: String) {
        content += Self.escape(string)
    }

    public static func escape(_ string: String) -> String {
        var output = ""
        output.reserveCapacity(string.count)
        for character in string {
            switch character {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += "&quot;"
            case "'": output += "&#39;"
            default: output.append(character)
            }
        }
        return output
    }
}
