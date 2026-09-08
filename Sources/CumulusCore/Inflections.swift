/// String inflections used across generators, routing, and the ODM.
/// Rails analogue: ActiveSupport::Inflector — deliberately tiny. Rules are
/// added when a real Prose word breaks, never speculatively.
public enum Inflector {
    /// "category" -> "categories", "post" -> "posts", "box" -> "boxes".
    public static func pluralize(_ word: String) -> String {
        if word.hasSuffix("y"),
            let previous = word.dropLast().last,
            !"aeiou".contains(previous)
        {
            return String(word.dropLast()) + "ies"
        }
        for suffix in ["s", "x", "z", "ch", "sh"] where word.hasSuffix(suffix) {
            return word + "es"
        }
        return word + "s"
    }
}

extension String {
    /// URL-safe slug: lowercased, non-alphanumerics collapsed to single dashes.
    /// Rails analogue: String#parameterize.
    public var parameterized: String {
        var output = ""
        var lastWasDash = true  // suppress leading dash
        for character in self.lowercased() {
            if character.isASCII, character.isLetter || character.isNumber {
                output.append(character)
                lastWasDash = false
            } else if !lastWasDash {
                output.append("-")
                lastWasDash = true
            }
        }
        if output.hasSuffix("-") { output.removeLast() }
        return output
    }

    /// Returns the fallback when self is empty. Used by slug callbacks.
    public func ifEmpty(then fallback: @autoclosure () -> String) -> String {
        isEmpty ? fallback() : self
    }
}
