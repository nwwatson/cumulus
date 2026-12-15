/// Which closed list a sanitizer applies (ADR 0065 decision 1). Internal:
/// an app names `HTMLSanitizer(embeds:)` or `HTMLSanitizer.comment`, never a
/// policy.
enum SanitizerPolicy: Sendable {
    /// ADR 0031 decision 2: rich text, with the `embeds` knob.
    case richText
    /// ADR 0065 decision 2: visitor-written Markdown, Prose's
    /// `sanitize_markdown`.
    case comment
}

/// The two policies, in one place a reviewer can read: rich text (ADR 0031
/// decision 2) and comments (ADR 0065 decisions 2 and 3).
///
/// Everything not listed here is removed. Every `data-*` attribute, `style`,
/// every `on*` handler, `name`, `srcset` and `id` outside `h2`–`h4` falls
/// out because nothing lists it; each still has its own test. `rel` and
/// `target` are never copied: the rich-text policy drops them, and the
/// comment policy writes its own fixed pair on every `a`.
///
/// The audit of the rich-text list against rails-html-sanitizer 1.7.1,
/// loofah 2.25.2, actiontext 8.1.3.1, lexxy 0.9.32 and Prose's initializer,
/// and of the comment list against Prose's `comments_helper.rb`, is
/// `docs/security/html-sanitizer-audit.md` ("The comment preset" for the
/// second). Adding to either is a change to an accepted decision: it needs
/// an `extends 0031` record.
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

    static func rule(forElement name: [UInt8], policy: SanitizerPolicy) -> ElementRule {
        switch policy {
        case .richText: elementRules[name] ?? .strip
        case .comment: commentElementRules[name] ?? .strip
        }
    }

    private static let elementRules: [[UInt8]: ElementRule] = {
        var rules = droppedElementRules
        for name in keptElementNames {
            rules[Array(name.utf8)] = .keep(isVoid: voidElementNames.contains(name))
        }
        rules[Array("iframe".utf8)] = .iframe
        return rules
    }()

    /// The comment policy has no embeds, so `iframe` is dropped with its
    /// raw text and never reaches the embed check (ADR 0065 decision 2).
    private static let commentElementRules: [[UInt8]: ElementRule] = {
        var rules = droppedElementRules
        for name in commentKeptElementNames {
            rules[Array(name.utf8)] = .keep(isVoid: name == "br")
        }
        rules[Array("iframe".utf8)] = .dropRawText
        return rules
    }()

    /// The rows both policies share: elements whose content is not text.
    private static let droppedElementRules: [[UInt8]: ElementRule] = {
        var rules: [[UInt8]: ElementRule] = [:]
        for name in rawTextDroppedElementNames {
            rules[Array(name.utf8)] = .dropRawText
        }
        for name in nestedDroppedElementNames {
            rules[Array(name.utf8)] = .dropNested(isForeign: name == "svg" || name == "math")
        }
        rules[Array("plaintext".utf8)] = .dropToEnd
        rules[Array("embed".utf8)] = .dropVoid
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
        /// `rel` and `target` on a comment `a`: written by the serializer
        /// with this value, never copied. An input value equal to it after
        /// ASCII lowercasing is not reported (ADR 0065 decision 3).
        case fixed([UInt8])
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

    static func rule(forAttribute name: [UInt8], on element: [UInt8], policy: SanitizerPolicy)
        -> AttributeRule?
    {
        switch policy {
        case .richText: attributeRules[element]?[name] ?? globalAttributeRules[name]
        case .comment: commentAttributeRules[element]?[name] ?? commentGlobalAttributeRules[name]
        }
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

    // MARK: - Comments (ADR 0065)

    /// Elements the comment policy keeps with their content: Prose's
    /// `CommentsHelper::ALLOWED_TAGS`, in its order (15 names). `br` is the
    /// only void one.
    static let commentKeptElementNames: [String] = [
        "p", "strong", "em", "a", "code", "pre", "ul", "ol", "li", "blockquote", "br", "h1", "h2", "h3",
        "del",
    ]

    /// Attributes the comment policy allows on every kept element.
    static let commentGlobalAttributeNames: [String] = ["title"]

    /// The comment policy's per-element attributes, on top of
    /// `commentGlobalAttributeNames`.
    static let commentElementAttributes: [String: [String: AttributeRule]] = [
        "a": ["href": .url(schemes: SanitizerURL.linkSchemes)]
    ]

    /// Written first on every kept comment `a`, in this order (ADR 0065
    /// decision 3). Never copied from the input.
    static let commentLinkAttributes: [(name: String, value: String)] = [
        (name: "rel", value: "nofollow noopener"),
        (name: "target", value: "_blank"),
    ]

    private static let commentGlobalAttributeRules: [[UInt8]: AttributeRule] = Dictionary(
        uniqueKeysWithValues: commentGlobalAttributeNames.map { (Array($0.utf8), AttributeRule.text) })

    private static let commentAttributeRules: [[UInt8]: [[UInt8]: AttributeRule]] = {
        var rules: [[UInt8]: [[UInt8]: AttributeRule]] = Dictionary(
            uniqueKeysWithValues: commentElementAttributes.map { element, rules in
                (
                    Array(element.utf8),
                    Dictionary(uniqueKeysWithValues: rules.map { (Array($0.key.utf8), $0.value) })
                )
            })
        for (name, value) in commentLinkAttributes {
            rules[Array("a".utf8), default: [:]][Array(name.utf8)] = .fixed(Array(value.utf8))
        }
        return rules
    }()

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
