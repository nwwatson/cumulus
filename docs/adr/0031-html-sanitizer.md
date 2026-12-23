# 0031 — The HTML sanitizer: our own allowlist, canonical output, in CumulusView

**Status:** accepted · 2026-12-04 · extends 0002 and 0013 (SafeHTML); serves
#218; extended by 0065 (the comment preset), 0075 (attachments, tables) and
0093 (strikethrough and underline)

Issue #16. #215 decided that M2 lets an admin type a post's HTML, that public
pages show it as `SafeHTML`, and that the body is cleaned on every save. This
record decides how. Under ADR 0002, whatever turns a request's `String` into
`SafeHTML` is the whole XSS boundary. No CSP stands behind it (Prose has none).

## The Prose need

`Admin::PostsController#create`/`#update` store Lexxy's HTML. Prose never
cleans on save. It cleans on every render, in two places:

- Action Text's content partial runs `sanitize` with
  `ActionText::ContentHelper.allowed_tags` and `allowed_attributes`;
- `posts/show.html.erb` re-sanitizes `TocExtractor#content_with_anchors`
  with `id` added to both lists.

`config/initializers/action_text.rb` widens Rails' safelist with `figure`,
`figcaption`, `iframe`, the attachment element, and `frameborder`,
`allowfullscreen`, `allow`, `loading`. The `iframe` is there for one thing:
`youtube_videos/_youtube_video.html.erb`, rendered from an attachment.

The M1 export (`script/rails-export/lib/prose_export.rb`) is that served,
sanitized HTML, with attachment wrappers removed and images pointed at
`files/`. So every imported body already passed Prose's rules. An admin who
edits an imported post sends it back through ours.

## The surface

```swift
// app/models/Post+Sanitizer.swift (app code)
import CumulusView

extension HTMLSanitizer {
    /// Prose's post bodies: rich text plus YouTube embeds.
    static let post = HTMLSanitizer(embeds: [.youTube])
}

extension HTMLSanitizer.Embed {
    static let youTube = HTMLSanitizer.Embed(host: "www.youtube.com", pathPrefix: "/embed/")
}
```

```swift
// app/models/Post.swift — the only place a submitted body becomes SafeHTML
extension Post {
    mutating func apply(_ draft: Draft) {
        title = draft.title
        // …
        bodyHTML = HTMLSanitizer.post.sanitize(draft.bodyHTML)
    }
}
```

```swift
// #218's derivations, after the sanitizer (decision 3)
let anchored: String = TOC.addAnchors(to: post.bodyHTML.value, headings)  // app code, String → String
post.bodyHTML = HTMLSanitizer.post.sanitize(anchored)                     // back through the gate
```

Framework types, in `CumulusView`:

