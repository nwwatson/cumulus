# Turbo

This guide shows how to change part of a page without loading all of it, and
without writing JavaScript.

After reading this guide, you will know:

- what Turbo does in a new app before you change anything
- how to add, replace or remove part of a page after a form
- how to load part of a page on its own
- how to update a page that is already open
- how to test all of this

## Before you start

You need a Cumulus app with a form. [Getting Started](getting-started.md) builds
one, and [Forms](forms.md) explains how an action answers a form. The examples
use a post's comments:

```swift app/models/Comment.swift
# import CumulusData
# import Foundation
#
@Model("comments")
struct Comment {
    var id: ObjectID
    var postID: ObjectID
    var author: String
    var body: String
    var createdAt: Date
    var updatedAt: Date
#
#     static var validations: [ValidationRule<Comment>] { [.presence(\.author), .presence(\.body)] }
}
#
# extension Comment {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), postID: ObjectID(), author: "", body: "", createdAt: now, updatedAt: now)
#     }
#
#     struct Draft: Decodable, Sendable {
#         var author: String
#         var body: String
#     }
#
#     mutating func apply(_ draft: Draft) {
#         author = draft.author
#         body = draft.body
#     }
# }
```

```swift app/models/Post.swift
# import CumulusData
#
# @Model("posts")
# struct Post {
#     var id: ObjectID
#     var title: String
#     var body: String
# }
#
# extension Post {
#     init() { self.init(id: ObjectID(), title: "", body: "") }
# }
```

```swift app/config/routes.swift
# import CumulusCore
# import CumulusData
#
# enum Routes: RouteDefinition {
#     static let posts = Resources(show: PostsController.show)
#     static let postComments = NestedResources(
#         under: posts, param: "comment_id", create: CommentsController.create,
#         destroy: CommentsController.destroy)
#
#     static var body: some RouteContent {
#         Group(before: StartFormToken()) {
#             posts
#             postComments
#         }
#     }
# }
```

```html app/views/layouts/application.html
# @template(title: String, children: Slot)
# <!DOCTYPE html>
# <html>
#   <head>
#     <meta charset="utf-8">
#     <title>{ title }</title>
#     { context.csrfMetaTags }
#     { context.importmapTags }
#   </head>
#   <body><main>@children</main></body>
# </html>
```

