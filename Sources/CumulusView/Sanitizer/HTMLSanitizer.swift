/// Turns untrusted rich text (an editor's HTML) into `SafeHTML` (ADR 0031),
/// or, through `HTMLSanitizer.comment`, a visitor's rendered Markdown
/// (ADR 0065).
///
/// Rails analogue: `Rails::HTML5::SafeListSanitizer`, i.e. the `sanitize`
/// view helper with Action Text's `allowed_tags` and `allowed_attributes`.
/// The divergences are deliberate:
///
/// - Rails sanitizes in the view on every render; for rich text, here a
///   model sanitizes once, on save, and stores the `SafeHTML` the type says
///   was cleaned. `.comment` runs on render from stored Markdown (ADR 0065).
/// - Rails' lists are global and mutable (`allowed_tags=` in an
///   initializer); here the rules are fixed. The rich-text policy has one
///   knob, `embeds`, a `Sendable` value an app names (`HTMLSanitizer.post`);
///   the comment preset has none.
/// - Rails parses into a Nokogiri tree and scrubs it; this tokenizes and
///   writes a small canonical grammar, so safety rests on what is written,
///   not on parsing exactly as a browser does.
///
/// The rich-text policy is Rails' default safelist plus `figure` and `figcaption`,
/// with attributes per element, only `http`, `https`, `mailto` and `tel`
/// URLs (`http` and `https` for images), no `style`, no `data-*` (so no
/// `data-turbo-method`), and no `id` outside `h2`–`h4`. Elements whose
/// content is not text (`script`, `style`, `svg`, `noscript`, …) go with
/// their content; any other element outside the list loses its tag and
/// keeps its text. `docs/adr/0031-html-sanitizer.md` lists every rule.
///
/// ```swift
/// extension HTMLSanitizer {
///     static let post = HTMLSanitizer(embeds: [.youTube])
/// }
/// post.bodyHTML = HTMLSanitizer.post.sanitize(draft.bodyHTML)
/// ```
public struct HTMLSanitizer: Sendable {
    /// An `<iframe>` source the sanitizer admits: `src` must be exactly
    /// `https://` + `host` + `pathPrefix` + an id of 1–64 characters from
    /// `[A-Za-z0-9_-]`, with no port, userinfo, query or fragment.
    ///
    /// Rails analogue: none. Prose widens Rails' list with `iframe` for its
    /// YouTube partial; here the widening names the one source it is for.
    ///
    /// `host` must be non-empty and use only `a`–`z`, `0`–`9`, `.` and `-`
    /// (lowercase: it is compared byte for byte), and `pathPrefix` must start
    /// with `/`. **An invalid `Embed` matches nothing**: it is not an error
    /// and is not repaired, so every iframe is dropped as if it were absent.
    /// That is why `Embed(host: "www.youtube.com", pathPrefix: "")` cannot
    /// admit `https://www.youtube.comevil…`, and why
    /// `Embed(host: "WWW.YOUTUBE.COM", pathPrefix: "/embed/")` admits
    /// nothing at all.
    public struct Embed: Sendable, Hashable {
        let host: [UInt8]
        let pathPrefix: [UInt8]

        /// An embed for iframes served from `https://` + `host` +
        /// `pathPrefix` + an id, such as `Embed(host: "www.youtube.com",
        /// pathPrefix: "/embed/")`. Both strings are kept byte for byte:
        /// nothing is lowercased or normalized, and an invalid pair is not
        /// an error but an `Embed` that matches nothing.
        ///
        /// Rails analogue: none; Prose adds `iframe` to `allowed_tags` and
        /// admits any `src` with an allowed scheme.
        public init(host: String, pathPrefix: String) {
            self.host = Array(host.utf8)
            self.pathPrefix = Array(pathPrefix.utf8)
        }
    }

    /// One thing `sanitize` removed, in document order.
    ///
    /// Rails analogue: none; Loofah's scrubbers remove nodes without
    /// reporting them.
    public struct Removal: Sendable, Equatable {
        /// What was removed. Names are lowercased, as the tokenizer reads
        /// them.
        ///
        /// Rails analogue: none.
        public enum Kind: Sendable, Equatable {
            /// An element that was stripped (text kept), dropped with its
            /// content, or flattened because it was nested too deep. Also a
            /// start or end tag that the end of input cut off (`<p title="x`
            /// with no closing quote): the tag and everything after it are
            /// dropped, as a browser drops them.
            case element(String)
            /// An attribute present in the input and absent from, or
            /// narrowed in, the output.
            case attribute(element: String, name: String)
            /// A comment, doctype, processing instruction, CDATA section or
            /// other `<!…>` declaration.
            case comment
            /// The input or the output reached `maximumBytes` (4 MiB) and the
            /// rest was cut at a token boundary. Reported once.
            case truncated
        }

        /// What was removed: an element, an attribute, a comment, or the
        /// part of a body that did not fit under the 4 MiB limit.
        public let kind: Kind

        init(kind: Kind) {
            self.kind = kind
        }
    }

    /// Nesting deeper than this is flattened: the start tag is removed and
    /// its content kept.
    static let maximumDepth = 256