```swift
/// Rails analogue: `Rails::HTML5::SafeListSanitizer` (`sanitize` helper).
public struct HTMLSanitizer: Sendable {
    public struct Embed: Sendable, Hashable {
        public init(host: String, pathPrefix: String)
    }

    /// Rich text: Rails' default safelist plus figure/figcaption, narrowed
    /// as listed in decision 2. `embeds` admits `<iframe>` whose `src` is
    /// exactly `https://<host><pathPrefix><id>`; none by default.
    public init(embeds: Set<Embed> = [])

    /// Never fails. Output is canonical (decision 4), so
    /// `sanitize(sanitize(x).value) == sanitize(x)`.
    public func sanitize(_ html: String) -> SafeHTML

    /// What `sanitize` would remove, for the re-clean task and tests.
    public func removals(in html: String) -> [Removal]

    public struct Removal: Sendable, Equatable {
        public enum Kind: Sendable, Equatable {
            case element(String), attribute(element: String, name: String), comment
        }
        public let kind: Kind
    }
}
```

There is one preset and one knob. There is no free-form `allowedTags`
list, because there is one caller. M4's comments need a smaller list
(Prose's `sanitize_markdown`). That is when a second preset is designed,
from that code.

### Rails analogue and where we diverge

| Rails | Cumulus | Why |
|---|---|---|
| `sanitize(html)` in the view, every render | `HTMLSanitizer.sanitize` on save, once | #215. The stored value is `SafeHTML`, so the type says it was cleaned. |
| Global, mutable `allowed_tags=` in an initializer | A `Sendable` value: `HTMLSanitizer.post` | No global mutable state under strict concurrency. Rules are visible where they are used. |
| `html_safe` flag on a string | A `SafeHTML` type made by the sanitizer | ADR 0002. A `Draft` field is `String`. Only `sanitize` or a loud `SafeHTML(trusted:)` makes `SafeHTML`. |
| Nokogiri (libxml2 or gumbo) tree, then Loofah scrubbers | A tokenizer and a canonical serializer, no tree | Safety rests on the output grammar, not on parsing like a browser (decision 1). |

## Decisions

### 1. Write our own, in CumulusView. No dependency.

**Survey (2026-12-04).** No Swift package is an HTML sanitizer.

- **SwiftSoup** (scinfu, MIT) is a pure-Swift port of jsoup. It includes
  jsoup's `Cleaner` and its safelists. It is the only ready-made option.
  - Swift 6 support came in 2.10 (July 2025).
  - 2.10.2 removed `Sendable` from several classes, and 2.11 added
    `@unchecked Sendable` back.
  - Its docs still use the old `whitelist` API, so it may not have ported
    jsoup's later Cleaner fixes. jsoup has had Cleaner CVEs: in 2022, a
    `javascript:` URL with control characters got through.
  - We would depend on a port's security fixes lagging upstream's.
  - It brings a whole DOM in for one function.
- **swift-lexbor** (0.3.1, Feb 2026) wraps lexbor, a maintained,
  spec-compliant C HTML5 parser. It is young and has one maintainer.
  - It is a parser only. We would still write the sanitizer.
  - Attacker input would go through C, and every build would compile a C
    target.
- **libxml2** (Foundation's `XMLDocument`, Kanna) parses HTML 4, not HTML5.
  - A parser that splits markup differently from the browser is how
    mutation XSS starts.
  - `XMLDocument` cannot parse HTML on Linux.
- **Another process:**
  - DOMPurify needs Node and jsdom. PRD rules out Node.
  - A Ruby/Loofah sidecar keeps Rails in production, and leaving Rails
    is the point of the port.

**Why our own is safe enough to write.** The usual reason not to write a
sanitizer is that it must parse HTML exactly as the browser does. This one
does not have to. It re-serializes everything into a small canonical grammar
(decision 4):

- text with `&`, `<`, `>` escaped;
- only allowlisted elements, each closed or void, balanced;
- only allowlisted attributes, always double-quoted with `&`, `<`, `>`,
  `"` escaped;
- no comments, doctypes, CDATA, processing instructions, raw-text or
  foreign (SVG/MathML) elements.

The browser parses our output, not the attacker's input. Every HTML5 parser
reads that grammar the same way. A tokenizer bug can then change what an
admin's post looks like. It cannot add a tag or attribute we did not emit.

The remaining risk is in attribute values, URLs most of all. That needs:

- full entity decoding (`javascript&colon;` is a classic);
- the WHATWG named-entity table, generated into a checked-in source file;
- failing closed on anything ambiguous.

**Placement.** CumulusView owns `SafeHTML` and has no dependencies (ADR
0006). The sanitizer is Foundation-free string work, so it lives there. No
new target.

### 2. The allowlist: Prose's effective list, narrowed

Prose's list is Rails' default safelist plus `action_text.rb`. Ours keeps
what Prose's bodies use, and drops what is only there because Rails applies
attributes globally.

**Elements** (contents kept):

```
a abbr acronym address b big blockquote br cite code dd del dfn div dl dt
em figcaption figure h1 h2 h3 h4 h5 h6 hr i img ins kbd li mark ol p pre
samp small span strong sub sup time tt ul var
```

