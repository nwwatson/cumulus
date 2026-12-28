# Feeds, sitemaps and plain text

This guide shows how to write pages that are not HTML: a feed that readers
subscribe to, a sitemap for search engines, and plain text.

After reading this guide, you will know:

- how to choose a format with the name of a template's file
- how to write an RSS feed and a sitemap for a blog
- how a value is escaped in XML and in plain text
- what these templates cannot do that HTML templates can

## Before you start

Read [The template language](the-template-language.md) first, or know how to
write a template and show a value in it. The examples use this `Post`, from the
blog in [Getting Started](getting-started.md):

```swift app/models/Post.swift
import CumulusData
import Foundation

@Model("posts")
struct Post: Equatable {
    var id: ObjectID
    var title: String
    var subtitle: String?
    var body: String
    var createdAt: Date
    var updatedAt: Date
}
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), title: "", body: "", createdAt: now, updatedAt: now)
#     }
# }
```

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> String { "" }
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
# }
```

## Choose a format

The end of a template's file name decides what it makes, and which content type
the browser is told:

- `.html` is a page, `text/html`
- `.rss` is a feed, `application/rss+xml`
- `.xml` is any other XML, `application/xml`
- `.txt` is plain text, `text/plain`

Values, `@if`, `@for` and `@switch` work the same in all four, and an action
renders all four with `render`.

The end of the name is not part of the template's Swift name:
`feeds/index.rss` is `FeedsIndex`. So two templates cannot differ only in it. If
you have `posts/index.html`, call the feed something else, such as
`feeds/index.rss`.

> **Coming from Rails:** there is no `respond_to` with a block for each format.
> Give each format an address and an action of its own.

## Write a feed

A feed lists your newest posts, so that people can follow the blog in a feed
reader. RSS is a common format for it. Write `app/views/feeds/index.rss`:

```rss app/views/feeds/index.rss
@template(posts: [Post], origin: String)
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0">
  <channel>
    <title>My blog</title>
    <description>Notes about cooking</description>
    <link>{ origin }</link>
    @for post in posts {
    <item>
      <title>{ post.title }</title>
      @if let subtitle = post.subtitle {
      <description>{ subtitle }</description>
      }
      <pubDate>{ post.createdAt.rfc822 }</pubDate>
      <link>{ origin }{ Routes.posts.path(post.id) }</link>
      <guid>{ origin }{ Routes.posts.path(post.id) }</guid>
    </item>
    }
  </channel>
</rss>
```

A feed reader shows your posts far from your site, so every link needs the whole
address. `origin` is the first part of it, such as `https://example.com`. The
action takes it from the app's settings:

```swift app/controllers/FeedsController.swift
import CumulusCore
import CumulusData
import Vapor

struct FeedsController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        let posts = try await Post.sort(\.createdAt, .descending).limit(20).all(on: req.db)
        let origin = req.application.cumulus.baseURL.origin
        return render(FeedsIndex(posts: posts, origin: origin))
    }
}
```

In development, `origin` is `http://localhost:8080`. In production it is what
you set in `APP_URL`.

### Write the date for a feed

RSS wants dates in a form of its own, such as `Sun, 27 Dec 2026 14:30:10 +0000`.
Cumulus has nothing for it, so add it to `Date`, in
`app/models/Date+RFC822.swift`:

```swift app/models/Date+RFC822.swift
import Foundation

extension Date {
    /// Such as `Sun, 27 Dec 2026 14:30:10 +0000`.
    var rfc822: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter.string(from: self)
    }
}
```

The names of days and months must be English whatever language the server uses,
and `en_US_POSIX` makes sure of that.

### Give the feed an address

```swift app/config/feed_routes.swift
import CumulusCore

extension Routes {
    static let feed = Get("feed", FeedsController.index)
    static let sitemap = Get("sitemap.xml", SitemapsController.index)
    static let robots = Get("robots.txt", RobotsController.show)
}
```

The last two are for the sections below. List all three in
`app/config/routes.swift`, outside the group with `StartFormToken`. That filter
gives each visitor a cookie, and a feed reader has no use for one:

```swift app/config/routes.swift
# import CumulusCore
# import Vapor
#
# extension Routes {
#     static let posts = Resources(index: PostsController.index, show: PostsController.show)
# }
#
enum Routes: RouteDefinition {
    static var body: some RouteContent {
        Group(before: StartFormToken()) { posts }
        feed
        sitemap
        robots
    }
}
```

