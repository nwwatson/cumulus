# The template language

This guide shows how to write your app's pages: HTML files with values,
conditions and loops in them.

After reading this guide, you will know:

- how to write a template and give it the values it needs
- how `{ }` keeps what visitors type from changing your page
- how to show a part of a page only sometimes, and how to repeat one
- where a value cannot go, and what to write instead
- how to check a page in a test

## Before you start

You need to know basic Swift and HTML. The examples use this `Post`, from the
blog that [Getting Started](getting-started.md) builds, with a few more fields.
[Models basics](models-basics.md) explains how to declare a model.

```swift app/models/Post.swift
import CumulusData
import Foundation

@Model("posts")
struct Post: Equatable {
    enum Status: String, Codable, Sendable {
        case draft, published, archived
    }

    var id: ObjectID
    var title: String
    var subtitle: String?
    var body: String
    var status: Status = .draft
    var featured = false
    var tags: [String] = []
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

```swift app/config/posts_routes.swift
# import CumulusCore
#
# extension Routes {
#     static let posts = Resources(index: PostsController.index, show: PostsController.show)
# }
```

```swift app/config/routes.swift
# import CumulusCore
# import Vapor
#
# enum Routes: RouteDefinition {
#     static var body: some RouteContent { posts }
# }
```

## Write a page

A template is an HTML file in `app/views`. This one shows a post, in
`app/views/posts/show.html`:

```html app/views/posts/show.html
@template(post: Post)
<article>
  <h1>{ post.title }</h1>
  <div>{ post.body }</div>
</article>
```

The first line lists the values the page needs, each with a name and a type. The
rest is HTML, and `{ }` writes a value into it.

When you build the app, each template becomes a Swift struct. Its name comes
from the file's place under `app/views`:

- `posts/show.html` is `PostsShow`
- `posts/index.html` is `PostsIndex`
- `admin/site_settings/edit.html` is `AdminSiteSettingsEdit`

An action makes one and hands it to `render`:

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> some AsyncResponseEncodable {
#         render(PostsIndex(posts: try await Post.all(on: req.db)))
#     }
#
    func show(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
        let post = try await Post.find(\.id, id, on: req.db)
        return render(PostsShow(post: post))
    }
# }
```

The values are ordinary Swift arguments, so the compiler checks them. Forget
one, and the app does not build:

```swift app/controllers/PostsController.swift fails: missing argument for parameter 'post' in call
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> some AsyncResponseEncodable { "" }
#
#     func show(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
        render(PostsShow())
#     }
# }
```

Pass every value each time: the first line cannot give one a default. A page
that needs no values has no `@template` line.

A template can use the types of your own app, of Cumulus's models and of
Foundation, Swift's standard library for dates and text. You do not import
anything.

> **Coming from Rails:** this takes the place of ERB. A template sees only the
> values it lists, so there are no instance variables, and a missing one stops
> the build instead of a request.

## Show a value

Any Swift expression can go between the braces:

```html app/views/posts/details.html
@template(post: Post, commentCount: Int)
<p>{ post.title.uppercased() }</p>
<p>{ post.subtitle ?? "No subtitle" }</p>
<p>{ commentCount } { commentCount == 1 ? "comment" : "comments" }</p>
```

It can be text, a number, a `Bool`, a `Date` or another type that Swift can
describe as text. It can also be an optional one of these, and `nil` writes
nothing.

A whole model cannot be written, and neither can an enum. Say which part you
want, such as `{ post.status.rawValue }`:

```html app/views/posts/details.html fails: cannot convert value of type 'Post.Status' to expected argument type 'String'
@template(post: Post, commentCount: Int)
<p>{ post.status }</p>
```

### Show a date

A `Date` by itself is written in full, as `2026-12-27 14:30:10 +0000`. Use
`formatted`, from Foundation, to choose what to show:

```html app/views/posts/dates.html
@template(post: Post)
<p>{ post.createdAt.formatted(date: .long, time: .omitted) }</p>
```

This writes `December 27, 2026` on a server set to American English. It uses the
server's language and time zone, not the visitor's, and a server in a container
usually has UTC.

### Keep the line breaks of a text

A browser shows a line break in HTML as a space. To keep the ones that somebody
typed in a post, ask for them with CSS:

```html app/views/posts/body.html
@template(post: Post)
<div style="white-space: pre-line">{ post.body }</div>
```