```swift app/config/configure.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
#     try app.cumulus.secrets.configure()
#     try app.cumulus.routes(Routes.self)
# }
```

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
# }
```

```swift app/controllers/CommentsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct CommentsController: Controller {
#     func create(_ req: Request, postID: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(postID))
#     }
#
#     func destroy(_ req: Request, postID: ObjectID, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(postID))
#     }
# }
```

## What Turbo does already

[Turbo](https://turbo.hotwired.dev) is a script from the makers of Rails. A new
app includes it, and `{ context.importmapTags }` in the layout loads it. It
changes two things about every page:

- When a visitor follows a link, Turbo fetches the new page and swaps the
  `<body>`. The browser keeps the scripts and styles it has, so the page appears
  faster.
- When a visitor sends a form, Turbo sends it and shows the answer in the same
  way.

You write ordinary links, forms and pages. Without JavaScript, they work as
usual.

There are two rules. An action that receives a form answers with a redirect, or
with the form again and status 422. `FormOutcome` does both for you. And a link
to a file, or a form that leads to another site, needs `data-turbo="false"`:

```html app/views/components/export_link.html
<a href="/export.zip" data-turbo="false">Download everything</a>
```

> **Coming from Rails:** this is the same Turbo, version 8. Cumulus has no
> `turbo_frame_tag` and no `dom_id`. You write the HTML.

## Add to a page after a form

A visitor who adds a comment should see it appear below the others. The usual
answer, a redirect, would show the whole page again, and Turbo would move the
visitor to the top.

A Turbo Stream is an answer that says what to change instead. It needs two
things. The first is an `id` on the elements that change:

```html app/views/posts/show.html
@template(post: Post, comments: [Comment])
@layout(Layouts.Application(title: post.title))
<h1>{ post.title }</h1>
<div id="comments">
  @for comment in comments { <CommentItem comment={ comment } /> }
</div>
<CommentForm postID={ post.id } comment={ Comment() } errors={ [] } />
```

The second is a component for the piece itself, so that the page and the stream
write the same HTML. The comment is in `app/views/components/comment_item.html`:

```html app/views/components/comment_item.html
@template(comment: Comment)
<article id="comment_{ comment.id.hexString }">
  <p><strong>{ comment.author }</strong> wrote:</p>
  <p>{ comment.body }</p>
</article>
```

`hexString` is the id written as text, which makes an `id` that no other comment
has. The form is in `app/views/components/comment_form.html`:

```html app/views/components/comment_form.html
@template(postID: ObjectID, comment: Comment, errors: [String])
<form id="comment_form" action={ Routes.postComments.path(postID) } method="post">
  { context.csrfTokenField }
  @for error in errors { <p>{ error }</p> }
  <label for="author">Your name</label>
  <input id="author" type="text" name="author" value={ comment.author }>
  <label for="body">Comment</label>
  <textarea id="body" name="body">
{ comment.body }</textarea>
  <button>Add comment</button>
</form>
```

Now the action answers with `.stream`:

```swift app/controllers/CommentsController.swift again
import CumulusCore
import CumulusData
import Vapor

struct CommentsController: Controller {
    func create(_ req: Request, postID: ObjectID) async throws -> FormOutcome {
        let post = try await Post.find(\.id, postID, on: req.db)
        var comment = Comment()
        comment.postID = post.id
        comment.apply(try req.form(Comment.Draft.self))
        do {
            try await comment.create(on: req.db)
        } catch let failed as ValidationFailed<Comment> {
            return .stream(
                .replace(
                    "comment_form",
                    CommentForm(postID: post.id, comment: comment, errors: failed.errors.fullMessages)),
                orRedirect: Routes.posts.path(post.id), alert: failed.errors.fullMessages.first)
        }
        return .stream(
            .append("comments", CommentItem(comment: comment)),
            .replace("comment_form", CommentForm(postID: post.id, comment: Comment(), errors: [])),
            orRedirect: Routes.posts.path(post.id), notice: "Thank you for your comment.")
    }
#
#     func destroy(_ req: Request, postID: ObjectID, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(postID))
#     }
}
```

One answer can change several places. When the comment is saved, this one adds
it at the end of `comments` and puts an empty form in place of the full one.
When it is not, it replaces the form with one that keeps the text and shows what
is wrong.

There are three changes to choose from:

- `.append` adds something at the end of an element.
- `.replace` puts something in place of an element. Give the new one the same
  `id`, or you cannot change it a second time.
- `.remove` takes an element away.

`orRedirect:` is for a visitor without JavaScript. The same action then answers
with a redirect, and the page there can show the `notice` or `alert`. A stream
does not show them, so put a message in one of its pieces.

> **Note:** nothing checks that the `id` in the action is on the page. If it is
> not, the page stays as it was and there is no error. A
> [test](#test-it) is a good place to catch this.

> **Warning:** give a stream a component, and not a page. A template with
> `@layout` would put its whole layout, menu included, inside the element.

> **Coming from Rails:** this is a `respond_to` block with `format.turbo_stream`
> and `format.html`, in one value. There are no `.turbo_stream.erb` files, and
> no `prepend`, `update`, `before` or `after`.

## Remove part of a page

Give each comment a button that deletes it, in
`app/views/components/comment_item.html`:

```html app/views/components/comment_item.html again
@template(comment: Comment)
<article id="comment_{ comment.id.hexString }">
  <p><strong>{ comment.author }</strong> wrote:</p>
  <p>{ comment.body }</p>
  <form action={ Routes.postComments.path(comment.postID, comment.id) } method="post">
    { context.csrfTokenField }
    <input type="hidden" name="_method" value="delete">
    <button>Delete</button>
  </form>
</article>
```

The action answers with a stream that removes the comment's element:

```swift app/controllers/CommentsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct CommentsController: Controller {
#     func create(_ req: Request, postID: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(postID))
#     }
#
    func destroy(_ req: Request, postID: ObjectID, id: ObjectID) async throws -> FormOutcome {
        guard let comment = try await Comment.where(\.id == id, \.postID == postID).first(on: req.db)
        else { throw Abort(.notFound) }
        try await comment.delete(on: req.db)
        return .stream(
            .remove("comment_\(id.hexString)"), orRedirect: Routes.posts.path(postID),
            notice: "The comment is deleted.")
    }
# }
```

## Load part of a page on its own

A Turbo Frame is a part of a page that has its own links and forms. A link
inside a frame changes only the frame. Write the element `<turbo-frame>` with an
`id`:

```html app/views/components/latest_comments.html
@template(address: String)
<turbo-frame id="latest_comments" src={ address } loading="lazy">
  <p>Loading…</p>
</turbo-frame>
```

With `src`, the frame loads its content from that address after the page is
shown. `loading="lazy"` waits until the visitor scrolls to it. This is good for
a part that is slow, or that few visitors look at.

The address belongs to an ordinary action. Its page has a frame with the same
`id`:

```html app/views/comments/latest.html
@template(comments: [Comment])
<turbo-frame id="latest_comments">
  <ul>
    @for comment in comments {
      <li><a href={ Routes.posts.path(comment.postID) } data-turbo-frame="_top">{ comment.author }</a></li>
    }
  </ul>
</turbo-frame>
```

```swift app/controllers/LatestCommentsController.swift
import CumulusCore
import CumulusData
import Vapor

struct LatestCommentsController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        let comments = try await Comment.where().sort(\.createdAt, .descending).limit(5).all(on: req.db)
        return render(CommentsLatest(comments: comments))
    }
}
```

Give it a route, `Get("comments/latest", LatestCommentsController.index)`, and
pass the route's path to the component, as `path().description`.

Turbo takes the frame with the right `id` from the answer and ignores the rest.
So the page may have a layout, and it also works when someone opens it by
itself. Without a layout there is less to send.

`data-turbo-frame="_top"` makes a link leave the frame and change the whole
page. Without it, the post would have to have a frame called `latest_comments`,
and Turbo would write "Content missing" there.

> **Note:** a frame is HTML that Turbo understands. Cumulus does nothing special
> for it, so the [Turbo handbook](https://turbo.hotwired.dev/handbook/frames)
> applies as it is.

## Update a page that is already open

A stream can also reach pages that did not ask for it. When someone comments,
everyone who is reading the post can see the comment appear. This is called a
broadcast.

First, give each post a name to broadcast to:

```swift app/config/streams.swift
import CumulusCore
import CumulusData

