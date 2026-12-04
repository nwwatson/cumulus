/// The policy of ADR 0031 decision 2, in one place a reviewer can read.
///
/// Everything not listed here is removed. Every `data-*` attribute, `style`,
/// every `on*` handler, `name`, `target`, `rel`, `srcset` and `id` outside
/// `h2`–`h4` falls out because nothing lists it; each still has its own test.
///
/// The audit of this list against rails-html-sanitizer 1.7.1, loofah 2.25.2,
/// actiontext 8.1.3.1, lexxy 0.9.32 and Prose's initializer is
/// `docs/security/html-sanitizer-audit.md`. Adding to it is a change to an
/// accepted decision: it needs an `extends 0031` record.
enum SanitizerAllowlist {
    /// Elements kept with their content: Rails' default safelist plus
    /// `figure` and `figcaption` (45 names).
    static let keptElementNames: [String] = [
        "a", "abbr", "acronym", "address", "b", "big", "blockquote", "br", "cite", "code", "dd", "del",
        "dfn", "div", "dl", "dt", "em", "figcaption", "figure", "h1", "h2", "h3", "h4", "h5", "h6", "hr",
        "i", "img", "ins", "kbd", "li", "mark", "ol", "p", "pre", "samp", "small", "span", "strong", "sub",
        "sup", "time", "tt", "ul", "var",
    ]

    /// Kept elements that have no end tag.
    static let voidElementNames: [String] = ["br", "hr", "img"]

    /// Removed together with everything up to their end tag (raw text and
    /// RCDATA in a browser, or content that is not text). A non-matching
    /// `iframe` is handled the same way.
    static let rawTextDroppedElementNames: [String] = [
        "script", "style", "textarea", "title", "xmp", "noembed", "noframes", "noscript",
    ]

    /// Removed with their content, counting nested elements of the same name
    /// to find the matching end tag.
    static let nestedDroppedElementNames: [String] = ["template", "object", "svg", "math", "select"]

    /// What to do with an element, by its lowercased name.
    enum ElementRule: Equatable {
        /// Keep the tag and its content.
        case keep(isVoid: Bool)
        /// `iframe`: kept only when its `src` matches an `Embed`.
        case iframe
        /// Remove the tag and its raw text up to the end tag.
        case dropRawText
        /// `plaintext`: remove everything to the end of input.
        case dropToEnd
        /// Remove the tag and its content to the matching end tag. For the
        /// foreign roots (`svg`, `math`) a self-closing tag has no content.
        case dropNested(isForeign: Bool)
        /// `embed`: a void element, so only the tag goes.
        case dropVoid
        /// Any other element: remove the tag, keep its content.
        case strip
    }

    static func rule(forElement name: [UInt8]) -> ElementRule {
        elementRules[name] ?? .strip
    }

    private static let elementRules: [[UInt8]: ElementRule] = {
        var rules: [[UInt8]: ElementRule] = [:]
        for name in keptElementNames {
            rules[Array(name.utf8)] = .keep(isVoid: voidElementNames.contains(name))
        }
        for name in rawTextDroppedElementNames {
            rules[Array(name.utf8)] = .dropRawText
        }
        for name in nestedDroppedElementNames {
            rules[Array(name.utf8)] = .dropNested(isForeign: name == "svg" || name == "math")
        }
        rules[Array("plaintext".utf8)] = .dropToEnd
        rules[Array("embed".utf8)] = .dropVoid
        rules[Array("iframe".utf8)] = .iframe
        return rules
    }()

    /// How an attribute's value is checked and written.
    enum AttributeRule: Equatable {
        /// Any value, escaped.
        case text
        /// A URL with one of these schemes, or none (`SanitizerURL`).
        case url(schemes: [[UInt8]])
        /// One or more ASCII digits.
        case digits
        /// `lazy` or `eager`, ASCII case-insensitive, written lowercase.
        case loading
        /// `^[a-z0-9]+(-[a-z0-9]+)*$` (decision 3).
        case headingID
        /// A boolean attribute, written as `allowfullscreen=""`.
        case booleanAttribute
        /// The `allow` feature list, narrowed to `allowTokens`.
        case allowList
        /// `iframe src`: checked against the embeds before the element is
        /// kept, then written as it is.
        case embedSource
    }

    /// Attributes allowed on every kept element.
    static let globalAttributeNames: [String] = ["class", "title", "lang"]

    /// Per-element attributes (ADR 0031 decision 2's table), on top of
    /// `globalAttributeNames`.
    static let elementAttributes: [String: [String: AttributeRule]] = [
        "a": ["href": .url(schemes: SanitizerURL.linkSchemes)],
        "img": [
            "src": .url(schemes: SanitizerURL.imageSchemes), "alt": .text, "width": .digits,
            "height": .digits, "loading": .loading,
        ],
        "blockquote": ["cite": .url(schemes: SanitizerURL.linkSchemes)],
        "del": ["cite": .url(schemes: SanitizerURL.linkSchemes), "datetime": .text],
        "ins": ["cite": .url(schemes: SanitizerURL.linkSchemes), "datetime": .text],
        "time": ["datetime": .text],
        "h2": ["id": .headingID],
        "h3": ["id": .headingID],
        "h4": ["id": .headingID],
        "iframe": [
            "src": .embedSource, "width": .digits, "height": .digits, "frameborder": .digits,
            "allowfullscreen": .booleanAttribute, "loading": .loading, "allow": .allowList,
        ],
    ]

    static func rule(forAttribute name: [UInt8], on element: [UInt8]) -> AttributeRule? {
        attributeRules[element]?[name] ?? globalAttributeRules[name]
    }

    private static let globalAttributeRules: [[UInt8]: AttributeRule] = Dictionary(
        uniqueKeysWithValues: globalAttributeNames.map { (Array($0.utf8), AttributeRule.text) })

    private static let attributeRules: [[UInt8]: [[UInt8]: AttributeRule]] = Dictionary(
        uniqueKeysWithValues: elementAttributes.map { element, rules in
            (
                Array(element.utf8),
                Dictionary(uniqueKeysWithValues: rules.map { (Array($0.key.utf8), $0.value) })
            )
        })

    /// The tokens `allow` may keep: the YouTube partial's list (decision 2b).
    static let allowTokens: [[UInt8]] = [
        "accelerometer", "autoplay", "clipboard-write", "encrypted-media", "gyroscope",
        "picture-in-picture", "web-share",
    ].map { Array($0.utf8) }

    /// Decision 3: what Prose's `TocExtractor#generate_id` produces.
    static func isHeadingID(_ value: [UInt8]) -> Bool {
        guard !value.isEmpty else { return false }
        var previousWasHyphen = true  // so a leading `-` fails
        for byte in value {
            if byte == UInt8(ascii: "-") {
                if previousWasHyphen { return false }
                previousWasHyphen = true
            } else if (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
                || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
            {
                previousWasHyphen = false
            } else {
                return false
            }
        }
        return !previousWasHyphen
    }
}