> **Coming from Rails:** there is no `simple_format`, `pluralize` or
> `time_ago_in_words`. The lines above are what to write in their place. If you
> repeat one often, make it a property in an extension of your own.

## Trust what a visitor typed

Somebody can type HTML into a comment or a title, such as a script that runs in
the browser of everyone who reads it. This attack is called cross-site
scripting, or XSS. `{ }` prevents it by escaping every value: it replaces the
characters that mean something in HTML. A post with the title
`<script>alert("hi")</script>` becomes:

```text
<h1>&lt;script&gt;alert(&quot;hi&quot;)&lt;/script&gt;</h1>
```

The browser shows this as the text that was typed, and runs nothing. You do not
have to ask for it, and there is no way to turn it off for a `String`.

The one type that is not escaped is `SafeHTML`. It holds markup that is known to
be safe, such as [rich text](rich-text.md) after Cumulus has cleaned it.

> **Warning:** `SafeHTML(trusted:)` turns any text into `SafeHTML` and checks
> nothing. Never give it something a visitor typed.

> **Coming from Rails:** `SafeHTML` is a type where Rails has a mark on a
> string. There is no `raw` or `html_safe` to call in a template.

## Set an attribute

Write the value of an attribute without quotes around the braces. Cumulus adds
the quotes. To mix a value with text, write the quotes yourself:

```html app/views/posts/link.html
@template(post: Post)
<a href={ Routes.posts.path(post.id) }>{ post.title }</a>
<a href="{ Routes.posts.path(post.id) }#comments">Comments</a>
<article class="post { post.featured ? "post-featured" : "" }">…</article>
```

`Routes.posts.path` gives the address of a post, so a link stays correct when
you change a route.

An attribute whose value is `nil` is still there, with nothing in it. To leave
the attribute out, put all of it inside an `@if`. This also works for one that
has no value, such as `checked`:

```html app/views/posts/checkbox.html
@template(post: Post)
<p @if let subtitle = post.subtitle { title={ subtitle } }>{ post.title }</p>
<input type="checkbox" name="featured" value="true" @if post.featured { checked }>
```

> **Warning:** escaping does not make a link safe. An address that starts with
> `javascript:` runs code when somebody clicks it. If visitors can type an
> address, for example of their own website, check that it starts with
> `https://` or `http://` before you save it. [Validations and
> callbacks](validations-and-callbacks.md) shows how to write such a rule.

## Show a part only sometimes

`@if` is Swift's own `if`, with an `@` in front:

```html app/views/posts/header.html
@template(post: Post)
@if post.status == .draft {
  <p>Only you can see this post.</p>
} @else if post.featured {
  <p>Featured</p>
} @else {
  <p>{ post.createdAt.formatted(date: .long, time: .omitted) }</p>
}
```

`@if let` unwraps an optional. The part below is left out when there is no
subtitle:

```html app/views/posts/subtitle.html
@template(post: Post)
@if let subtitle = post.subtitle {
  <p class="subtitle">{ subtitle }</p>
}
```

When there are several cases, use `@switch`:

```html app/views/posts/status.html
@template(post: Post)
@switch post.status {
  @case .draft {
    <p>Not finished yet</p>
  }
  @case .published {
    <p>Public</p>
  }
  @case .archived {
    <p>No longer listed</p>
  }
}
```

Each case has braces of its own, which Swift does not have. As in Swift, every
case must be there. Add one to the enum, and each `@switch` that lacks it stops
the build. `@default { … }` covers all the others.

## Repeat a part

`@for` is Swift's `for`:

```html app/views/posts/index.html
@template(posts: [Post])
<h1>Posts</h1>
@if posts.isEmpty {
  <p>Nothing here yet.</p>
}
<ul>
  @for post in posts {
    <li><a href={ Routes.posts.path(post.id) }>{ post.title }</a></li>
  }
</ul>
```

What Swift allows after `for` works here too. `where` skips some of the values,
and `enumerated()` counts them from zero:

```html app/views/posts/ranking.html
@template(posts: [Post])
@for post in posts where post.featured {
  <p>{ post.title }</p>
}
@for (index, post) in posts.enumerated() {
  <p>{ index + 1 }. { post.title }</p>
}
```

## Prepare values before the page