extension StreamName {
    static func comments(on postID: ObjectID) -> StreamName {
        StreamName("comments_\(postID.hexString)")
    }
}
```

Open pages keep a connection to the app. Give it a route, with `Broadcasts`:

```swift app/config/routes.swift again
import CumulusCore
# import CumulusData

enum Routes: RouteDefinition {
#     static let posts = Resources(show: PostsController.show)
#     static let postComments = NestedResources(
#         under: posts, param: "comment_id", create: CommentsController.create,
#         destroy: CommentsController.destroy)
#
    // …
    static let live = Namespace("live")
    static let updates = Broadcasts("updates", in: live)

    static var body: some RouteContent {
        Group(before: StartFormToken()) {
            posts
            postComments
            updates
        }
    }
}
```

The page needs permission to listen. The action signs it for the names this
visitor may hear:

```swift app/controllers/PostsController.swift again
import CumulusCore
import CumulusData
import Vapor

struct PostsController: Controller {
    func show(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
        let post = try await Post.find(\.id, id, on: req.db)
        return render(
            PostsShow(
                post: post,
                comments: try await Comment.where(\.postID == id).sort(\.createdAt).all(on: req.db),
                updates: try Routes.updates.subscription(to: .comments(on: post.id), on: req)))
    }
}
```

The page passes it to `<TurboStreamSource>`, which opens the connection:

```html app/views/posts/show.html again
@template(post: Post, comments: [Comment], updates: StreamSubscription)
@layout(Layouts.Application(title: post.title))
<TurboStreamSource subscription={ updates } />
<h1>{ post.title }</h1>
<div id="comments">
  @for comment in comments { <CommentItem comment={ comment } /> }
