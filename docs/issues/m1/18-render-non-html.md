---
title: "Gap: non-HTML responses from a controller — RSS/XML feed, XML sitemap, text robots"
labels: [complexity:high, area:core, area:templates, area:view, kind:gap, needs-adr]
depends_on: []
---
## Milestone & why now
M1. Three Prose routes are not HTML: `/feed` (RSS 2.0,
`app/views/feeds/index.xml.builder`), `/sitemap` (`sitemaps/index.xml.
builder`), `/robots` (`robots/index.text.erb`). ADR 0006 fixed
`Rendered`'s content type to `text/html` and the plugin compiles only
`.html`. The port (26) cannot write these three today without hand-building
a `Response` — the exact workaround #11/#50 retired.

## App-developer API
Candidates the ADR must price — not a decision:

```html
<!-- (a) app/views/feeds/index.xml — an XML template through the same compiler -->
@template(site: SiteSetting, posts: [Post], authors: [ObjectID: Identity])
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:content="http://purl.org/rss/1.0/modules/content/">
  <channel>
    <title>{ site.name }</title>
    @for post in posts {
      <item>
        <title>{ post.title }</title>
        <content:encoded>{ post.bodyHTML.rawValue }</content:encoded>   <!-- escaped String: valid XML -->
        <pubDate>{ post.publishedAt!.rfc822 }</pubDate>
      </item>
    }
  </channel>
</rss>
```
```swift
// controller
render(FeedsIndex(…), as: .xml)          // or: the template's extension decides the content type
render(RobotsIndex(blockCrawlers: …), as: .plainText)
```

```swift
// (b) no template — a small XML result builder in Swift, Rails' `builder` analogue
render(XML { Element("rss") { … } }, as: .xml)
```

Questions: does the lexer accept `<?xml …?>` (the skill says `{ }` is
refused inside `<?…>`, so it is at least tokenised), namespaced tag names
(`atom:link`, `content:encoded`), and self-closing XML elements? Does
escaping differ (XML has no `&nbsp;`; the HTML escaper's set is a superset,
so escaped output is valid XML — confirm)? How does the plugin discover
`.xml`/`.txt` templates and name their types (`FeedsIndex` from
`feeds/index.xml` — ADR 0007's rule says the path names the type, so the
extension must not collide with an `.html` of the same stem)? Option (a)
touches the compiler and the plugin (golden blast radius → high); option
(b) touches nothing in the compiler but adds a second way to produce
markup. "More magic than it's worth" for (a) is a legitimate verdict.

## Rails analogue / deliberate divergence
`respond_to`/`format.xml` + `builder` templates + `render plain:`.
Divergence: no per-request format negotiation — a route serves one type,
declared once; the content type is a property of the template (or of the
`render` call), checked at compile time, so a feed can never be served as
HTML by accident.

## Acceptance Criteria
- [ ] An ADR (`docs/adr/0012-…`) decides (a) or (b), the `render`
      spelling, and the content-type list for M1 (`application/rss+xml`,
      `application/xml`, `text/plain` — nothing else).
- [ ] `Rendered` (or its sibling) emits the chosen `Content-Type` with
      `charset=utf-8`; `VaporTesting` asserts all three.
- [ ] If (a): goldens for an XML template with a prolog, a namespaced
      element, a self-closing element, an escaped HTML body; a diagnostic
      golden for `{ }` inside `<?xml …?>`; the plugin compiles `.xml` and
      `.txt` under `views/`; a `.html` and `.xml` sharing a stem is a
      compile-time diagnostic naming both files.
- [ ] If (b): the builder escapes text and attribute values, supports
      namespaced names and CDATA, and renders into `HTMLBuffer` (no
      intermediate `String`, same rule as layouts).
- [ ] Either way, the Prose feed, sitemap and robots bodies (fixture
      data) are pinned byte-for-byte in a test, so 26 ports against a
      known output.

## Tests
Golden (if a). Unit for the builder (if b). `CumulusCoreTests` for
content types.

## Out of scope
Content negotiation (`Accept`), JSON rendering (no M1 pull; M5's API),
Atom (Prose emits RSS 2.0 with an `atom:link` self reference only).
