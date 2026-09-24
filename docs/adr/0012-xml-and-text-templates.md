# 0012 — XML and plain-text templates: the file extension picks the content type

**Status:** accepted · 2026-09-24 · extends 0002, 0006 and 0007 (supersedes none)

ADR 0006 fixed `Rendered`'s `Content-Type` to `text/html; charset=utf-8`, and
`CumulusTemplatePlugin` compiles only `.html`. Three Prose routes are not HTML:
`/feed` (RSS 2.0, `feeds/index.xml.builder`), `/sitemap`
(`sitemaps/index.xml.builder`) and `/robots` (`robots/index.text.erb`). Port
#126 cannot write them without hand-building a `Response`, the workaround
#11/#50 retired. Decided in issue #118 (option (a) of the two it priced).

**The decision.** The same template compiler reads three more extensions
under `views/`. `.xml` and `.rss` are XML templates and `.txt` is a plain-text
template. The extension fixes the content type, and so does the Swift type the
compiler emits. The controller spells `render(_:)` exactly as it does for
HTML, so there is no `as:` argument and no per-request format negotiation.

| Extension | Protocol | Buffer | `Content-Type` |
|---|---|---|---|
| `.html` | `Template` (unchanged) | `HTMLBuffer` | `text/html; charset=utf-8` (ADR 0006) |
| `.xml` | `XMLTemplate` | `XMLBuffer` | `application/xml; charset=utf-8` |
| `.rss` | `XMLTemplate` | `XMLBuffer` | `application/rss+xml; charset=utf-8` |
| `.txt` | `TextTemplate` | `TextBuffer` | `text/plain; charset=utf-8` |

M1 gets these three content types and no others. JSON, Atom and `Accept`
negotiation have no M1 pull.

## The app developer's code (the #126 port)

The Prose sources come first, since they are the requirements. What follows is
their port. `Current.site` is #113's spelling (not yet decided), the model
fields are #121's, and `rfc822` is a Prose app helper (see "Not provided"
below).

```html
<!-- app/views/feeds/index.rss — Rails: feeds/index.xml.builder -->
@template(site: SiteSetting, posts: [Post], authors: [ObjectID: Identity], categories: [ObjectID: Category], tags: [ObjectID: Tag])
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>{ site.name }</title>
    <description>{ site.description }</description>
    <link>{ site.baseURL }/</link>
    <atom:link href="{ site.baseURL }/feed" rel="self" type="application/rss+xml"/>
    <language>en</language>
    @for post in posts {
    <item>
      <title>{ post.title }</title>
      @if let summary = post.seoDescription {
      <description>{ summary }</description>
      }
      <content:encoded>{ post.bodyHTML.value }</content:encoded>
      <pubDate>{ post.publishedAt?.rfc822 }</pubDate>
      <link>{ site.baseURL }/posts/{ post.slug }</link>
      <guid>{ site.baseURL }/posts/{ post.slug }</guid>
      <dc:creator>{ authors[post.authorID]?.displayName }</dc:creator>
      @if let categoryID = post.categoryID, let category = categories[categoryID] {
      <category>{ category.name }</category>
      }
      @for tagID in post.tagIDs {
      <category>{ tags[tagID]?.name }</category>
      }
    </item>
    }
  </channel>
</rss>
```

```html
<!-- app/views/sitemaps/index.xml — Rails: sitemaps/index.xml.builder -->
@template(baseURL: String, pages: [Page], posts: [Post], categories: [Category], tags: [Tag])
<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url>
    <loc>{ baseURL }/</loc>
    <changefreq>daily</changefreq>
    <priority>1.0</priority>
  </url>
  @for page in pages {
  <url>
    <loc>{ baseURL }/{ page.slug }</loc>
    <lastmod>{ page.updatedAt.formatted(.iso8601) }</lastmod>
    <changefreq>monthly</changefreq>
    <priority>0.5</priority>
  </url>
  }
  <!-- posts (0.8, weekly), categories (0.6), tags (0.5): the same shape -->
</urlset>
```

```html
<!-- app/views/robots/index.txt — Rails: robots/index.text.erb -->
@template(blockCrawlers: Bool, sitemapURL: String)
User-agent: *
@if blockCrawlers {
Disallow: /
} @else {
Allow: /
Disallow: /admin/
Disallow: /mcp
}

Sitemap: { sitemapURL }
```

```swift
// Sources/Prose/Controllers/FeedsController.swift
struct FeedsController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        let posts = try await Post.live.byPublicationDate.limit(20).all(on: req.db)
        // … authors / categories / tags keyed by id (#121) …
        return render(FeedsIndex(site: Current.site, posts: posts, authors: authors, categories: categories, tags: tags))
    }
}

struct RobotsController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(RobotsIndex(blockCrawlers: Current.site.blockCrawlers, sitemapURL: Current.site.baseURL + "/sitemap.xml"))
    }
}
```

In tests, `FeedsIndex(…).renderedXML()` and `RobotsIndex(…).renderedText()`
return the same bytes a response carries. They sit beside `renderedHTML()`
and play the part of Rails' `render_to_string`.

