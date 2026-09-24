---
title: "Port: RSS feed, XML sitemap, robots.txt"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [18-render-non-html, 21-port-public-models, 12-routes-dsl]
---
## Milestone & why now
M1 — on the epic ("feeds/sitemap/robots"). Readers subscribe to `/feed`;
search engines read `/sitemap` and `/robots`; a read-only production
site without them loses subscribers the day the DNS flips. Sources:
`feeds/index.xml.builder`, `sitemaps/index.xml.builder`,
`robots/index.text.erb`, and their three controllers. Ported through
whatever 18's ADR chose.

## App-developer API
```swift
struct FeedsController: Controller {
  func index(_ req: Request) async throws -> some AsyncResponseEncodable {
    let posts = try await Post.byPublicationDate.limit(20).all(on: req.db)
    let authors = try await Identity.byID(posts.map(\.authorID), on: req.db)
    let categories = …; let tags = …
    return render(FeedsIndex(site: Current.site, posts: posts, authors: authors, …), as: .rss)   // 18's spelling
  }
}
struct SitemapsController: Controller { … Post.byPublicationDate.all, Page.live.all, Category.all, Tag.all … as: .xml }
struct RobotsController: Controller   { … RobotsIndex(blockCrawlers: Current.site.blockCrawlers) … as: .plainText }
```

Base URL: `root_url`/`post_url` need the site's host. Prose uses
`APP_HOST`; the port reads `Current.site.baseURL` (a `SITE_URL` env at
boot, or a `SiteSetting` field imported from `APP_HOST`) — decided in the
PR and recorded, since `Paths` (12) produce paths, not URLs.

## Rails analogue / deliberate divergence
`builder` templates + `format: :xml` defaults. Divergences: `language` is
`Current.site.locale` rather than the hard-coded `"en"` (a Rails bug the
port need not copy — or keep `"en"` and note it); `content:encoded` is the
imported `bodyHTML` escaped as XML text; author pages are still absent
from the sitemap (Rails omits them — keep parity, note it as a candidate).

## Acceptance Criteria
- [ ] `GET /feed` is `application/rss+xml; charset=utf-8`, valid RSS 2.0
      with the `atom:link rel=self`, ≤20 live posts newest-first, each with
      `title`, `description` (`seoDescription` when present),
      `content:encoded` (full body), `pubDate` in RFC 822, `link`/`guid`
      absolute URLs, `dc:creator`, category name, one `category` per tag
      — byte-compared to 18's pinned fixture for the sample export.
- [ ] `GET /sitemap` is `application/xml`, lists root (daily, 1.0), live
      pages (monthly, 0.5, `lastmod` = `updatedAt`), live posts (weekly,
      0.8, `lastmod`), all categories (weekly, 0.6), all tags (weekly, 0.5)
      — same table as `sitemaps/index.xml.builder`; drafts absent.
- [ ] `GET /robots` (and `/robots.txt`) is `text/plain`, `Disallow: /`
      when `blockCrawlers`, else `Allow: /` + `Disallow: /admin/` +
      `Disallow: /mcp`, and the absolute `Sitemap:` line; `cumulus new`'s
      static `public/robots.txt` is removed from the port (it would
      shadow the route — assert the served body is the dynamic one).
- [ ] Every absolute URL uses the configured base URL; a missing base
      URL fails boot with a message naming the variable.
- [ ] An XML-special character in a title (`&`, `<`) is escaped in all
      three documents (fixture post titled `A & B <c>`).

## Tests
prose-swift `AppTests` (Mongo integration, skips cleanly): the three
routes over the sample export; an XML well-formedness check via
`XMLParser` (Foundation) for feed and sitemap.

## Out of scope
Atom feed, per-category feeds, JSON feed, sitemap index files (Prose has
none), `lastmod` on categories/tags (Rails omits), image sitemaps.