Every other element is removed and its text kept (Loofah's `strip`). The
exception is elements whose content is not text. These are removed with
everything inside them:

```
script style template noscript textarea title xmp noembed noframes
plaintext iframe(not matching an embed) object embed svg math select
```

`<action-text-attachment>` is not allowed. The export already unwraps it,
and nothing in M2 emits one. M5's paste embeds bring this back.

**Attributes**, per element. Rails allows any listed attribute on any
listed tag; ours is per element:

| Element | Attributes |
|---|---|
| any allowed | `class`, `title`, `lang` |
| `a` | `href` (URL) |
| `img` | `src` (URL), `alt`, `width`, `height` (digits), `loading` (`lazy`/`eager`) |
| `blockquote`, `del`, `ins` | `cite` (URL) |
| `time`, `del`, `ins` | `datetime` |
| `h2`, `h3`, `h4` | `id` (decision 3) |
| `iframe` (embed only) | `src`, `title`, `width`, `height`, `frameborder`, `allowfullscreen`, `loading`, `allow` (decision 2b) |

**Deliberately dropped, with reasons:**

- `style`. CSS is a second language to sanitize.
- `name`, and `id` outside headings. They allow DOM clobbering. Old
  `<a name>` anchors in imported bodies lose their name.
- **every `data-*` attribute.** This is the Hotwire-specific hole.
  - `<a href="/admin/posts/x" data-turbo-method="delete">` in a published
    post would make Turbo send a DELETE, with the CSRF token, when an
    admin clicks it.
  - `data-controller` would attach Stimulus controllers.
  - Rails' list happens not to include `data-*`. Here it is a rule, with a
    test.
- `target`, `rel`, `srcset`, `xml:lang`, and Rails' `abbr` and `name`
  attributes.

**URL attributes** (`href`, `src`, `cite`), checked after full entity
decoding:

1. Strip leading and trailing ASCII whitespace and C0 controls.
2. Remove tab, CR and LF anywhere, as the URL parser does.
3. If a `:` comes before any `/`, `?` or `#`, the text before it is the
   scheme. Compare it lowercased.

| Attribute | Allowed |
|---|---|
| `href`, `cite` | `http`, `https`, `mailto`, `tel`, or no scheme (relative, `/…`, `#…`, `//host`) |
| `img src` | `http`, `https`, or no scheme. Never `data:`. |

A failing attribute is dropped. A failing `iframe src` drops the iframe.
Loofah allows about 25 schemes; we allow four.

**2b. Iframes.** An `iframe` is kept only when the `HTMLSanitizer` has an
`Embed` and `src` is exactly:

- `https://`, then
- the embed's host, compared exactly with no port or userinfo, then
- its path prefix, then
- an id of 1–64 characters from `[A-Za-z0-9_-]`, then
- nothing else: no query or fragment.

That matches the YouTube partial. `allow` keeps only tokens from the
partial's list: `accelerometer autoplay clipboard-write encrypted-media
gyroscope picture-in-picture web-share`. The iframe's content is discarded
and it is emitted empty.

**Checking the list against life.** I wrote Rails' default list from
memory: the gems are not installed in this checkout. #16's implementation
must:

- check it against `rails-html-sanitizer` 1.7.1, `loofah` 2.25.2,
  `actiontext` 8.1.3.1 and `lexxy` 0.9.32, as pinned in Prose's
  `Gemfile.lock`;
- pass the **export round-trip test**: every post and page body in a real
  Prose export gives `removals(in:) == []`. Anything that fails is either
  added here with a reason or recorded as a planned loss.

  *Amended 2026-12-04:* no real Prose export exists today, so this check is
  not applicable for M2 (#236, closed as not planned). Its purpose moves to
  #218: a post saved through the Swift admin using each editor feature gives
  `removals(in:) == []`, or each removal is a planned loss. The test stays
  and must be re-run if real Prose content is imported in M5 (#122).
  Details in `docs/security/html-sanitizer-audit.md`.

### 3. Heading `id`s survive every save

`id` is kept on `h2`, `h3`, `h4` only, and only when it matches
`^[a-z0-9]+(-[a-z0-9]+)*$`. That is exactly what Prose's
`TocExtractor#generate_id` produces, including `-2` suffixes. Any other
`id` is dropped.

#218's order on save:

1. `sanitize`;
2. compute `bodyPlain`, reading time and the headings from the clean HTML;
3. rewrite heading ids in app code, `String` → `String`;
4. `sanitize` once more.

The last pass costs one scan and changes nothing when step 3 is correct.
It means app code never writes `SafeHTML(trusted:)` over request data. A
second save finds the ids already there and keeps them. Step 3 then
re-derives them from the heading text, so renaming a heading renames its
anchor, as in Prose.

Ids are not prefixed, to keep Prose's anchor URLs. The accepted cost: a
heading named "Comments" gets `id="comments"`, which can collide with a page
element of that id (same as Prose).

### 4. Cleaning twice gives the same result: canonical output

`sanitize` always emits the same serialization:

- tag and attribute names lowercased;
- attributes in source order, first occurrence wins (HTML5's rule);
- values double-quoted and escaped;
- text with every entity decoded, then only `&`, `<`, `>` re-escaped
  (U+00A0 as `&nbsp;`);
- void elements as `<br>`, not `<br/>`;
- unclosed elements closed at the end of their parent;
- stray end tags dropped;
- nesting deeper than 256 flattened;
- input over 4 MiB truncated at a tag boundary and reported in `removals`.

Canonical output is a fixed point by construction. The test suite checks it
on the whole corpus and on generated inputs:

- `sanitize(sanitize(x).value) == sanitize(x)`;
- the tokenizer, run over any output, finds only allowlisted names.

**Consequence for #218.** The first save of an imported or pasted body may
re-serialize it (`<br/>` becomes `<br>`, entities decoded) with no content
removed. "Round-trips through edit unchanged" therefore means unchanged
from the first save on. The export round-trip test checks that nothing is
*removed*.

### 5. Re-cleaning stored bodies when the rules change

There is no version stamp on each document.

- **Loosening** a rule needs no re-clean.
- **Tightening** one ships with a one-off app task. The task loads every
  post and page and calls `removals(in:)`. Where that is non-empty, it
  re-runs the model's normal save path, so `bodyPlain` and the TOC are
  recomputed. It prints counts by removal kind.
- Running the task twice is harmless, because `sanitize` is idempotent.
- Seeds and the importer keep writing `SafeHTML(trusted:)` (#215), so the
  task is also how an import is checked against the current rules.

That task is app code, written when a rule first tightens. It is not built
now (prime directive 2). How an app runs one-off tasks is not settled
(there is no `rails runner` analogue). That question goes to whichever
milestone first needs it.

## Tests (#16's acceptance)

- **Adversarial corpus**, each payload asserted inert. Sources:
  - the OWASP XSS Filter Evasion Cheat Sheet;
  - PortSwigger's XSS cheat sheet;
  - mXSS cases: `noscript`, `svg`/`math` namespace confusion, `</p>`
    inside foreign content, backtick and unquoted attributes, `<!-->`,
    nested comments;
  - entity-obfuscated schemes;
  - Hotwire's `data-turbo-*`;
  - each payload cited by source.
  - New payloads join the corpus as the standing regression suite.
- **Fixed-point and grammar properties** over the corpus and generated
  input (decision 4).
- **Export round-trip**: no removals on a real Prose export (decision 2;
  not applicable until a real export exists, see its amendment). Until
  then, #218's editor-feature post covers the same loss.
- **Fidelity goldens** for Lexxy output (headings, lists, code blocks,
  figures, links, the YouTube partial), in → out.

## Consequences

- CumulusView gains a tokenizer, an allowlist, a serializer and a
  generated entity table (about 2,200 entries). That is a security-critical
  component we own. Its corpus grows with every report.
- `class` stays allowed, as in Prose, for Lexxy's own classes.
  - With Tailwind on the page, a stolen admin session can therefore style
    a post body to overlay the page.
  - This sits inside #215's accepted risk: such a session can already
    publish any text or link.
  - Revisit before M5 adds non-admin writers (done: ADR 0075, #443; `class`
    stays).
- Prose's look-again points still apply:
  - before M4 comments, which needs a second, smaller preset (done:
    ADR 0065, `HTMLSanitizer.comment`);
  - before M5 adds API tokens, MCP and AI writers, or attachments (done:
    ADR 0075, #443).
- No dependency is added and none is ruled out for later. A future ADR
  could swap the tokenizer for lexbor without changing the surface.

## Rejected

- **SwiftSoup's `Cleaner`.** It works today, but it adds a single-maintainer
  DOM port whose security fixes lag jsoup's, for one function.
- **Bind lexbor (swift-lexbor or vendored).** Parse fidelity is not where
  this design's safety lives, and C parsing attacker input is a cost with
  no matching gain.
- **Sanitize on render as well** (Prose's model, as a backstop). It costs
  CPU on every page view, and a second gate makes the first one's type
  meaningless. #215 chose on-save.
- **A configurable `allowedTags`/`allowedAttributes` API like Rails'.**
  More magic than it's worth with one caller. It invites widening the list
  where the reviewer can't see it.
