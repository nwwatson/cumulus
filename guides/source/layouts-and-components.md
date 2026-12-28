# Layouts and components

This guide shows how to share HTML between pages: a layout goes around a page,
and a component is a part that several pages use.

After reading this guide, you will know:

- how to put the same frame around every page
- how one page adds something to the frame, such as a tag in the `<head>`
- how to make a part of a page once and use it in many places
- how to make a component that wraps other HTML
- how to show something on every page without passing it each time

## Before you start

Read [The template language](the-template-language.md) first, or know how to
write a template and show a value in it. The examples use the posts and comments
from the blog in [Getting Started](getting-started.md):

```swift app/models/Post.swift
# import CumulusData
# import Foundation
#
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

```swift app/models/Comment.swift
# import CumulusData
# import Foundation
#
@Model("comments")
struct Comment: Equatable {
    var id: ObjectID
    var postID: ObjectID
    var author: String
    var body: String
    var createdAt: Date
    var updatedAt: Date
}
```

## Put a frame around every page

A layout holds what all pages have in common, from the `<!DOCTYPE html>` to the
menu. It is a template in `app/views/layouts`. `cumulus new` makes the first
one, `app/views/layouts/application.html`. This is a shorter version:

```html app/views/layouts/application.html
@template(title: String, children: Slot)
<!DOCTYPE html>
<html>
  <head>
    <meta charset="utf-8">
    <title>{ title }</title>
    { context.csrfMetaTags }
    <link rel="stylesheet" href={ context.assetPath("tailwind.css") } data-turbo-track="reload">
    { context.importmapTags }
  </head>
  <body>
    <nav><a href={ Routes.posts.path() }>Posts</a></nav>
    <main>@children</main>
  </body>
</html>
```

`children: Slot` says that this template goes around something else, and
`@children` marks the place. A slot is a gap that another template fills.

The three lines with `context` come from Cumulus. They give the page's scripts
the token that forms need, the address of the style sheet, and the scripts
themselves. Keep them in every layout of your own.

A page chooses its layout with `@layout`, below its first line:

```html app/views/posts/show.html
@template(post: Post, comments: [Comment])
@layout(Layouts.Application(title: post.title))
<h1>{ post.title }</h1>
<div style="white-space: pre-line">{ post.body }</div>
```

Everything else in the file goes where the layout has `@children`. What is
between the parentheses is Swift, so the title can be any expression:

```html app/views/posts/index.html
@template(posts: [Post])
@layout(Layouts.Application(title: "\(posts.count) posts"))
<h1>Posts</h1>
@for post in posts {
  <h2>{ post.title }</h2>
}
```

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
#     func show(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
#         let post = try await Post.find(\.id, id, on: req.db)
#         let comments = try await Comment.where(\.postID == id).all(on: req.db)
#         return render(PostsShow(post: post, comments: comments))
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
#
# enum Routes: RouteDefinition {
#     static var body: some RouteContent { posts }
# }
```

The layout's name comes from its file: `layouts/application.html` is
`Layouts.Application`, and `layouts/admin.html` is `Layouts.Admin`. If you
misspell it or forget the title, the app does not build.

A page without a `@layout` line gets no layout. That is right for a piece of
HTML that a script loads into a page that is already there.

> **Coming from Rails:** no layout is used by itself, not even `application`.
> `@children` is `yield`, and the title is an argument in place of
> `content_for :title`.

## Add something to the layout from one page

A post's page should have a description in its `<head>` for search engines, and
other pages have none. Give the layout a second slot, with a name of its own:

```html app/views/layouts/application.html again
@template(title: String, head: Slot?, children: Slot)
<!DOCTYPE html>
<html>
  <head>
    <title>{ title }</title>
    @slot(head)
#     <meta charset="utf-8">
#     { context.csrfMetaTags }
#     <link rel="stylesheet" href={ context.assetPath("tailwind.css") } data-turbo-track="reload">
#     { context.importmapTags }
  </head>
#   <body>
#     <nav><a href={ Routes.posts.path() }>Posts</a></nav>
#     <main>@children</main>
#   </body>
  …
</html>
```

`Slot?` is optional, so pages that do not fill the slot need no change, and
`@slot(head)` then writes nothing. A page fills it with `@fill`:

```html app/views/posts/show.html again
@template(post: Post, comments: [Comment])
@layout(Layouts.Application(title: post.title))
@fill(head) {
  <meta name="description" content={ post.subtitle ?? post.title }>
}
<h1>{ post.title }</h1>
<div style="white-space: pre-line">{ post.body }</div>
```

Every `@fill` goes after `@layout` and before the page's own HTML. If the
content depends on a condition, put the `@if` inside the `@fill`.

A layout can also ask whether a slot was filled. Here the sidebar and the
element around it are there only on pages that have one:

```html app/views/layouts/with_sidebar.html
@template(title: String, sidebar: Slot?, children: Slot)
@layout(Layouts.Application(title: title))
@if let sidebar {
  <aside>@slot(sidebar)</aside>
}
<div>@children</div>
```

This layout uses another one. It has a `@layout` line of its own, so a page in
`Layouts.WithSidebar` gets the sidebar and also the menu around it. That is a
good way to give one part of your site, such as the pages for writers, a frame
of its own.

Fill a slot that the layout does not have, and the app does not build:

```html app/views/posts/show.html fails: value of type 'Layouts.Application' has no member 'sidebar'
@template(post: Post, comments: [Comment])
@layout(Layouts.Application(title: post.title))
@fill(sidebar) {
  <p>About this post</p>
}
<h1>{ post.title }</h1>
```