Open [localhost:8080/feed](http://localhost:8080/feed) to see it. So that a feed
reader finds the feed by itself, add this to the `<head>` of your layout:

```html app/views/components/feed_link.html
<link rel="alternate" type="application/rss+xml" title="My blog" href={ Routes.feed.path() }>
```

> **Note:** the same way of working makes an Atom feed, another common format.
> Name the file `.xml`, because Cumulus has no ending for Atom. It is then sent
> as `application/xml`.

## Write a sitemap

A sitemap lists the pages you want search engines to know. It is XML too, in
`app/views/sitemaps/index.xml`:

```xml app/views/sitemaps/index.xml
@template(posts: [Post], origin: String)
<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url>
    <loc>{ origin }/</loc>
  </url>
  @for post in posts {
  <url>
    <loc>{ origin }{ Routes.posts.path(post.id) }</loc>
    <lastmod>{ post.updatedAt.formatted(.iso8601) }</lastmod>
  </url>
  }
</urlset>
```

`.iso8601` is part of Foundation and writes a date as `2026-12-27T14:30:10Z`.
The action is like the one for the feed:

```swift app/controllers/SitemapsController.swift
import CumulusCore
import CumulusData
import Vapor

struct SitemapsController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        let posts = try await Post.sort(\.updatedAt, .descending).limit(50_000).all(on: req.db)
        return render(SitemapsIndex(posts: posts, origin: req.application.cumulus.baseURL.origin))
    }
}
```

One sitemap can list 50,000 addresses at most.

## Write plain text

Search engines look for `/robots.txt`, which says what they may read. Your app
has one in `public/robots.txt`, and that is enough while it never changes. Write
a template when it depends on a value. Here a copy of the site for testing asks
not to be listed. Delete `public/robots.txt` first, because a file in `public`
wins over a route with the same address:

```txt app/views/robots/show.txt
@template(isPublic: Bool, origin: String)
User-agent: *
@if isPublic {
Allow: /
} @else {
Disallow: /
}

Sitemap: { origin }/sitemap.xml
```

```swift app/controllers/RobotsController.swift
import CumulusCore
import Vapor

struct RobotsController: Controller {
    func show(_ req: Request) async throws -> some AsyncResponseEncodable {
        let isPublic = Environment.get("HIDE_FROM_SEARCH") == nil
        return render(RobotsShow(isPublic: isPublic, origin: req.application.cumulus.baseURL.origin))
    }
}
```

## Know what is escaped

In `.rss` and `.xml`, `{ }` escapes a value as it does in HTML. A title such as
`Salt & Pepper` becomes `Salt &amp; Pepper`, and the feed stays valid. A few
invisible characters that XML does not allow are replaced with `�`.

In `.txt`, `{ }` writes the value as it is, because plain text has no tags. A
`<` in the template is also only a character.

> **Warning:** plain text is safe only because it is sent as plain text. Do not
> put what a `.txt` template made into an HTML page as trusted HTML.

If your posts hold rich text, of the type `SafeHTML`, a feed does not accept it
as it is: HTML that is safe on a page can still break an XML file. Write its
`value`, which is a `String` and is escaped. Feed readers turn it back into
HTML.

## Know how lines are kept

White space does not matter much in HTML, but it does in a text file, where an
empty line can have a meaning. In these three formats, a line that holds only an
`@if`, an `@for` or a closing brace leaves nothing behind, not even an empty
line. The text template above gives this:

```text
User-agent: *
Allow: /

Sitemap: https://example.com/sitemap.xml
```

The line with `@template` leaves nothing either. That matters for XML, where
`<?xml` must come first in the file.

What is inside an `@if` or an `@for` keeps its indentation. That is why the
examples do not indent it further.

## Work without components and layouts

Components, layouts and slots work only in HTML. Use one here, and the app does
not build:

```rss app/views/feeds/index.rss fails: a .rss template cannot call a component; write the markup inline
@template(posts: [Post], origin: String)
<rss version="2.0">
  <FeedItem post={ posts[0] } />
</rss>
```

This is true of every tag that starts with a capital letter, so you cannot write
an XML format that has such tags. There is also no `{ }` inside `<?xml … ?>` or
a comment.

There is no template for JSON. For that, an action returns a Swift value that
conforms to Vapor's `Content`.

## Test a feed

`renderedXML` gives the feed as text, and `renderedText` does the same for a
`.txt` template:

```swift Tests/AppTests/FeedTests.swift
# import CumulusView
# import Testing
#
# struct FeedTests {
    @Test("the feed escapes a title")
    func escapesATitle() {
        var post = Post()
        post.title = "Salt & Pepper"

        let feed = FeedsIndex(posts: [post], origin: "https://example.com").renderedXML()
        #expect(feed.hasPrefix("<?xml"))
        #expect(feed.contains("<title>Salt &amp; Pepper</title>"))
    }
# }
```

## What's next

- [Queries](queries.md) shows how to choose the posts for a feed, such as only
  the published ones.
- [Models basics](models-basics.md) explains the fields that the examples use.
- [Getting Started](getting-started.md) builds the blog, with its pages in HTML.