## The surface

```swift
// CumulusView — no Vapor, as RenderContext's fence requires
public enum XMLMediaType: Sendable { case xml, rss }

public protocol XMLTemplate: Sendable {
    static var mediaType: XMLMediaType { get }        // emitted from the extension
    func render(into buffer: inout XMLBuffer, context: RenderContext)
}
public protocol TextTemplate: Sendable {
    func render(into buffer: inout TextBuffer, context: RenderContext)
}
public struct XMLBuffer: Sendable { /* raw(StaticString); text(String | some CustomStringConvertible | Optional) */ }
public struct TextBuffer: Sendable { /* the same members; text(_:) appends verbatim */ }

// CumulusCore
extension Controller {
    public func render<Document: XMLTemplate>(_ document: Document, status: HTTPStatus = .ok) -> RenderedXML<Document>
    public func render<Document: TextTemplate>(_ document: Document, status: HTTPStatus = .ok) -> RenderedText<Document>
}
public struct RenderedXML<Document: XMLTemplate>: AsyncResponseEncodable, Sendable { … }
public struct RenderedText<Document: TextTemplate>: AsyncResponseEncodable, Sendable { … }
```

`RenderedXML` and `RenderedText` follow ADR 0006's `Rendered` exactly. The
render is deferred to `encodeResponse(for:)`, the body is a `.buffer` copied
from the buffer's bytes with no `String` in between, and the status comes
from `render(_:status:)`. Actions return `some AsyncResponseEncodable`, so app
code never names these sibling types.

## Decided edges

- **Escaping is a property of the buffer, so it is fixed at compile time.**
  `XMLBuffer.text` uses `HTMLBuffer`'s five-character escaper: `&amp;`,
  `&lt;`, `&gt;` and `&quot;` are predefined XML entities, and `&#39;` is a
  numeric character reference, so everything that escaper produces is
  well-formed XML. `TextBuffer.text` appends verbatim. A `text/plain` body is
  not parsed as markup, so escaping would only corrupt it (an `&` in a URL
  would become `&amp;`).
- **`SafeHTML` does not reach XML or text raw.** Neither buffer has a
  `SafeHTML` overload, and `SafeHTML` is deliberately not
  `CustomStringConvertible`, so `{ post.bodyHTML }` in a `.rss` fails to
  compile. The author writes `{ post.bodyHTML.value }`, which escapes, and
  `content:encoded` then holds HTML as XML text. Rails' builder does the same
  to `post.content.to_s`. Without this rule, trusted HTML (`<br>`, `&nbsp;`)
  would be spliced raw into the feed and the feed would be malformed. Trust
  in `SafeHTML` means safe as HTML, not as XML. `XMLBuffer`'s doc comment
  carries the same must-not-gain list `SafeHTML` has.
- **No raw door beyond literals.** `raw(StaticString)` is the only unescaped
  append in either buffer. No `SafeXML` exists, because nothing pulls one.
  `<![CDATA[ … ]]>` stays literal-only (ADR 0005 already refuses `{ }` inside
  it), so a dynamic body goes through escaping.
- **The lexer, per format.** XML templates use the existing markup scanner
  unchanged. It already accepts the `<?xml …?>` prolog, namespaced names
  (`atom:link`, `content:encoded`, `dc:creator`) and self-closing elements,
  and it refuses `{ }` inside `<?…?>`. The probe for #118 confirmed all of
  this. Its HTML-only refusals (`<script>`, `<style>`) over-refuse in XML,
  which does no harm because Prose's vocabularies use neither element. `.txt`
  runs with the markup scanner off: every byte outside `@directives` and
  `{ }` is literal, including `<` and any capitalised word after it.
- **Whitespace rules for non-HTML formats (`.xml`, `.rss`, `.txt`).** There
  are two, and both come from Rails:
  1. The line break that ends the `@template(…)` line is not output. `<?xml`
     must be the document's first byte, since a byte before the XML
     declaration makes it ill-formed, and today's compiler emits a leading
     `\n`.
  2. A line whose only content is directive syntax is dropped along with its
     line break. Directive syntax here means `@if … {`, `} @else if … {`,
     `} @else {`, `@for … {`, `@switch … {`, `@case …`, `@default` and `}`, plus
     whitespace. This is Erubi's `trim` rule, which Rails applies to
     `robots/index.text.erb`. In `robots.txt` a blank line ends a record, so
     the rule is about correctness, not cosmetics. With it, the robots
     template above renders byte-for-byte what Prose serves.

  HTML keeps today's whitespace. Changing it would churn all 74 goldens for
  bytes no browser shows.
- **HTML-only features are refused in XML and text.** The compiler refuses
  component tags, `@layout`, `@children`, slots, and any `.xml`/`.rss`/`.txt`
  under `components/` or `layouts/`, each with a diagnostic that names the
  file. In an XML template, a capitalised tag gets "components are HTML-only"
  rather than swiftc's buffer-type mismatch. Capitalised XML element names are
  therefore unavailable, and nothing in Prose needs them.