> **Coming from Rails:** `@slot(head)` is `yield :head`, `@fill(head)` is
> `content_for :head`, and `@if let sidebar` is `content_for?(:sidebar)`. A slot
> can be filled only once. Rails adds the second text to the first.

## Make a part once

The page for a post shows its comments. A component is a template for one part
of a page, in `app/views/components`. Make `comment_item.html` there:

```html app/views/components/comment_item.html
@template(comment: Comment)
<article>
  <p><strong>{ comment.author }</strong> wrote:</p>
  <div style="white-space: pre-line">{ comment.body }</div>
</article>
```

Use it as a tag that starts with a capital letter:

```html app/views/posts/show.html again
@template(post: Post, comments: [Comment])
@layout(Layouts.Application(title: post.title))
@fill(head) {
  <meta name="description" content={ post.subtitle ?? post.title }>
}
<h1>{ post.title }</h1>
<div style="white-space: pre-line">{ post.body }</div>
@for comment in comments {
  <CommentItem comment={ comment } />
}
```

The tag's name comes from the file, without the folder `components`:

- `components/comment_item.html` is `<CommentItem>`
- `components/admin/menu.html` is `<AdminMenu>`

A component sees only the values you give it, not the ones of the page around
it. That lets you use it anywhere, and shows in its first line what it needs.

> **Coming from Rails:** a component is a partial with its locals declared.
> There is no short form for a list, so write the `@for`.

### Pass values to a component

A component's values are attributes. Text can go between quotes, and everything
else goes between braces:

```html app/views/components/notice.html
@template(kind: String, text: String, count: Int)
<p class="notice notice-{ kind }">{ text } ({ count })</p>
```

```html app/views/posts/notices.html
@template(comments: [Comment])
<Notice kind="info" text={ "New comments" } count={ comments.count } />
```

Give every value, in the order of the component's first line. They become the
arguments of a Swift initializer, which has the same two rules. Leave one out,
and the app does not build:

```html app/views/posts/notices.html fails: missing argument for parameter 'count' in call
@template(comments: [Comment])
<Notice kind="info" text="New comments" />
```

> **Note:** text between quotes is passed as you wrote it, so braces inside the
> quotes are not a value here. For text with a value in it, write Swift between
> braces: `text={ "\(comments.count) new" }`.

A component can stand where a tag can, but not inside an attribute, a `<script>`
or a comment. To take one out for a while, delete its tag. A comment around it
stops the build.

## Wrap other HTML

A component can have a slot too, like a layout. This card puts a border and a
heading around whatever is inside it:

```html app/views/components/card.html
@template(title: String, children: Slot)
<section class="card">
  <h2>{ title }</h2>
  @children
</section>
```

Write the content between the component's tags:

```html app/views/posts/about.html
@template(post: Post)
<Card title="About this post">
  <p>Written on { post.createdAt.formatted(date: .long, time: .omitted) }.</p>
</Card>
```

The content belongs to the page, so it can use the page's values, such as `post`
here. `<Card title="Empty" />` is allowed as well and has nothing inside.

A component without `children: Slot` cannot have content, and the build says so:

```html app/views/posts/about.html fails: extra argument 'children' in call
@template(comment: Comment)
<CommentItem comment={ comment }>
  <p>More</p>
</CommentItem>
```

> **Note:** a component can also declare a named slot, but its tag cannot fill
> one with `@fill`. Split such a component in two, or pass the text as a value.

## Show something on every page

Some values belong in the layout and have nothing to do with the page, such as
the name of the site or who is signed in. Passing them through every action
would be a lot of repetition. Declare a value that belongs to the request:

```swift app/models/Current.swift
import CumulusCore

enum Current {
    static let siteName = RequestLocal<String>(default: "My blog")
}
```

A `RequestLocal` has its own value for each request, so two visitors never see
each other's. Set it in a filter, code that runs before the action:

```swift app/controllers/LoadSite.swift
import CumulusCore
import CumulusData
import Vapor

struct LoadSite: BeforeFilter {
    func before(_ req: Request) async throws {
        if let site = try await Site.first(on: req.db) {
            Current.siteName.value = site.name
        }
    }
}
```

```swift app/models/Site.swift
# import CumulusData
#
# @Model("sites")
# struct Site {
#     var id: ObjectID
#     var name: String
# }
```

Name the filter in `app/config/routes.swift`, on the group of routes that needs
it:

```swift app/config/routes.swift again
# import CumulusCore
# import Vapor
#
enum Routes: RouteDefinition {
    static var body: some RouteContent {
        Group(before: StartFormToken(), LoadSite()) { posts }
    }
}
```

Every template can now read it, layouts and components included:

```html app/views/components/site_header.html
<header>{ Current.siteName.value }</header>
```

If you ran `cumulus g auth`, you already have `Current.user`, which works the
same way. [Getting Started](getting-started.md#show-who-is-signed-in) shows it
in a layout.

> **Warning:** give a `RequestLocal` a default if a layout reads it. Without
> one, reading it on a page where no filter has set it stops the whole server,
> not only that request.

Use this for the few things that every page shows. What one page needs is easier
to follow as an argument.

## Test a component

A component is a Swift value like any other template. In a test, make one and
look at its HTML:

```swift Tests/AppTests/NoticeTests.swift
# import CumulusView
# import Testing
#
# struct NoticeTests {
    @Test("a notice shows its text and count")
    func showsTextAndCount() {
        let html = Notice(kind: "info", text: "Saved", count: 1).renderedHTML()
        #expect(html.contains("Saved (1)"))
    }
# }
```

## What's next

- [Getting Started](getting-started.md) uses a layout and components in a whole
  app, with forms and sign-in.
- [Models basics](models-basics.md) explains the models that you pass to a page.
- [Queries](queries.md) shows how to load what a page and its components need
  without one query for each part.