A template shows values and does not look for them. It cannot run a query,
because it cannot wait for the database. Load everything in the action and pass
it to the page, as `show` does above. You then see every query a page needs in
one place.

A template also has no way to declare a variable. If an expression gets long or
appears twice, give it a name in Swift. A computed property on the model is
often the right place, for example in `app/models/Post+Summary.swift`:

```swift app/models/Post+Summary.swift
extension Post {
    var summary: String {
        body.count <= 200 ? body : body.prefix(200) + "…"
    }
}
```

```html app/views/posts/summary.html
@template(post: Post)
<p>{ post.summary }</p>
```

A few values come with every page, and you do not have to pass them. They are in
`context`:

- `context.flash.notice` and `context.flash.alert` are messages for the visitor
  from the page before, such as "Post was successfully created."
- `context.csrfTokenField` is the hidden field that every
  [form](forms.md) needs.
- `context.assetPath("logo.png")` is the address of a file in `app/assets`.

## Know where a value cannot go

In a few places escaping is not enough to make a value safe. Cumulus refuses
`{ }` there, and the error says what to do.

### In a script

Put the value in a `data-` attribute, and let the script read it:

```html app/views/posts/share.html
@template(post: Post)
<button id="share" data-title={ post.title }>Share</button>
<script>
  const button = document.getElementById("share")
  button.addEventListener("click", () => navigator.share(\{ title: button.dataset.title \}))
</script>
```

This is what happens if you put it in the script itself:

```html app/views/posts/share.html fails: An interpolation cannot sit inside <script>
@template(post: Post)
<script>
  const title = "{ post.title }"
</script>
```

### In a style sheet

Inside `<style>`, only numbers and values of the type `SafeCSS` are allowed. A
`style` attribute takes any value, so it is often simpler:

```html app/views/posts/progress.html
@template(percent: Int)
<div class="bar" style="width: { percent }%"></div>
```

> **Warning:** in a `style` attribute, a visitor's text cannot add HTML, but it
> can add CSS. Use a number, or choose from a list of your own.

### In a comment or the name of a tag

A comment cannot hold a value. A comment is also part of the page, so anyone who
looks at the page's source can read it.

The name of a tag is always written out. To choose between two tags, use `@if`:

```html app/views/posts/heading.html
@template(post: Post, isLarge: Bool)
@if isLarge {
  <h1>{ post.title }</h1>
} @else {
  <h2>{ post.title }</h2>
}
```

## Write a brace

A `{` starts a value and a `}` ends a block. To show a brace on the page, or to
use one in a script or a style sheet, put `\` in front of it, as in the script
above:

```html app/views/posts/braces.html
<p>Write \{name\} where the name should go.</p>
<style>
  .post \{ max-width: 40rem \}
</style>
```

An `@` needs nothing unless one of the template's own words follows it, such as
`@if`. Email addresses and `@media` are plain text.

> **Note:** scripts and styles usually need no braces in a template. Keep them
> in `app/javascript` and `app/assets`, where nothing has to be escaped.

## Find a mistake

Cumulus and Swift both check a template when you build the app. An error names
the template and the line, and not the Swift code made from it:

```html app/views/posts/show.html fails: value of type 'Post' has no member 'titel'
@template(post: Post)
<article>
  <h1>{ post.titel }</h1>
</article>
```

`cumulus dev` prints the path of the file, which many terminals can open. With
`swift build`, the path has dots in place of slashes: `posts.show.html:3:12` is
line 3 of `app/views/posts/show.html`.

A template that builds can still have mistakes in its HTML. Cumulus does not
check that every tag is closed or that an attribute exists.

## Test a page

A template is a value, so a test can make one without a server or a database.
`renderedHTML` returns the page as text:

```swift Tests/AppTests/PostsShowTests.swift
# import CumulusView
# import Testing
#
# struct PostsShowTests {
    @Test("a post's page escapes its title")
    func escapesTheTitle() {
        var post = Post()
        post.title = "Salt & Pepper"

        let html = PostsShow(post: post).renderedHTML()
        #expect(html.contains("<h1>Salt &amp; Pepper</h1>"))
    }
# }
```

## What's next

- [Layouts and components](layouts-and-components.md) shows how to put a layout
  around every page, and how several pages can share a part.
- [Forms](forms.md) shows how to receive what visitors type.
- [Feeds, sitemaps and plain text](non-html-templates.md) uses templates for
  files that are not HTML.
