import CumulusView

/// Renders a resolved ``Importmap`` as the tags a layout puts in `<head>`
/// (ADR 0011 decision 4).
///
/// Rails analogue: `javascript_importmap_tags` (importmap-rails'
/// `importmap_tags_helper.rb`).
public enum ImportmapTags {
    /// `<script type="importmap" data-turbo-track="reload">` with compact JSON
    /// in declaration order, one `<link rel="modulepreload">` per preloaded
    /// entry, then `<script type="module">import "application"</script>`,
    /// joined by newlines.
    ///
    /// The JSON is hand-built: `JSONEncoder` with `.sortedKeys` would destroy
    /// declaration order, and `JSONSerialization` has no ordered form. `<`,
    /// `>` and `&` are `\u`-escaped so no pin can close the `<script>`.
    public static func render(_ resolution: Importmap.Resolution) -> SafeHTML {
        var buffer = HTMLBuffer()
        let members = resolution.imports.map { jsonString($0.name) + ":" + jsonString($0.path) }
        buffer.raw(
            SafeHTML(
                trusted:
                    "<script type=\"importmap\" data-turbo-track=\"reload\">{\"imports\":{"
                    + members.joined(separator: ",") + "}}</script>"))
        for entry in resolution.imports where entry.preload {
            buffer.raw("\n<link rel=\"modulepreload\" href=\"")
            buffer.text(entry.path)
            buffer.raw("\">")
        }
        buffer.raw("\n<script type=\"module\">import \"application\"</script>")
        return SafeHTML(trusted: buffer.content)
    }

    private static func jsonString(_ value: String) -> String {
        var result = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case "<", ">", "&", "\u{0}"..."\u{1F}":
                let hex = String(scalar.value, radix: 16)
                result += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
}