</div>
<CommentForm postID={ post.id } comment={ Comment() } errors={ [] } />
```

Last, send the comment to everyone. The visitor who wrote it hears the broadcast
too, so the answer to the form no longer adds it:

```swift app/controllers/CommentsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct CommentsController: Controller {
#     func destroy(_ req: Request, postID: ObjectID, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(postID))
#     }
#
#     func create(_ req: Request, postID: ObjectID) async throws -> FormOutcome {
#         let post = try await Post.find(\.id, postID, on: req.db)
#         var comment = Comment()
#         comment.postID = post.id
#         comment.apply(try req.form(Comment.Draft.self))
        // …
        try await comment.create(on: req.db)
        req.application.cumulus.streams.broadcast(
            to: .comments(on: post.id), .append("comments", CommentItem(comment: comment)))
        return .stream(
            .replace("comment_form", CommentForm(postID: post.id, comment: Comment(), errors: [])),
            orRedirect: Routes.posts.path(post.id), notice: "Thank you for your comment.")
#     }
# }
```

Open the post in two windows and add a comment in one. It appears in both.

A [job](jobs.md) can broadcast in the same way, for example to show how far a
long task has come.

> **Warning:** a visitor hears every name you sign for them. Sign only what they
> may see. A subscription is valid for a day, even if they sign out before that.
> When the route is behind `RequireAuthentication`, a visitor who has signed out
> can no longer connect.

A broadcast has some limits:

- **It reaches one process.** If you run two copies of the app, only the pages
  connected to the copy that broadcasts are updated.
- **Nothing is kept.** A page that is not connected at that moment misses it. So
  save first, then broadcast, and a reload shows everything.
- **There is no visitor.** One piece of HTML goes to everyone, so do not read
  `Current.user` or the flash in it. A form in it has no token field either. It
  still works, because Turbo takes the token from the page.

> **Coming from Rails:** `<TurboStreamSource>` is `turbo_stream_from`, and
> `broadcast` is `broadcast_append_to`. The connection is server-sent events
> over HTTP, not a WebSocket, and there is no Action Cable or Redis. Models do
> not broadcast by themselves.

## Test it

A test can send the form as Turbo does, read the changes in the answer, and
record what is broadcast. Put this one in
`Tests/AppTests/CommentStreamTests.swift`, with the same `import` lines at the
top as the tests that `cumulus g scaffold` wrote there:

```swift Tests/AppTests/CommentStreamTests.swift
# import CumulusCore
# import CumulusData
# import CumulusTesting
# import Testing
# import Vapor
# import VaporTesting
#
# struct CommentStreamTests {
    @Test("a new comment reaches every open page")
    func commentIsBroadcast() async throws {
        try await withApp(configure: configure) { app in
            let db = try #require(app.cumulus.database.current)
            var post = Post()
            post.title = "Hello"
            post.body = "My first post."
            try await post.create(on: db)
            let heard = app.cumulus.streams.record(.comments(on: post.id))

            var browser = TestBrowser()
            let page = Routes.posts.path(post.id).description
            try await app.testing().test(.GET, page, headers: browser.headers) { response in
                browser.absorb(response.headers, body: response.body)
            }

            let form = Routes.postComments.path(post.id).description
            try await app.testing().test(
                .POST, form, headers: browser.turboStreamHeaders,
                beforeRequest: { request in
                    try request.content.encode(
                        ["author": "Grace", "body": "Nice post"], as: .urlEncodedForm)
                }
            ) { response in
                let changes = try RenderedTurboStreams(response.body.string)
                #expect(changes.map(\.action) == ["replace"])
                #expect(changes.map(\.target) == ["comment_form"])
            }

            let broadcast = try heard.received()
            #expect(broadcast.map(\.target) == ["comments"])
            #expect(broadcast.first?.html.contains("Nice post") == true)
        }
    }
# }
```

- `TestBrowser` keeps the cookies and the form token, as a visitor's browser
  does. The page has to be opened first, because the token is on it.
- `turboStreamHeaders` asks for a stream. With `browser.headers`, the same form
  gets the redirect that a visitor without JavaScript sees.
- `record` hears what a page that listens to the same name would hear.

## What's next

- [Controllers](controllers.md#answer-a-form) explains the other answers an
  action can give.
- [The template language](the-template-language.md) shows how to write the
  components that a stream sends.
- [Sessions and sign-in](sessions-and-sign-in.md) protects the pages and the
  forms on them.
