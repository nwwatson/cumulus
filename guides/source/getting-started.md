# Getting Started

This guide builds a blog with Cumulus, from an empty folder to an app running in
production containers. It has posts, comments and sign-in.

After reading this guide, you will know:

- how to create a Cumulus app and run it while you edit
- how a route, a controller, a model and a template work together
- how to check what a visitor types and show what is wrong
- how to let anyone read and only signed-in users write
- how to run the finished app in containers

## Before you start

You need to know basic Swift. If you are new to it, start with [The Swift
Programming Language](https://docs.swift.org/swift-book/). You do not need to
know Rails: boxes marked "Coming from Rails" are for readers who do, and you can
skip every one.

Install these first:

- [Swift](https://www.swift.org/install) 6.2 or later. On macOS, Xcode 26
  includes it.
- [MongoDB](https://www.mongodb.com/docs/manual/installation/), the database
  that stores the blog. It has to be running on your machine.
- [Docker](https://docs.docker.com/get-started/get-docker/), for the last step
  only. It needs about 12 GB of free disk space. On Ubuntu, also [add yourself to
  the `docker` group](https://docs.docker.com/engine/install/linux-postinstall/),
  or the last step stops with "permission denied".

Then install the `cumulus` command:

```bash
git clone https://github.com/nwwatson/cumulus.git
cumulus/bin/install
```

If your shell cannot find `cumulus` afterwards, add the line that `bin/install`
prints to your shell's settings and open a new terminal.

[Installing Cumulus](installing-cumulus.md) has the commands that install Swift,
MongoDB and Cumulus, on macOS and on Ubuntu.

## Create the blog

Make a new app and go into its folder:

```bash
cumulus new blog
cd blog
```

Keep the app's history in git, as you do for any project:

```bash
git init
```

Then set the app up:

```bash
bin/setup
```

This checks your tools, builds the app, runs its tests and prepares the
database. The first build takes several minutes. Later ones take seconds.

Start the app:

```bash
cumulus dev
```

Open [localhost:8080](http://localhost:8080). The page says "Hello from
Cumulus". Leave this command running and use a second terminal for the other
commands in this guide. When you save a file, `cumulus dev` builds the app again
and restarts it.

You will work in these folders:

- `app/config` holds the settings and the routes.
- `app/controllers` holds the code that answers requests.
- `app/models` holds the data and its rules.
- `app/views` holds the HTML templates.
- `Tests` holds the tests.

> **Note:** your pages have the browser's own look unless you add Tailwind 4, a
> tool that writes CSS. This guide works without it. In containers, the last
> step, the pages always have the plain Tailwind styles that come with the app.
> [Installing Cumulus](installing-cumulus.md#add-tailwind) says how to add it.

## Change the first page

A route connects an address to the code that answers it. The routes are in
`app/config/routes.swift`:

```swift app/config/routes.swift
# import CumulusCore
# import Vapor
#
enum Routes: RouteDefinition {
    static var body: some RouteContent {
        Root(PagesController.home)
        Get("up", HealthController.show)
    }
}
```

```swift app/controllers/HealthController.swift
# import CumulusCore
# import Vapor
#
# struct HealthController: Controller {
#     func show(_ request: Request) async throws -> String { "ok" }
# }
```

`Root` is the address `/`. A visit to it runs the `home` function of
`PagesController`. A controller is a struct whose functions, called actions,
each answer one kind of request. Open `app/controllers/PagesController.swift`
and change the greeting:

```swift app/controllers/PagesController.swift
# import CumulusCore
# import Vapor
#
struct PagesController: Controller {
    func home(_ request: Request) async throws -> some AsyncResponseEncodable {
        render(PagesHome(greeting: "Welcome to my blog"))
    }
}
```

`PagesHome` is a template, the file `app/views/pages/home.html`. Its name comes
from its path. The first line lists the values it needs, and `{ }` writes one
into the page:

```html app/views/pages/home.html
@template(greeting: String)
@layout(Layouts.Application(title: "blog"))
<h1>{ greeting }</h1>
<Greeting name="world" />
```

```html app/views/components/greeting.html
# @template(name: String)
# <p class="greeting">Hello, { name }!</p>
```

```html app/views/layouts/application.html
# @template(title: String, children: Slot)
# <!DOCTYPE html>
# <html>
#   <head>
#     <meta charset="utf-8">
#     <title>{ title }</title>
#     { context.csrfMetaTags }
#     <link rel="stylesheet" href={ context.assetPath("tailwind.css") } data-turbo-track="reload">
#     { context.importmapTags }
#   </head>
#   <body><main>@children</main></body>
# </html>
```

Save the controller, wait for the terminal to say it has rebuilt, and reload the
page to see the new greeting.

Templates are compiled to Swift, so a mistake in one stops the build instead of
reaching a visitor. Misspell the value to see it:

```html app/views/pages/home.html fails: cannot find 'greetin' in scope
# @template(greeting: String)
# @layout(Layouts.Application(title: "blog"))
<h1>{ greetin }</h1>
```

`cumulus dev` prints the error with the file and line, and keeps serving the
last version that worked. Fix the spelling before you go on.

> **Coming from Rails:** there is no implicit render. An action returns its
> page, and the page's values are arguments, not instance variables.

## Add posts

A generator writes the first version of the code for you. This one makes
everything a post needs: a title that is one line and a body that is longer
text.

```bash
cumulus g scaffold Post title body:text
```

The generator never edits your own files, so it ends with a list of next steps.
The first is to add the posts to the routes:

```swift app/config/routes.swift again
# import CumulusCore
# import Vapor
#
enum Routes: RouteDefinition {
    static var body: some RouteContent {
        Root(PagesController.home)
        Group(before: StartFormToken()) { posts }
        Get("up", HealthController.show)
    }
}
```

A `Group` runs something before each of its routes. `StartFormToken` protects
the forms: it gives each visitor a secret token, and the app refuses a form that
comes back without it. This stops another site from sending a form in your
visitor's name.

The next two steps are in `app/config/configure.swift`. Add `Post.self` to the
models, and add the line that sets up the key the tokens are signed with:

```swift app/config/configure.swift
# import CumulusCore
# import CumulusData
# import CumulusMail
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
#
    app.cumulus.models = [Note.self, Post.self]
#     app.cumulus.seeds = seeds
#     try app.cumulus.assets.configure(importmap: importmap)
#     app.middleware.use(
#         FileMiddleware(publicDirectory: app.directory.workingDirectory + "public/", cachePolicy: .noCache))
#     app.cumulus.errorPages(in: app.directory.workingDirectory + "public/")
#     if let url = Environment.get("APP_URL") { app.cumulus.baseURL = try BaseURL(url) }
#     if app.environment == .development {
#         app.cumulus.mail.delivery = .file(directory: "tmp/mail")
#     }
#
    // …
    try app.cumulus.secrets.configure()
    try app.cumulus.routes(Routes.self)
# }
```

```swift app/config/generated.swift
# import CumulusAssets
# import CumulusData
# import Vapor
#
# let importmap: Importmap = []
# @Sendable func seeds(_ app: Application, _ db: Database) async throws {}
#
# @Model("notes")
# struct Note {
#     var id: ObjectID
# }
```

`Note` is an example model that came with the app. Leave it there.

The generator also mentions `SECRET_KEY_BASE`. Development does not need it, and
you will set it in the last step.

Open [localhost:8080/posts](http://localhost:8080/posts), choose "New post" and
write one. You can already show, edit and delete it.

> **Note:** if a page answers with an error while you are developing, it shows
> the cause. The terminal running `cumulus dev` has the full message.

### The model

A model describes one kind of document in the database. MongoDB keeps documents
in collections, and posts are in the collection `posts`:

```swift app/models/Post.swift
# import CumulusData
# import Foundation
#
@Model("posts")
struct Post: Equatable {
    var id: ObjectID
    var title: String
    var body: String
    var createdAt: Date
    var updatedAt: Date

    static var validations: [ValidationRule<Post>] { [.presence(\.title), .presence(\.body)] }
}
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), title: "", body: "", createdAt: now, updatedAt: now)
#     }
# }
```

`\.title` is a key path, Swift's way to name a property without reading it. The
compiler checks it, so a misspelled field is an error in your editor.

### The routes

One value describes every address a post has:

```swift app/config/posts_routes.swift
# import CumulusCore
#
extension Routes {
    static let posts = Resources(
        index: PostsController.index,
        new: PostsController.new,
        create: PostsController.create,
        show: PostsController.show,
        edit: PostsController.edit,
        update: PostsController.update,
        destroy: PostsController.destroy)
}
```

`index` is the list at `/posts`, and `show` is one post at `/posts/` and its id.
`new` and `edit` show a form, and `create` and `update` receive it. `destroy`
deletes a post. To see every route in the app, run:

```bash
cumulus routes
```

> **Coming from Rails:** this is `resources :posts`. The path helpers are
> methods on the value: `Routes.posts.path(post.id)` is `post_path(post)`.

### The controller

This is what happens when a visitor sends the "New post" form:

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
#         render(PostsShow(post: try await Post.find(\.id, id, on: req.db)))
#     }
#
#     func new(_ req: Request) async throws -> some AsyncResponseEncodable {
#         render(PostsNew(post: Post(), errors: []))
#     }
#
    func create(_ req: Request) async throws -> FormOutcome {
        var post = Post()
        post.apply(try req.form(Post.Draft.self))
        do {
            try await post.create(on: req.db)
        } catch let failed as ValidationFailed<Post> {
            return .invalid(render(PostsNew(post: post, errors: failed.errors.fullMessages)))
        }
        return .redirect(to: Routes.posts.path(post.id), notice: "Post was successfully created.")
    }
#
#     func edit(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
#         render(PostsEdit(post: try await Post.find(\.id, id, on: req.db), errors: []))
#     }
#
#     func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         var post = try await Post.find(\.id, id, on: req.db)
#         post.apply(try req.form(Post.Draft.self))
#         do {
#             try await post.save(on: req.db)
#         } catch let failed as ValidationFailed<Post> {
#             return .invalid(render(PostsEdit(post: post, errors: failed.errors.fullMessages)))
#         }
#         return .redirect(to: Routes.posts.path(post.id), notice: "Post was successfully updated.")
#     }
#
#     func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         try await Post.find(\.id, id, on: req.db).delete(on: req.db)
#         return .redirect(to: Routes.posts.path(), notice: "Post was successfully destroyed.")
#     }
# }
```

`req.form` reads the form into a `Draft`, a struct with only the fields a
visitor may set. `apply` copies those fields to the post:

```swift app/models/Post+Draft.swift
extension Post {
    struct Draft: Decodable, Sendable {
        var title: String
        var body: String
    }

    mutating func apply(_ draft: Draft) {
        self.title = draft.title
        self.body = draft.body
    }
}
```

Then `create` checks the post and saves it. If the post is not valid, the
visitor gets the form again with what they typed and a list of what is wrong. If
it is, they are sent to the new post's page.

### The form

`app/views/posts/new.html` is plain HTML with a few values in it:

```html app/views/posts/new.html
@template(post: Post, errors: [String])
@layout(Layouts.Application(title: "New post"))
<h1>New post</h1>
<form id="post_form" action={ Routes.posts.path() } method="post">
  { context.csrfTokenField }
  <FormErrors messages={ errors } />
  <PostFields post={ post } />
  <button>Create post</button>
</form>
<a href={ Routes.posts.path() }>Back to posts</a>
```

```html app/views/posts/edit.html
# @template(post: Post, errors: [String])
# @layout(Layouts.Application(title: "Editing post"))
# <form id="post_form" action={ Routes.posts.path(post.id) } method="post">
#   <FormErrors messages={ errors } />
#   <PostFields post={ post } />
# </form>
```

```html app/views/components/post_fields.html
# @template(post: Post)
# <input id="title" type="text" name="title" value={ post.title }>
```

```html app/views/components/form_errors.html
# @template(messages: [String])
# @for message in messages { <li>{ message }</li> }
```

```html app/views/posts/index.html
# @template(posts: [Post])
# @layout(Layouts.Application(title: "Posts"))
# @if let notice = context.flash.notice { <p>{ notice }</p> }
# <h1>Posts</h1>
# @for post in posts {
#   <PostItem post={ post } />
#   <a href={ Routes.posts.path(post.id) }>Show this post</a>
# }
# <a href={ Routes.posts.newPath() }>New post</a>
```

```html app/views/posts/show.html
# @template(post: Post)
# @layout(Layouts.Application(title: "Post"))
# <PostItem post={ post } />
```

```html app/views/components/post_item.html
# @template(post: Post)
# <p><strong>Title:</strong> { post.title }</p>
```

`context.csrfTokenField` is the form's token. A tag that starts with a capital
letter is a [component](layouts-and-components.md), a template used inside
another one. `<PostFields>` is `app/views/components/post_fields.html`, and the
edit page uses it too.

`{ }` escapes what it writes. If a visitor types HTML into a title, the page
shows it as text and the browser does not run it. [The template
language](the-template-language.md) explains the rest of what a page can use.

## Check a post before saving it

The generated model already refuses a post without a title or a body. Limit the
length of the title as well, in `app/models/Post.swift`:

```swift app/models/Post.swift again
# import CumulusData
# import Foundation
#
# @Model("posts")
# struct Post: Equatable {
#     var id: ObjectID
#     var title: String
#     var body: String
#     var createdAt: Date
#     var updatedAt: Date
#
    static var validations: [ValidationRule<Post>] {
        [.presence(\.title), .length(\.title, max: 100), .presence(\.body)]
    }
# }
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), title: "", body: "", createdAt: now, updatedAt: now)
#     }
# }
```

Send the form with an empty title. The page says "Title can't be blank" and
keeps the body you typed. The rules run on every `create` and `save`, so the
edit form follows them too.

> **Warning:** the rules check a post when it is saved. A post that is already
> in the database is not checked when you add a rule, and its edit form then
> refuses it until it follows the rule.

## Give every page a header

A layout is the HTML around every page. Open
`app/views/layouts/application.html` and add links above the page's own content,
which goes where `@children` is:

```html app/views/layouts/application.html again
# @template(title: String, children: Slot)
# <!DOCTYPE html>
# <html>
#   <head>
#     <meta charset="utf-8">
#     <title>{ title }</title>
#     { context.csrfMetaTags }
#     <link rel="stylesheet" href={ context.assetPath("tailwind.css") } data-turbo-track="reload">
#     { context.importmapTags }
#   </head>
  <body>
    <nav>
      <a href={ Routes.root.path() }>Home</a>
      <a href={ Routes.posts.path() }>Posts</a>
    </nav>
    <main>@children</main>
  </body>
# </html>
```

`Routes.posts` has a name, so a template can ask it for its address. The home
page's route has none yet. Give it one, and use the name in `body`:

```swift app/config/routes.swift again
# import CumulusCore
# import Vapor
#
enum Routes: RouteDefinition {
    static let root = Root(PagesController.home)

    static var body: some RouteContent {
        root
        Group(before: StartFormToken()) { posts }
        Get("up", HealthController.show)
    }
}
```

The list of posts and the page for one post both use the component
`app/views/components/post_item.html`. Change it to show the title as a heading,
and the date:

```html app/views/components/post_item.html again
@template(post: Post)
<h2>{ post.title }</h2>
<p>{ post.createdAt.formatted(date: .long, time: .omitted) }</p>
<div style="white-space: pre-line">{ post.body }</div>
```

Cumulus set `createdAt` when it saved the post. `formatted` is part of Swift's
Foundation library and uses the server's language and time zone. `pre-line`
keeps the line breaks in the body.

## Add comments

Anyone can comment on a post. This time you write the controller and the pages
yourself, because comments have no pages of their own: they are shown on the
post's page. Generate only the model:

```bash
cumulus g model Comment post:references author body:text
```

`post:references` adds a `postID` field that holds the id of the post, and an
index, which lets MongoDB find a post's comments without reading every comment:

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

    static var indexes: [Index<Comment>] { [Index(\.postID)] }

    static var validations: [ValidationRule<Comment>] { [.presence(\.author), .presence(\.body)] }
}
#
# extension Comment {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), postID: ObjectID(), author: "", body: "", createdAt: now, updatedAt: now)
#     }
# }
```

Add `Comment.self` to the models in `app/config/configure.swift`:

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import CumulusMail
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
#
    app.cumulus.models = [Note.self, Post.self, Comment.self]
#     app.cumulus.seeds = seeds
#     try app.cumulus.assets.configure(importmap: importmap)
#     app.middleware.use(
#         FileMiddleware(publicDirectory: app.directory.workingDirectory + "public/", cachePolicy: .noCache))
#     app.cumulus.errorPages(in: app.directory.workingDirectory + "public/")
#     if let url = Environment.get("APP_URL") { app.cumulus.baseURL = try BaseURL(url) }
#     if app.environment == .development {
#         app.cumulus.mail.delivery = .file(directory: "tmp/mail")
#     }
#
#     try app.cumulus.secrets.configure()
#     try app.cumulus.routes(Routes.self)
# }
```

Then create the index:

```bash
cumulus db prepare
```

### Find a post's comments

Add a file, `app/models/Post+Comments.swift`:

```swift app/models/Post+Comments.swift
import CumulusData

extension Post {
    var comments: Query<Comment> {
        Comment.where(\.postID == id).sort(\.createdAt)
    }
}
```

This is a question for the database, not the answer. Nothing is read until you
call something like `all(on:)`, and you always see that call in your code.

> **Coming from Rails:** there is no `has_many`. Nothing loads by itself, so a
> page cannot run a query you did not write.

### Receive the form

Say which fields a visitor may set, in `app/models/Comment+Draft.swift`:

```swift app/models/Comment+Draft.swift
extension Comment {
    struct Draft: Decodable, Sendable {
        var author: String
        var body: String
    }

    mutating func apply(_ draft: Draft) {
        author = draft.author
        body = draft.body
    }
}
```

The post's id comes from the address and not from the form. Create
`app/controllers/CommentsController.swift`:

```swift app/controllers/CommentsController.swift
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
            return .invalid(
                render(
                    PostsShow(
                        post: post,
                        comments: try await post.comments.all(on: req.db),
                        comment: comment,
                        errors: failed.errors.fullMessages)))
        }
        return .redirect(to: Routes.posts.path(post.id), notice: "Thank you for your comment.")
    }
}
```

`find` throws when the post does not exist, and the visitor gets a 404 page.

Give the action an address below a post's own, in
`app/config/comments_routes.swift`:

```swift app/config/comments_routes.swift
import CumulusCore
import CumulusData

extension Routes {
    static let postComments: NestedResources<CommentsController, ObjectID, ObjectID> =
        NestedResources(
            under: posts, param: "comment_id", create: CommentsController.create)
}
```

The address is `/posts/`, the post's id, then `/comments`. The two `ObjectID`s
are the types of the post's id and the comment's. List the route beside the
posts in `app/config/routes.swift`:

```swift app/config/routes.swift again
# import CumulusCore
# import Vapor
#
enum Routes: RouteDefinition {
    static let root = Root(PagesController.home)

    static var body: some RouteContent {
        root
        Group(before: StartFormToken()) {
            posts
            postComments
        }
        Get("up", HealthController.show)
    }
}
```

### Show the comments

Make a component for one comment, `app/views/components/comment_item.html`:

```html app/views/components/comment_item.html
@template(comment: Comment)
<article>
  <p><strong>{ comment.author }</strong> wrote:</p>
  <div style="white-space: pre-line">{ comment.body }</div>
</article>
```

And one for the form, `app/views/components/comment_form.html`. Each `name` is a
field of `Comment.Draft`:

```html app/views/components/comment_form.html
@template(post: Post, comment: Comment, errors: [String])
<form id="comment_form" action={ Routes.postComments.path(post.id) } method="post">
  { context.csrfTokenField }
  <FormErrors messages={ errors } />
  <label for="author">Your name</label>
  <input id="author" type="text" name="author" value={ comment.author }>
  <label for="body">Comment</label>
  <textarea id="body" name="body">
{ comment.body }</textarea>
  <button>Add comment</button>
</form>
```

Use both in `app/views/posts/show.html`, which now needs more values:

```html app/views/posts/show.html again
@template(post: Post, comments: [Comment], comment: Comment, errors: [String])
@layout(Layouts.Application(title: post.title))
@if let notice = context.flash.notice { <p>{ notice }</p> }
<PostItem post={ post } />
<a href={ Routes.posts.editPath(post.id) }>Edit this post</a>
<form id="delete_post_form" action={ Routes.posts.path(post.id) } method="post">
  { context.csrfTokenField }
  <input type="hidden" name="_method" value="delete">
  <button>Destroy this post</button>
</form>
<h2>{ comments.count } { comments.count == 1 ? "comment" : "comments" }</h2>
@for comment in comments {
  <CommentItem comment={ comment } />
}
<CommentForm post={ post } comment={ comment } errors={ errors } />
<a href={ Routes.posts.path() }>Back to posts</a>
```

The build now stops at `PostsController`, because `show` does not pass the new
values. Load the comments there:

```swift app/controllers/PostsController.swift again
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
        return render(
            PostsShow(
                post: post,
                comments: try await post.comments.all(on: req.db),
                comment: Comment(),
                errors: []))
    }
#
#     func new(_ req: Request) async throws -> some AsyncResponseEncodable {
#         render(PostsNew(post: Post(), errors: []))
#     }
#
#     func create(_ req: Request) async throws -> FormOutcome {
#         var post = Post()
#         post.apply(try req.form(Post.Draft.self))
#         do {
#             try await post.create(on: req.db)
#         } catch let failed as ValidationFailed<Post> {
#             return .invalid(render(PostsNew(post: post, errors: failed.errors.fullMessages)))
#         }
#         return .redirect(to: Routes.posts.path(post.id), notice: "Post was successfully created.")
#     }
#
#     func edit(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
#         render(PostsEdit(post: try await Post.find(\.id, id, on: req.db), errors: []))
#     }
#
#     func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         var post = try await Post.find(\.id, id, on: req.db)
#         post.apply(try req.form(Post.Draft.self))
#         do {
#             try await post.save(on: req.db)
#         } catch let failed as ValidationFailed<Post> {
#             return .invalid(render(PostsEdit(post: post, errors: failed.errors.fullMessages)))
#         }
#         return .redirect(to: Routes.posts.path(post.id), notice: "Post was successfully updated.")
#     }
#
#     func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         try await Post.find(\.id, id, on: req.db).delete(on: req.db)
#         return .redirect(to: Routes.posts.path(), notice: "Post was successfully destroyed.")
#     }
# }
```

One generated test makes this page too. Change it in
`Tests/AppTests/PostsFormTests.swift`:

```diff Tests/AppTests/PostsFormTests.swift
-        let page = PostsShow(post: .filled)
+        let page = PostsShow(post: .filled, comments: [], comment: Comment(), errors: [])
```

Open a post and add a comment. Then send the form with no name: the page comes
back with your comment still in it, and the error above.

## Delete a post and its comments

Deleting a post deletes nothing else, so its comments would stay in the database
where no page shows them. Delete them in `PostsController`:

```swift app/controllers/PostsController.swift again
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
#         return render(
#             PostsShow(
#                 post: post,
#                 comments: try await post.comments.all(on: req.db),
#                 comment: Comment(),
#                 errors: []))
#     }
#
#     func new(_ req: Request) async throws -> some AsyncResponseEncodable {
#         render(PostsNew(post: Post(), errors: []))
#     }
#
#     func create(_ req: Request) async throws -> FormOutcome {
#         var post = Post()
#         post.apply(try req.form(Post.Draft.self))
#         do {
#             try await post.create(on: req.db)
#         } catch let failed as ValidationFailed<Post> {
#             return .invalid(render(PostsNew(post: post, errors: failed.errors.fullMessages)))
#         }
#         return .redirect(to: Routes.posts.path(post.id), notice: "Post was successfully created.")
#     }
#
#     func edit(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
#         render(PostsEdit(post: try await Post.find(\.id, id, on: req.db), errors: []))
#     }
#
#     func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         var post = try await Post.find(\.id, id, on: req.db)
#         post.apply(try req.form(Post.Draft.self))
#         do {
#             try await post.save(on: req.db)
#         } catch let failed as ValidationFailed<Post> {
#             return .invalid(render(PostsEdit(post: post, errors: failed.errors.fullMessages)))
#         }
#         return .redirect(to: Routes.posts.path(post.id), notice: "Post was successfully updated.")
#     }
#
    func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
        let post = try await Post.find(\.id, id, on: req.db)
        try await Comment.where(\.postID == post.id).deleteAll(on: req.db)
        try await post.delete(on: req.db)
        return .redirect(to: Routes.posts.path(), notice: "Post was successfully destroyed.")
    }
# }
```

The order matters. The two deletes are separate, and the second can fail when
the first has worked. This way round, the post is then still there without its
comments, and deleting it again finishes the job. The other way round, the
comments would be left with no post.

> **Coming from Rails:** this is `dependent: :delete_all`, written out. Cumulus
> has no `dependent` option.

### Test it

Your app has tests for posts already, in `Tests/AppTests/PostsTests.swift`. Add
one that deletes a post with two comments, and checks that another post keeps
its own:

```diff Tests/AppTests/PostsTests.swift
+    @Test("deleting a post deletes its comments and no others")
+    func destroyDeletesTheComments() async throws {
+        try await withCleanApp { app, db, browser in
+            var post = App.Post.filled
+            try await post.create(on: db)
+            var other = App.Post.filled
+            try await other.create(on: db)
+            for id in [post.id, post.id, other.id] {
+                var comment = Comment()
+                comment.postID = id
+                comment.author = "Grace"
+                comment.body = "Hello"
+                try await comment.create(on: db)
+            }
+
+            _ = try await get(app, showPath(post.id), &browser)
+            let answer = try await submit(app, showPath(post.id), [("_method", "delete")], &browser)
+
+            #expect(answer.status == .seeOther)
+            #expect(try await post.comments.count(on: db) == 0)
+            #expect(try await other.comments.count(on: db) == 1)
+        }
+    }
+
     // MARK: Helpers
```

`browser` acts like a visitor's browser: it keeps the cookies and sends the form
token. Tests use a database of their own, so they never touch the posts you
wrote. Run them all:

```bash
swift test
```

## Ask writers to sign in

At the moment anyone can write, edit and delete posts. Generate sign-in:

```bash
cumulus g auth
```

This adds a `User` model, a page to sign in and a page to create the first user.
Again, follow the printed steps. The routes move into one group:

```swift app/config/routes.swift again
# import CumulusCore
# import Vapor
#
enum Routes: RouteDefinition {
    static let root = Root(PagesController.home)

    static var body: some RouteContent {
        Group(before: StartFormToken(), ResumeSession()) {
            root
            posts
            postComments
            adminSetup
            adminSession
            Group(before: RequireAuthentication()) { adminRoot }
        }
        Get("up", HealthController.show)
    }
}
```

```swift app/config/auth_stand_ins.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# enum Current {
#     static let user = RequestLocal<User?>(default: nil)
#     static let signedInUser = RequestLocal<User>()
# }
#
# @Model("users")
# struct User {
#     var id: ObjectID
#     var displayName: String
# }
#
# @Model("sessions")
# struct Session {
#     var id: ObjectID
# }
#
# struct ResumeSession: BeforeFilter {
#     func before(_ req: Request) async throws {}
# }
#
# struct RequireAuthentication: BeforeFilter {
#     func before(_ req: Request) async throws {}
# }
#
# struct StandInController: Controller {
#     func show(_ req: Request) async throws -> some AsyncResponseEncodable { "" }
#     func new(_ req: Request) async throws -> some AsyncResponseEncodable { "" }
#     func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.root.path()) }
#     func destroy(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.root.path()) }
# }
#
# extension Routes {
#     static let admin = Namespace("admin")
#     static let adminRoot = Root(in: admin, StandInController.show)
#     static let adminSetup = Resource(
#         "setup", in: admin, new: StandInController.new, create: StandInController.create)
#     static let adminSession = Resource(
#         "session", in: admin, new: StandInController.new, create: StandInController.create,
#         destroy: StandInController.destroy)
# }
```

`ResumeSession` finds out who is signed in and lets everyone through.
`RequireAuthentication` sends a visitor who is not signed in to the sign-in
page.

In `app/config/configure.swift`, add the two new models and a setting for the
tests:

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import CumulusMail
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
#
    app.cumulus.models = [Note.self, Post.self, Comment.self, User.self, Session.self]
#     app.cumulus.seeds = seeds
#     try app.cumulus.assets.configure(importmap: importmap)
#     app.middleware.use(
#         FileMiddleware(publicDirectory: app.directory.workingDirectory + "public/", cachePolicy: .noCache))
#     app.cumulus.errorPages(in: app.directory.workingDirectory + "public/")
#     if let url = Environment.get("APP_URL") { app.cumulus.baseURL = try BaseURL(url) }
#     if app.environment == .development {
#         app.cumulus.mail.delivery = .file(directory: "tmp/mail")
#     }
#
    // …
    try app.cumulus.secrets.configure()
    // Hashing a password is slow on purpose. Tests use a cheaper setting.
    if app.environment == .testing { app.passwords.use(.bcrypt(cost: 4)) }

    try app.cumulus.routes(Routes.self)
# }
```

Then create the new indexes. One of them makes sure that two users cannot share
an email address:

```bash
cumulus db prepare
```

### Protect the posts

Everyone may see the list and a post. The other actions need a signed-in user.
Say so in `app/config/posts_routes.swift`:

```swift app/config/posts_routes.swift again
# import CumulusCore
#
extension Routes {
    static let posts = Resources(
        index: PostsController.index,
        new: PostsController.new,
        create: PostsController.create,
        show: PostsController.show,
        edit: PostsController.edit,
        update: PostsController.update,
        destroy: PostsController.destroy
    ).before(RequireAuthentication(), except: .index, .show)
}
```

> **Coming from Rails:** this is `before_action :require_authentication, except:
> %i[index show]`, in the routes and not in the controller.

### Show who is signed in

`Current.user` holds the signed-in user, or `nil`. Every page can read it, the
layout included:

```html app/views/layouts/application.html again
# @template(title: String, children: Slot)
# <!DOCTYPE html>
# <html>
#   <head>
#     <meta charset="utf-8">
#     <title>{ title }</title>
#     { context.csrfMetaTags }
#     <link rel="stylesheet" href={ context.assetPath("tailwind.css") } data-turbo-track="reload">
#     { context.importmapTags }
#   </head>
#   <body>
    <nav>
      <a href={ Routes.root.path() }>Home</a>
      <a href={ Routes.posts.path() }>Posts</a>
      @if let user = Current.user.value {
        <form action={ Routes.adminSession.path() } method="post">
          { context.csrfTokenField }
          <input type="hidden" name="_method" value="delete">
          <button>Sign out { user.displayName }</button>
        </form>
      } @else {
        <a href={ Routes.adminSession.newPath() }>Sign in</a>
      }
    </nav>
#     <main>@children</main>
#   </body>
# </html>
```

Signing out is a form and not a link, because it changes something. HTML forms
can only send `GET` and `POST`, so the hidden `_method` field asks for a delete.

Hide the "New post" link from everyone else, at the end of
`app/views/posts/index.html`:

```html app/views/posts/index.html again
# @template(posts: [Post])
# @layout(Layouts.Application(title: "Posts"))
# @if let notice = context.flash.notice { <p>{ notice }</p> }
# <h1>Posts</h1>
# @for post in posts {
#   <PostItem post={ post } />
#   <a href={ Routes.posts.path(post.id) }>Show this post</a>
# }
@if Current.user.value != nil {
  <a href={ Routes.posts.newPath() }>New post</a>
}
```

Hiding a link protects nothing by itself. The filter on the routes does that.

### Remember who wrote a post

Add the writer's id to the model:

```swift app/models/Post.swift again
# import CumulusData
# import Foundation
#
@Model("posts")
struct Post: Equatable {
    var id: ObjectID
    var title: String
    var body: String
    var authorID: ObjectID?
    var createdAt: Date
    var updatedAt: Date
#
#     static var validations: [ValidationRule<Post>] {
#         [.presence(\.title), .length(\.title, max: 100), .presence(\.body)]
#     }
# }
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), title: "", body: "", createdAt: now, updatedAt: now)
#     }
# }
```

It is optional because the posts you already wrote have no writer. They stay as
they are, and you do not need to change the database.

Add a function that finds the writer, in `app/models/Post+Author.swift`:

```swift app/models/Post+Author.swift
import CumulusData

extension Post {
    func author(on db: Database) async throws -> User? {
        guard let authorID else { return nil }
        return try await User.where(\.id == authorID).first(on: db)
    }
}
```

Pass the writer to the page in the `show` action of `PostsController`:

```swift app/controllers/PostsController.swift again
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
        return render(
            PostsShow(
                post: post,
                author: try await post.author(on: req.db),
                comments: try await post.comments.all(on: req.db),
                comment: Comment(),
                errors: []))
    }
```

And set it in `create`. The form cannot set it, because `Post.Draft` has no such
field:

```swift app/controllers/PostsController.swift
#
#     func new(_ req: Request) async throws -> some AsyncResponseEncodable {
#         render(PostsNew(post: Post(), errors: []))
#     }
#
    func create(_ req: Request) async throws -> FormOutcome {
        var post = Post()
        post.authorID = Current.signedInUser.value.id
        post.apply(try req.form(Post.Draft.self))
#         do {
#             try await post.create(on: req.db)
#         } catch let failed as ValidationFailed<Post> {
#             return .invalid(render(PostsNew(post: post, errors: failed.errors.fullMessages)))
#         }
#         return .redirect(to: Routes.posts.path(post.id), notice: "Post was successfully created.")
#     }
#
#     func edit(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
#         render(PostsEdit(post: try await Post.find(\.id, id, on: req.db), errors: []))
#     }
#
#     func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         var post = try await Post.find(\.id, id, on: req.db)
#         post.apply(try req.form(Post.Draft.self))
#         do {
#             try await post.save(on: req.db)
#         } catch let failed as ValidationFailed<Post> {
#             return .invalid(render(PostsEdit(post: post, errors: failed.errors.fullMessages)))
#         }
#         return .redirect(to: Routes.posts.path(post.id), notice: "Post was successfully updated.")
#     }
#
#     func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         let post = try await Post.find(\.id, id, on: req.db)
#         try await Comment.where(\.postID == post.id).deleteAll(on: req.db)
#         try await post.delete(on: req.db)
#         return .redirect(to: Routes.posts.path(), notice: "Post was successfully destroyed.")
#     }
# }
```

`Current.signedInUser` is never `nil`, so there is nothing to unwrap.

> **Warning:** read `Current.signedInUser` only in actions behind
> `RequireAuthentication`. Anywhere else it stops the server. `Current.user` is
> safe on every page.

`CommentsController` shows the same page when a comment is not valid, so it
needs the writer too:

```swift app/controllers/CommentsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct CommentsController: Controller {
#     func create(_ req: Request, postID: ObjectID) async throws -> FormOutcome {
#         let post = try await Post.find(\.id, postID, on: req.db)
#         var comment = Comment()
#         comment.postID = post.id
#         comment.apply(try req.form(Comment.Draft.self))
#         do {
#             try await comment.create(on: req.db)
#         } catch let failed as ValidationFailed<Comment> {
            return .invalid(
                render(
                    PostsShow(
                        post: post,
                        author: try await post.author(on: req.db),
                        comments: try await post.comments.all(on: req.db),
                        comment: comment,
                        errors: failed.errors.fullMessages)))
#         }
#         return .redirect(to: Routes.posts.path(post.id), notice: "Thank you for your comment.")
#     }
# }
```

Last, show the writer in `app/views/posts/show.html`, and offer the edit link
and the delete button only to a signed-in user:

```html app/views/posts/show.html again
@template(post: Post, author: User?, comments: [Comment], comment: Comment, errors: [String])
@layout(Layouts.Application(title: post.title))
@if let notice = context.flash.notice { <p>{ notice }</p> }
<PostItem post={ post } />
@if let author { <p>Written by { author.displayName }</p> }
@if Current.user.value != nil {
  <a href={ Routes.posts.editPath(post.id) }>Edit this post</a>
  <form id="delete_post_form" action={ Routes.posts.path(post.id) } method="post">
    { context.csrfTokenField }
    <input type="hidden" name="_method" value="delete">
    <button>Destroy this post</button>
  </form>
}
# <h2>{ comments.count } { comments.count == 1 ? "comment" : "comments" }</h2>
# @for comment in comments {
#   <CommentItem comment={ comment } />
# }
# <CommentForm post={ post } comment={ comment } errors={ errors } />
# <a href={ Routes.posts.path() }>Back to posts</a>
```

Open the blog and choose "Sign in". There are no users yet, so you are asked to
create the first one. You then see the admin page. Choose "Back to the site",
then "Posts", and write a post. Its page shows your name. Then sign out: you can
read the post and comment on it, and the other links are gone.

> **Note:** there is no page for adding more users, and every signed-in user can
> edit every post. `User` has a `role` you can check in your own code.

### Bring the tests along

The generated tests act as a visitor who is not signed in, so most tests of
posts now fail. In `Tests/AppTests/PostsTests.swift`, sign in first. `g auth`
wrote the helper:

```diff Tests/AppTests/PostsTests.swift
-            var browser = TestBrowser()
-            try await test(app, db, &browser)
+            try await withSignedInBrowser(app, db) { browser in
+                try await test(app, db, &browser)
+            }
```

In the same file, the test for creating a post has to expect a writer:

```diff Tests/AppTests/PostsTests.swift
             expected.id = stored.id
+            expected.authorID = stored.authorID
```

The tests in `Tests/AppTests/PostsFormTests.swift` make a page without a
request, so nobody is signed in. Pass the new value there:

```diff Tests/AppTests/PostsFormTests.swift
-        let page = PostsShow(post: .filled, comments: [], comment: Comment(), errors: [])
+        let page = PostsShow(
+            post: .filled, author: nil, comments: [], comment: Comment(), errors: [])
```

And say who is signed in for these tests, in
`Tests/AppTests/RenderedPage.swift`:

```diff Tests/AppTests/RenderedPage.swift
-        // Current.siteName.value = "Test site"
+        Current.user.value = User(displayName: "Ada", email: "ada@example.com", role: .admin)
```

Run `bin/check`, which checks the formatting, builds the app and runs every
test:

```bash
bin/check
```

## Run it in containers

A container holds the app with everything it needs, so it runs the same way on
your machine and on a server. The app came with a `Dockerfile` that builds one
and a `compose.yaml` that runs it beside MongoDB.

In production the app signs its cookies with a secret key of your own, and
refuses to start without one. In `compose.yaml`, remove the `#` in front of the
key:

```diff compose.yaml
-      # SECRET_KEY_BASE: ${SECRET_KEY_BASE:?set SECRET_KEY_BASE (openssl rand -hex 64)}
+      SECRET_KEY_BASE: ${SECRET_KEY_BASE:?set SECRET_KEY_BASE (openssl rand -hex 64)}
```

Make a key and keep it in `.env`, a file that git ignores:

```bash
echo "SECRET_KEY_BASE=$(openssl rand -hex 64)" >> .env
```

> **Warning:** anyone who has this key can forge the cookies the app trusts. Do
> not commit it or share it. If you change it, everyone is signed out.

Stop `cumulus dev` with Control-C, because both use port 8080. Then build and
start the containers:

```bash
docker compose up -d --wait
```

The first build takes several minutes. The command ends when the app answers, or
with an error when it does not start. `docker compose logs app` then says why.

Open [localhost:8080](http://localhost:8080) again. This is the production app
with a database of its own, so it has no posts and asks you to create the first
user again.

> **Note:** use Chrome for this step. In production the app's cookies need HTTPS.
> Chrome makes an exception for `localhost` and Safari does not, so in Safari
> every form says it has expired. On a site with HTTPS both work.

When you have finished, stop it:

```bash
docker compose down
```

Your data stays for the next time.

To put the blog on the internet, run the same containers on a server. Cumulus
does not provide that server, or the HTTPS that a public site needs.
[Deploying](deploying.md) shows how to set up both.

## What's next

You have an app with models, pages, forms, sign-in and tests. The `README.md` in
its folder explains the parts this guide left out, such as seeds, background
jobs, mail and uploaded files.

[Models basics](models-basics.md) says more about fields, about data inside a
document and about changing a model that already has data.
[Queries](queries.md) shows how to filter, sort, count and search your posts.
[Validations and callbacks](validations-and-callbacks.md) has more rules, and
shows how to fill in fields when a post is saved.

To read more of the code, start with what `cumulus g auth` wrote in
`app/controllers/Authentication.swift`. It uses the same pieces as your blog.