    /// Input over this many UTF-8 bytes is truncated, and output never
    /// exceeds it.
    static let maximumBytes = 4 * 1024 * 1024

    let policy: SanitizerPolicy
    let embeds: Set<Embed>
    let depthLimit: Int
    let byteLimit: Int

    /// Rich text: Rails' default safelist plus `figure`/`figcaption`, narrowed
    /// as ADR 0031 decision 2 lists. `embeds` admits `<iframe>` whose `src` is
    /// exactly `https://<host><pathPrefix><id>`; none by default.
    ///
    /// Rails analogue: `Rails::HTML5::SafeListSanitizer.new` with Action
    /// Text's `allowed_tags` and `allowed_attributes`, fixed here rather than
    /// passed in.
    public init(embeds: Set<Embed> = []) {
        self.init(
            policy: .richText, embeds: embeds, maximumDepth: Self.maximumDepth,
            maximumBytes: Self.maximumBytes)
    }

    /// Visitor-written Markdown, rendered to HTML: Prose's
    /// `sanitize_markdown`. Keeps `p strong em a code pre ul ol li
    /// blockquote br h1 h2 h3 del`, `href` on `a`, `title` on any kept
    /// element, and gives every `a` `rel="nofollow noopener"` and
    /// `target="_blank"` as its first two attributes, whatever the input
    /// said and whether or not its `href` survived.
    ///
    /// `href` follows the rich-text link rule: `http`, `https`, `mailto`,
    /// `tel` or no scheme, after entity decoding. Every other element
    /// loses its tag and keeps its text, or, when its content is not text
    /// (`script`, `svg`, `iframe`, …), goes with its content; `img` and
    /// `hr` leave nothing. There are no embeds and no knob.
    ///
    /// Run it on render, from the stored Markdown, as Prose does: the
    /// source of truth is the Markdown, not HTML (ADR 0065).
    ///
    /// ```swift
    /// var bodyHTML: SafeHTML {
    ///     HTMLSanitizer.comment.sanitize(HTMLFormatter.format(body))
    /// }
    /// ```
    ///
    /// Rails analogue: `sanitize(html, tags: ALLOWED_TAGS, attributes:
    /// ALLOWED_ATTRIBUTES)` followed by a `gsub` adding `rel` and `target`.
    public static let comment = HTMLSanitizer(
        policy: .comment, embeds: [], maximumDepth: maximumDepth, maximumBytes: maximumBytes)

    /// Lets tests lower the limits and choose the policy.
    init(
        policy: SanitizerPolicy = .richText, embeds: Set<Embed>, maximumDepth: Int, maximumBytes: Int
    ) {
        self.policy = policy
        self.embeds = embeds
        self.depthLimit = maximumDepth
        self.byteLimit = maximumBytes
    }

    /// Cleans `html`. Never fails: whatever is not allowed is removed.
    ///
    /// Output is canonical (ADR 0031 decision 4): names lowercased,
    /// attributes double-quoted in source order with the first occurrence of
    /// a name winning, entities decoded and only `&`, `<`, `>` (and U+00A0 as
    /// `&nbsp;`) re-escaped, void elements as `<br>`, unclosed elements
    /// closed, stray end tags dropped. Under `HTMLSanitizer.comment` every
    /// `a` starts with the preset's `rel` and `target`, which a second pass
    /// writes again unchanged. So
    /// `sanitize(sanitize(x).value) == sanitize(x)`.
    ///
    /// Rails analogue: `sanitize(html)` with Action Text's lists; for
    /// `.comment`, Prose's `sanitize_markdown`.
    public func sanitize(_ html: String) -> SafeHTML {
        SafeHTML(trusted: String(decoding: run(html).output, as: UTF8.self))
    }

    /// What `sanitize` would remove from `html`, in document order. Empty
    /// for anything `sanitize` returned, and empty only when no content was
    /// lost. Re-serialization (`<br/>` to `<br>`, quoting, case, entity
    /// spelling), stray end tags, auto-closing and CR/LF folding are not
    /// removals. A tag cut off by the end of input swallows the rest of the
    /// input; it is reported as `.element(name)` (or, when the input was
    /// over `maximumBytes`, as part of `.truncated`). Under
    /// `HTMLSanitizer.comment`, an `a`'s `rel` or `target` is reported only
    /// when its value, ASCII-lowercased, is not the one the preset writes
    /// (`nofollow noopener`, `_blank`).
    ///
    /// Rails analogue: none; Loofah scrubbers do not report what they drop.
    public func removals(in html: String) -> [Removal] {
        run(html).removals
    }

    private func run(_ html: String) -> (output: [UInt8], removals: [Removal]) {
        let usable =
            embeds
            .filter { SanitizerURL.isUsableEmbed(host: $0.host, pathPrefix: $0.pathPrefix) }
            .map { (host: $0.host, pathPrefix: $0.pathPrefix) }
        return SanitizerSerializer.run(
            html, policy: policy, embeds: usable, maximumDepth: depthLimit, maximumBytes: byteLimit)
    }
}