- **Type names (extends 0007).** ADR 0007's rule now reads "the view path
  minus its template extension": `feeds/index.rss` → `FeedsIndex`,
  `robots/index.txt` → `RobotsIndex`. Two templates whose stems collide
  (`feeds/index.html` and `feeds/index.rss`) would name the same type. The
  plugin reports this as a build error that names both files, and it happens
  before either file compiles. Generated file names keep the extension
  (`feeds/index.rss.swift`), so build outputs never collide.
- **Plugin discovery.** Under `views/`, every `.html`, `.xml`, `.rss` and
  `.txt` file is a template. Outside `views/`, an `.html` is still an error
  (ADR 0007). `.xml`, `.rss` and `.txt` files there are ignored, because
  those extensions are routinely fixtures and resources rather than
  templates.
- **URLs are literal routes, with no `(.:format)` suffix.** Rails serves
  `/robots.txt` and `/sitemap.xml` through its optional format segment.
  Cumulus has none, so #111 or #126 registers each URL crawlers and
  subscribers actually hit: `/robots.txt`, `/sitemap.xml` and `/feed`, plus
  `/feed.xml` if any existing subscriber uses it. The extension on the
  template does not create a route.

## Rails analogue and the divergence

The Rails pieces are `respond_to { |format| format.xml }`, `*.xml.builder`
templates, `*.text.erb` templates, and `render plain:`. Cumulus diverges in
four ways:

1. The format belongs to the template's type and is fixed when it compiles.
   A route serves one content type, and a feed cannot be served as HTML,
   because an `XMLTemplate` is not a `Template` and no `render` overload
   bridges the two.
2. XML is written as XML through the HTML-first compiler (ADR 0002), not
   generated through a Ruby DSL.
3. Escaping is chosen by the buffer's type rather than a runtime flag, and
   that is why `SafeHTML` has to be unwrapped on purpose before it can go
   into a feed.
4. Prose serves its feed as `application/xml`, a side effect of
   `format: :xml`. The port serves `application/rss+xml`, which matches the
   type the feed's own `atom:link rel="self"` declares and what #126 expects.

## Not provided

There is no framework date helper. `Time#rfc822` in Rails is an
ActiveSupport core extension. The Prose port writes
`extension Date { var rfc822: String }` in app code, using an `en_US_POSIX`
formatter. A framework helper can wait until a second caller needs one. ISO
8601 already ships in Foundation (`.formatted(.iso8601)`).

## Rejected

- **(b) A Swift XML result builder (`XML { Element("rss") { … } }`)**,
  which is Rails' builder analogue. It adds a second way to produce markup
  that sits beside HTML-first templates. It does nothing for `robots.txt`, so
  text templates would still be needed. Long builder bodies also cost the
  type-checker time.
- **`render(page, as: .xml)` at the call site.** The content type would be a
  convention the caller follows rather than a fact of the type, so an HTML
  template could be served as `text/plain` and a feed as HTML.
- **One `Template` protocol with a `static var contentType` requirement that
  defaults to HTML.** XML templates would inherit `HTMLBuffer`'s raw
  `SafeHTML` overload, which splices HTML into the feed and makes it
  malformed. Cross-format component calls would also type-check. It is more
  magic than it's worth, given that three separate protocols cost only a
  handful of lines.
- **Applying the whitespace rules to HTML as well.** It would give one rule
  everywhere, but it churns every golden and changes no rendered page. HTML
  can adopt the rules when something like a `<pre>` pulls for it.
- **A hand-built `Response` in the controller for robots.** This is the
  workaround #50 retired.

## Consequences

- **CumulusView** gains `XMLTemplate`, `TextTemplate`, `XMLMediaType`,
  `XMLBuffer` and `TextBuffer`, plus `renderedXML()` and `renderedText()`.
  The two buffers share `HTMLBuffer`'s byte storage and escaper through
  `package` helpers. The escaper is not duplicated.
- **CumulusCore** gains `RenderedXML`, `RenderedText` and the two `render`
  overloads. `Rendered` and ADR 0006's HTML contract are unchanged.
  `CumulusCoreTests` pins all three new `Content-Type` headers, each with
  `charset=utf-8`.
- **CumulusTemplates** gains a template format read from the view path's
  extension. With it come the text-mode lexer (scanner off), the two
  whitespace rules, the HTML-only-feature refusals, codegen for the
  `XMLTemplate`/`TextTemplate` conformance with `mediaType`, and
  `TemplateTypeName.derive` stripping any template extension. Goldens pin an
  XML template with a prolog, a namespaced element, a self-closing element
  and an escaped HTML body. A diagnostic golden pins `{ }` inside
  `<?xml …?>`, and further goldens pin the trim rules for `.txt` and the
  refusals.
- **CumulusTemplatePlugin** gains the extension set, the stem-collision error
  and extension-keeping output names.
- **CumulusFixtures** gains Prose-shaped feed, sitemap and robots templates
  built on fixture data, and a test pins their bodies byte-for-byte. #126
  ports against that known output.
- The cumulus-conventions skill documents the formats, the `SafeHTML` rule
  and the trim rules.
- There is no new dependency, no migration, and the package graph is
  unchanged.
