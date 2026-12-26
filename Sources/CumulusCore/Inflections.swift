import Foundation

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
    /// URL-safe slug: accented Latin letters become their ASCII spelling
    /// (`Café` → `cafe`, `Straße` → `strasse`), the rest is lowercased, and
    /// every run of anything but ASCII letters and digits becomes one dash.
    /// Letters outside the table (`日本語`, `Привет`) count as separators, so a
    /// title made only of them gives `""`.
    ///
    /// Rails analogue: `String#parameterize`, with the same transliteration
    /// table and the same result except for `_`: Rails keeps it, this makes it
    /// a dash (`snake_case` → `snake-case`). ADR 0096.
    public var parameterized: String {
        var output = ""
        var lastWasDash = true  // suppress leading dash
        func append(_ scalar: Unicode.Scalar) {
            switch scalar {
            case "a"..."z", "0"..."9":
                output.unicodeScalars.append(scalar)
                lastWasDash = false
            case "A"..."Z":
                output.append(scalar.properties.lowercaseMapping)
                lastWasDash = false
            default:
                if !lastWasDash { output.append("-") }
                lastWasDash = true
            }
        }
        // Composed first, so `e` + U+0301 finds the entry for `é`.
        for scalar in precomposedStringWithCanonicalMapping.unicodeScalars {
            if let ascii = Transliteration.table[scalar] {
                ascii.unicodeScalars.forEach(append)
            } else {
                append(scalar)
            }
        }
        if output.hasSuffix("-") { output.removeLast() }
        return output
    }

    /// ASCII CamelCase to snake_case: `SiteSettingsController` →
    /// `site_settings_controller`. Rails analogue: `String#underscore`, minus
    /// its `::` and acronym rules — every capital starts a word, so
    /// `HTMLPage` → `h_t_m_l_page`. Used for `Resources`' path segment
    /// (ADR 0010 §1).
    public var underscored: String {
        var output = ""
        for character in self {
            if character.isASCII, character.isUppercase {
                if !output.isEmpty { output.append("_") }
                output.append(contentsOf: character.lowercased())
            } else {
                output.append(character)
            }
        }
        return output
    }

    /// Returns the fallback when self is empty. Used by slug callbacks.
    public func ifEmpty(then fallback: @autoclosure () -> String) -> String {
        isEmpty ? fallback() : self
    }
}

/// The ASCII spelling of accented Latin letters, for `String.parameterized`.
/// Rails analogue: `I18n.transliterate`'s default approximations, all 195 of
/// them, lowercased because a slug is.
enum Transliteration {
    static let table: [Unicode.Scalar: String] = {
        let spellings = [
            ("'n", "ŉ"),
            ("a", "ÀÁÂÃÄÅàáâãäåĀāĂăĄą"),
            ("ae", "Ææ"),
            ("c", "ÇçĆćĈĉĊċČč"),
            ("d", "ÐðĎďĐđ"),
            ("e", "ÈÉÊËèéêëĒēĔĕĖėĘęĚě"),
            ("g", "ĜĝĞğĠġĢģ"),
            ("h", "ĤĥĦħ"),
            ("i", "ÌÍÎÏìíîïĨĩĪīĬĭĮįİı"),
            ("ij", "Ĳĳ"),
            ("j", "Ĵĵ"),
            ("k", "Ķķĸ"),
            ("l", "ĹĺĻļĽľĿŀŁł"),
            ("n", "ÑñŃńŅņŇň"),
            ("ng", "Ŋŋ"),
            ("o", "ÒÓÔÕÖØòóôõöøŌōŎŏŐőǪǫǬǭ"),
            ("oe", "Œœ"),
            ("r", "ŔŕŖŗŘř"),
            ("s", "ŚśŜŝŞşŠš"),
            ("ss", "ßẞ"),
            ("t", "ŢţŤťŦŧ"),
            ("th", "Þþ"),
            ("u", "ÙÚÛÜùúûüŨũŪūŬŭŮůŰűŲų"),
            ("w", "Ŵŵ"),
            ("x", "×"),
            ("y", "ÝýÿŶŷŸ"),
            ("z", "ŹźŻżŽž"),
        ]
        var table: [Unicode.Scalar: String] = [:]
        for (ascii, letters) in spellings {
            for letter in letters.unicodeScalars { table[letter] = ascii }
        }
        return table
    }()
}
