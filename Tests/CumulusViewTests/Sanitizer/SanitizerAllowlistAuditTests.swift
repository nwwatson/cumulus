import Testing

@testable import CumulusView

/// The allowlist against the upstream lists vendored in `Fixtures/upstream/`
/// (rails-html-sanitizer 1.7.1, loofah 2.25.2, actiontext 8.1.3.1, lexxy
/// 0.9.32, and Prose's `config/initializers/action_text.rb`). Every
/// difference must be in one of the tables below with its reason; adding or
/// removing an allowlist entry without recording it here fails. The comment
/// preset's tables (ADR 0065) are checked against Prose's
/// `app/helpers/comments_helper.rb`. The prose version of these tables is
/// `docs/security/html-sanitizer-audit.md`.
@Suite("HTMLSanitizer allowlist audit")
struct SanitizerAllowlistAuditTests {
    /// Reads `[section]` lists out of one vendored upstream file.
    static func sections(_ file: String) throws -> [String: [String]] {
        var result: [String: [String]] = [:]
        var current: String?
        for line in try SanitizerFixtures.text("upstream/\(file).txt").split(separator: "\n") {
            if line.hasPrefix("#") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                current = String(line.dropFirst().dropLast())
                result[current!] = []
            } else if let current {
                result[current, default: []].append(String(line))
            }
        }
        return result
    }

    static func list(_ file: String, _ section: String) throws -> Set<String> {
        let names = try #require(try sections(file)[section], "\(file).txt has no [\(section)]")
        #expect(Set(names).count == names.count, "\(file).txt [\(section)] repeats a name")
        return Set(names)
    }

    // MARK: - Ours

    static var ourElements: Set<String> {
        Set(SanitizerAllowlist.keptElementNames).union(SanitizerAllowlist.tableElementNames)
            .union(SanitizerAllowlist.formattingElementNames)
            .union(["iframe", "action-text-attachment"])
    }

    static var ourAttributes: Set<String> {
        SanitizerAllowlist.elementAttributes.values.reduce(Set(SanitizerAllowlist.globalAttributeNames)) {
            $0.union($1.keys)
        }.union(SanitizerAllowlist.attachmentAttributes.keys)
    }

    static var ourSchemes: Set<String> {
        Set(
            (SanitizerURL.linkSchemes + SanitizerURL.imageSchemes).map { String(decoding: $0, as: UTF8.self) }
        )
    }

    // MARK: - Recorded differences

    /// In Prose's effective tag list, not in ours.
    /// Empty since ADR 0075 kept `action-text-attachment` (with attachment
    /// kinds).
    static let elementsProseHasAndWeDropped: [String: String] = [:]

    /// In ours, not in Prose's effective tag list.
    static let elementsWeAddedOverProse: [String: String] = Dictionary(
        uniqueKeysWithValues: SanitizerAllowlist.tableElementNames.map {
            (
                $0,
                "ADR 0075 decision 8 (owner, 2026-12-15): tables are kept; production Prose strips them "
                    + "because its initializer overwrites Lexxy's widening"
            )
        }
            + SanitizerAllowlist.formattingElementNames.map {
                ($0, "ADR 0093 (owner, 2026-12-23): Lexxy's strikethrough and underline; Prose strips them")
            })

    /// In Prose's effective attribute list, not in ours.
    static let attributesProseHasAndWeDropped: [String: String] = [
        "abbr":
            "decision 2: Rails' global list; td is kept since ADR 0075, but abbr still is not (no Prose body uses <td abbr>)",
        "name": "decision 2: DOM clobbering; old <a name> anchors lose their name",
        "xml:lang": "decision 2: Rails' global list; lang covers it",
        "previewable":
            "ADR 0075 decision 2: an editor hint; editorHTML writes it back for Lexxy, the stored element drops it",
        "content":
            "ADR 0075 decision 1 and T3: serialized HTML inside an attribute; the expansion re-derives it",
    ]

    /// In ours, not in Prose's initializer list.
    static let attributesWeAddedOverProse: [String: String] = [
        "id":
            "decision 3: Prose adds id in posts/show.html.erb's second sanitize, not the initializer; "
            + "ours keeps it only on h2-h4 and only TocExtractor's pattern",
        "colspan": "ADR 0075 decision 8: on th and td, digits, at most 1000",
        "rowspan": "ADR 0075 decision 8: on th and td, digits, at most 1000",
    ]

    /// Lexxy 0.9.32's server-side additions (`lexxy.sanitization`) that we do
    /// not keep: planned losses.
    static let lexxyServerLosses: [String: String] = [
        "video": "not in ADR 0031's list; Prose embeds video through the YouTube partial",
        "audio": "not in ADR 0031's list",
        "source": "not in ADR 0031's list (child of video/audio)",
        "embed": "decision 2: dropped with its content (plugin content is not text)",
        "controls": "with video/audio",
        "poster": "with video",
        "data-language": "decision 2: every data-* attribute is dropped; code blocks lose their language",
        "style": "decision 2: CSS is a second language to sanitize; highlight colours are lost",
        "value": "planned loss: <li value> numbering is lost",
        "start": "planned loss: <ol start> numbering is lost",
    ]

    /// Attributes in Action Text's `ATTRIBUTES` or Lexxy's
    /// `[client-attachment-attributes]` that a kept `<action-text-attachment>`
    /// does not keep (ADR 0075 decision 2).
    static let attachmentAttributesDropped: [String: String] = [
        "href": "decision 2 and T5: the element is never a URL sink; always dropped",
        "previewable": "decision 2: an editor hint, written back by RichText.editorHTML",
        "content": "decisions 1 and 2, T3: serialized HTML; the expansion re-derives it",
        "data-sgid": "decision 2: every data-* is dropped; sgid is the reference",
        "data-direct-upload-id": "decision 2: every data-* is dropped; an upload's transient id",
    ]

    /// Lexxy 0.9.32's client-side DOMPurify attributes we do not keep.
    static let lexxyClientLosses: [String: String] = [
        "contenteditable": "editor-only state; never meaningful in a published body",
        "style": "decision 2: CSS is a second language to sanitize",
    ]

    // MARK: - Tests

    @Test("the vendored Rails tag list is the ADR's element list minus figure and figcaption")
    func railsTags() throws {
        let rails = try Self.list("rails-html-sanitizer-1.7.1", "tags")
        #expect(rails.count == 43)
        #expect(Set(SanitizerAllowlist.keptElementNames) == rails.union(["figure", "figcaption"]))
    }

    @Test("every element difference from Prose's effective list is recorded")
    func elements() throws {
        let prose = try Self.list("rails-html-sanitizer-1.7.1", "tags")
            .union(Self.list("prose-action-text", "added-tags"))
        #expect(prose.subtracting(Self.ourElements) == Set(Self.elementsProseHasAndWeDropped.keys))
        #expect(Self.ourElements.subtracting(prose) == Set(Self.elementsWeAddedOverProse.keys))
    }

    @Test("every attribute difference from Prose's effective list is recorded")
    func attributes() throws {
        let prose = try Self.list("rails-html-sanitizer-1.7.1", "attributes")
            .union(Self.list("prose-action-text", "added-attributes"))
        #expect(prose.subtracting(Self.ourAttributes) == Set(Self.attributesProseHasAndWeDropped.keys))
        #expect(Self.ourAttributes.subtracting(prose) == Set(Self.attributesWeAddedOverProse.keys))
    }

    @Test("Prose's initializer adds to Action Text's defaults, which add to Rails'")
    func actionTextDefaults() throws {
        let actionText = try Self.list("actiontext-8.1.3.1", "added-tags")
        #expect(actionText == ["action-text-attachment", "figure", "figcaption"])
        #expect(try Self.list("prose-action-text", "added-tags") == actionText.union(["iframe"]))
        #expect(
            try Self.list("prose-action-text", "added-attributes")
                == Self.list("actiontext-8.1.3.1", "added-attributes")
                .union(["frameborder", "allowfullscreen", "allow", "loading"]))
    }

    @Test("our schemes are a subset of Loofah's, and our URL attributes of its URI attributes")
    func schemes() throws {
        let loofah = try Self.list("loofah-2.25.2", "protocols")
        #expect(loofah.count == 27)
        #expect(Self.ourSchemes == ["http", "https", "mailto", "tel"])
        #expect(Self.ourSchemes.isSubset(of: loofah))
        #expect(Set(["href", "src", "cite"]).isSubset(of: try Self.list("loofah-2.25.2", "uri-attributes")))
    }

    @Test("each of Lexxy's server-side additions is kept or recorded as a planned loss")
    func lexxyServer() throws {
        for tag in try Self.list("lexxy-0.9.32", "server-added-tags") {
            #expect(Self.ourElements.contains(tag) || Self.lexxyServerLosses[tag] != nil, "\(tag)")
        }
        for attribute in try Self.list("lexxy-0.9.32", "server-added-attributes") {
            #expect(
                Self.ourAttributes.contains(attribute) || Self.lexxyServerLosses[attribute] != nil,
                "\(attribute)")
        }
        let listed = try Self.list("lexxy-0.9.32", "server-added-tags")
            .union(Self.list("lexxy-0.9.32", "server-added-attributes"))
        #expect(Set(Self.lexxyServerLosses.keys).isSubset(of: listed), "a recorded loss Lexxy does not add")
    }

    @Test("each of Lexxy's client-side attributes is kept or recorded, and its forbidden ones are not kept")
    func lexxyClient() throws {
        for attribute in try Self.list("lexxy-0.9.32", "client-allowed-attributes")
            .union(Self.list("lexxy-0.9.32", "client-img-attributes"))
        {
            #expect(
                Self.ourAttributes.contains(attribute) || Self.lexxyClientLosses[attribute] != nil,
                "\(attribute)")
        }
        for attribute in try Self.list("lexxy-0.9.32", "client-forbid-attributes") {
            #expect(!Self.ourAttributes.contains(attribute), "\(attribute)")
        }
    }

    @Test("each attachment attribute of Action Text and Lexxy is kept on the element or recorded as dropped")
    func attachmentAttributeSubset() throws {
        let ours = Set(SanitizerAllowlist.attachmentAttributes.keys)
        let actionText = try Self.list("actiontext-8.1.3.1", "added-attributes")
        #expect(actionText.count == 12)
        for attribute in actionText {
            #expect(
                ours.contains(attribute) || Self.attachmentAttributesDropped[attribute] != nil, "\(attribute)"
            )
        }
        // `alt` (Lexxy's) is the only name kept beyond Action Text's list.
        #expect(ours.subtracting(actionText) == ["alt"])
        // `url` is kept, but only on a remote image (no sgid).
        #expect(SanitizerAllowlist.attachmentAttributes["url"] == .url(schemes: SanitizerURL.imageSchemes))
        let lexxy = try Self.list("lexxy-0.9.32", "client-attachment-attributes")
        #expect(lexxy.count == 14)
        for attribute in lexxy {
            #expect(
                ours.contains(attribute) || Self.attachmentAttributesDropped[attribute] != nil, "\(attribute)"
            )
        }
        #expect(
            Set(Self.attachmentAttributesDropped.keys).isSubset(of: actionText.union(lexxy)),
            "a recorded drop that neither list has")
        #expect(Set(Self.attachmentAttributesDropped.keys).isDisjoint(with: ours))
        // The global attributes do not apply to the element.
        for name in SanitizerAllowlist.globalAttributeNames {
            #expect(
                SanitizerAllowlist.rule(
                    forAttribute: Array(name.utf8), on: SanitizerAllowlist.attachmentElementName,
                    policy: .richText)
                    == nil, "\(name)")
        }
    }

    @Test("no data-* attribute and no on* handler is ever allowed")
    func noDataOrHandlers() {
        for attribute in Self.ourAttributes {
            #expect(!attribute.hasPrefix("data-") && !attribute.hasPrefix("on"), "\(attribute)")
        }
    }

    // MARK: - The comment preset (ADR 0065)

    @Test("the comment lists are Prose's comments_helper.rb lists")
    func commentListIsProses() throws {
        let tags = try Self.list("prose-comments-helper", "tags")
        #expect(tags.count == 15)
        #expect(SanitizerAllowlist.commentKeptElementNames.count == 15)
        #expect(Set(SanitizerAllowlist.commentKeptElementNames) == tags)
        let attributes = SanitizerAllowlist.commentElementAttributes.values.reduce(
            Set(SanitizerAllowlist.commentGlobalAttributeNames)
        ) { $0.union($1.keys) }
        #expect(attributes == ["title", "href"])
        #expect(attributes == (try Self.list("prose-comments-helper", "attributes")))
    }

    @Test("the comment preset is narrower than the rich-text one, and writes only the fixed link pair")
    func commentIsNarrowerThanRichText() {
        let comment = SanitizerAllowlist.commentKeptElementNames
        #expect(Set(comment).isSubset(of: SanitizerAllowlist.keptElementNames))
        #expect(
            Set(SanitizerAllowlist.commentGlobalAttributeNames).isSubset(
                of: SanitizerAllowlist.globalAttributeNames))
        #expect(Array(SanitizerAllowlist.commentElementAttributes.keys) == ["a"])
        #expect(
            SanitizerAllowlist.commentElementAttributes["a"] == [
                "href": .url(schemes: SanitizerURL.linkSchemes)
            ])
        let dropped = Set(
            SanitizerAllowlist.rawTextDroppedElementNames + SanitizerAllowlist.nestedDroppedElementNames
                + ["plaintext", "embed", "iframe"])
        #expect(Set(comment).isDisjoint(with: dropped))
        #expect(SanitizerAllowlist.commentLinkAttributes.map(\.name) == ["rel", "target"])
        #expect(SanitizerAllowlist.commentLinkAttributes.map(\.value) == ["nofollow noopener", "_blank"])
    }
}
