# Routing

This guide shows how to decide which code answers which address, and how to link
to those addresses without writing them out.

After reading this guide, you will know:

- how to connect an address to an action
- how to give a model a full set of addresses in one value
- how to link to a page so that a wrong link does not compile
- how to put one resource under another
- how to run a check before a group of routes

## Before you start

You need a Cumulus app. [Getting Started](getting-started.md) builds one. The
examples use its blog, which has posts and comments:

```swift app/models/Post.swift
# import CumulusData
# import Foundation
#
@Model("posts")
struct Post {
    var id: ObjectID
    var slug: String
    var title: String
    var createdAt: Date
}
```

A controller is a struct whose functions, called actions, each answer one kind
of request. The ones used here are not all shown, because only their names and
arguments matter to a route. [Controllers](controllers.md) explains what goes
inside them.

```swift app/controllers/stand_ins.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PagesController: Controller {
#     func home(_ req: Request) async throws -> String { "" }
#     func about(_ req: Request) async throws -> String { "" }
# }
#
# struct HealthController: Controller {
#     func show(_ req: Request) async throws -> String { "ok" }
# }
#
# struct ArchiveController: Controller {
#     func show(_ req: Request, year: Int) async throws -> String { "" }
# }
#
# struct CommentsController: Controller {
#     func create(_ req: Request, postID: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(postID))
#     }
#     func destroy(_ req: Request, postID: ObjectID, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(postID))
#     }
# }
#
# struct ProfileController: Controller {
#     func edit(_ req: Request) async throws -> String { "" }
#     func update(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.root.path()) }
# }
#
# struct WebhooksController: Controller {
#     func create(_ req: Request) async throws -> HTTPStatus { .ok }
# }
#
# struct RequireAuthentication: BeforeFilter {
#     func before(_ req: Request) async throws {}
# }
```

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> String { "" }
#     func new(_ req: Request) async throws -> String { "" }
#     func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.posts.path()) }
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
#     func edit(_ req: Request, id: ObjectID) async throws -> String { "" }
#     func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(id))
#     }
#     func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path())
#     }
#     func publish(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(id))
#     }
# }
```

```swift app/config/routes.swift
# import CumulusCore
#
# enum Routes: RouteDefinition {
#     static let root = Root(PagesController.home)
#
#     static var body: some RouteContent { root }
# }
```

```swift app/config/posts_routes.swift
# import CumulusCore
#
# extension Routes {
#     static let posts = Resources(
#         index: PostsController.index,
#         new: PostsController.new,
#         create: PostsController.create,
#         show: PostsController.show,
#         edit: PostsController.edit,
#         update: PostsController.update,
#         destroy: PostsController.destroy)
# }
```

## Connect an address to an action

The routes are in `app/config/routes.swift`:

```swift app/config/routes.swift again
import CumulusCore

enum Routes: RouteDefinition {
    static let root = Root(PagesController.home)
    static let about = Get("about", PagesController.about)

    static var body: some RouteContent {
        root
        about
        Get("up", HealthController.show)
    }
}
```

`Root` is the address `/`. `Get("about", …)` answers `/about`. The second
argument is the action, named and not called.

`body` is the list of routes the app serves. A route with a name of its own,
such as `about`, can be linked to from a page. One that nothing links to, such
as `up`, can be written straight into `body`.

> **Warning:** a `static let` that is not in `body` is not served. The app still
> builds, and links to it lead to a 404 page. Keep the two lists next to each
> other.

`app/config/configure.swift` hands the list to the app, after the line that sets
up the app's secret key:

```swift app/config/configure.swift
# import CumulusCore
# import Vapor
#
# func configure(_ app: Application) async throws {
    try app.cumulus.secrets.configure()
    try app.cumulus.routes(Routes.self)
# }
```

> **Coming from Rails:** `body` is the block in `config/routes.rb`, and the
> `static let` takes the place of `as:`. There is no `match`, and no
> `(.:format)` at the end of a route. Write `Get("feed.xml", …)` for a feed.

## Give a model its addresses

Most models need the same few pages: a list, a page for each document, and forms
to add and change one. `Resources` describes them all:

```swift app/config/posts_routes.swift again
import CumulusCore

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

List it in `body` like any other route:

```swift app/config/routes.swift again
import CumulusCore

enum Routes: RouteDefinition {
    static let root = Root(PagesController.home)

    static var body: some RouteContent {
        root
        posts
    }
}
```

The app now answers these requests:

- `index`: `GET /posts`, the list
- `new`: `GET /posts/new`, the form for a new post
- `create`: `POST /posts`, which receives that form
- `show`: `GET /posts/` and an id, one post
- `edit`: `GET /posts/`, an id and `/edit`, the form to change it
- `update`: `PATCH` or `PUT` to `/posts/` and an id, which receives that form
- `destroy`: `DELETE /posts/` and an id, which deletes the post

The first word, `GET` or `POST`, is the request's method. An HTML form can only
send those two, so Cumulus also lets a form ask for `update` or `destroy` with a
hidden field named `_method`.

Leave out the actions you do not have. A blog whose posts are only read needs
two:

```swift app/config/reading_routes.swift
# import CumulusCore
#
# enum ReadingRoutes {
    static let posts = Resources(index: PostsController.index, show: PostsController.show)
# }
```

`posts` in the address comes from the controller's name, `PostsController`. A
controller called `BlogPostsController` gives `/blog_posts`.

> **Coming from Rails:** this is `resources :posts`. There is no `only:` or
> `except:`, because you name the actions there are. An action that the
> controller does not have is a compile error, not a page that fails later.

### Something there is only one of

A visitor has one profile, so its address needs no id. Use `Resource`, and give
it a name:

```swift app/config/profile_routes.swift
import CumulusCore

extension Routes {
    static let profile = Resource(
        "profile", edit: ProfileController.edit, update: ProfileController.update)
}
```

The form is at `/profile/edit`, and it is sent to `/profile`.

## Link to a page

Ask the route for its address instead of typing it:

```html app/views/posts/links.html
@template(post: Post)
<a href={ Routes.root.path() }>Home</a>
<a href={ Routes.posts.path() }>All posts</a>
<a href={ Routes.posts.path(post.id) }>{ post.title }</a>
<a href={ Routes.posts.editPath(post.id) }>Edit</a>
<a href={ Routes.posts.newPath() }>New post</a>
```

When you change a route, its links change with it. When you remove one, the
pages that link to it stop compiling. So does a link with the wrong kind of
value:

```html app/views/posts/links.html fails: cannot convert value of type 'String' to expected argument type 'ObjectID'
# @template(post: Post)
<a href={ Routes.posts.path(post.title) }>{ post.title }</a>
```

The same paths work in Swift, where an action uses them to
[redirect](controllers.md#send-the-visitor-to-another-page).

> **Note:** one mistake is left to the running app. If you ask for `newPath()`
> and the resource has no `new` action, the link leads to a 404 page, and the
> app writes an error to its log that names the route.

Add a query, the part after `?`, or an anchor, the part after `#`:

```swift app/controllers/PathExamples.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func pathExamples(_ post: Post, _ search: String?) -> [RoutePath] {
#     [
        Routes.posts.path().query(["page": "2", "q": search]),
        Routes.posts.path(post.id).anchor("comments"),
#     ]
# }
```

`query` leaves out a value that is `nil` and escapes the others, so a search for
`salt & pepper` arrives whole.

A path has no host name. For a mail or a feed, which are read outside your site,
make a full address with `baseURL`:

```swift app/controllers/PathExamples.swift
#
# func fullAddress(_ post: Post, _ req: Request) -> String {
    req.application.cumulus.baseURL.absolute(Routes.posts.path(post.id))
# }
```

It uses the address in the setting `APP_URL`, such as `https://example.com`.

## Read a value from the address

An action for one post takes the value as its second argument:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> String { "" }
#     func new(_ req: Request) async throws -> String { "" }
#     func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.posts.path()) }
#     func edit(_ req: Request, id: ObjectID) async throws -> String { "" }
#     func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(id))
#     }
#     func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path())
#     }
#     func publish(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(id))
#     }
#
    func show(_ req: Request, id: ObjectID) async throws -> String {
        let post = try await Post.find(\.id, id, on: req.db)
        return post.title
    }
# }
```

Its type decides what is accepted. `/posts/hello` is not an `ObjectID`, so the
visitor gets a 404 page and the action does not run.

To use a slug, a readable name such as `my-first-post`, take a `String` and say
what the value is called:

```swift app/config/slug_routes.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# enum SlugExample {
#     struct PostsController: Controller {
        func show(_ req: Request, slug: String) async throws -> String {
            let post = try await Post.find(\.slug, slug, on: req.db)
            return post.title
        }
#     }
#
    static let posts = Resources(param: "slug", show: PostsController.show)
# }
```

Every action of one `Resources` takes the same type.

For an address of your own, put a name that starts with `:` in a `Get`:

```swift app/config/archive_routes.swift
import CumulusCore

extension Routes {
    static let archive = Get("archive/:year", ArchiveController.show)
}
```

The action takes `year: Int`, so `/archive/2026` works and `/archive/soon` is a
404. The path is `Routes.archive.path(2026)`. A `Get` has room for one such
value.

> **Note:** a fixed address wins over a value. `/posts/new` is always the form,
> even if a post has the slug `new`. The order of the routes in `body` makes no
> difference.

A `String` accepts anything. Give it a `constraint` to accept less. This route
takes any address with one part, and only if it looks like a slug:

```swift app/config/page_routes.swift
# import CumulusCore
# import Vapor
#
# struct StaticPagesController: Controller {
#     func show(_ req: Request, slug: String) async throws -> String { slug }
# }
#
# enum PageRoutes {
    static let page = Get(":slug", StaticPagesController.show, constraint: .slug)
# }
```

`.slug` allows lowercase letters, digits and single dashes. For another rule,
write `ParamConstraint { $0.count == 4 }`.

## Put one resource under another

A comment belongs to a post, so its address starts with the post's:

```swift app/config/comments_routes.swift
import CumulusCore

extension Routes {
    static let postComments = NestedResources(
        under: posts, param: "comment_id",
        create: CommentsController.create,
        destroy: CommentsController.destroy)
}
```

`create` answers `POST /posts/`, the post's id, then `/comments`. Its action
takes the post's id. `destroy` adds the comment's own id at the end, and its
action takes both, the post's first:

```swift app/controllers/CommentsExample.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct CommentsExample: Controller {
    func destroy(_ req: Request, postID: ObjectID, id: ObjectID) async throws -> FormOutcome {
        // …
#         .redirect(to: Routes.posts.path(postID))
    }
# }
```

The paths take the same values: `Routes.postComments.path(post.id)` and
`Routes.postComments.path(post.id, comment.id)`.

`param` names the comment's value, and has to differ from the post's, which is
`id` unless you choose another. `NestedResources` can have `index`, `create`,
`show`, `update` and `destroy`. There is no `new` or `edit`: put the form on the
post's page, or use a `Get`.

> **Note:** the address does not prove that the comment belongs to the post. A
> visitor can put any two ids together, so look the comment up with both.

If a declaration has only `index` and `create`, nothing says what type the
comment's value has. Swift then asks you to write it:

```swift app/config/comments_only_routes.swift
# import CumulusCore
# import CumulusData
#
# enum CommentsOnlyRoutes {
    static let postComments: NestedResources<CommentsController, ObjectID, ObjectID> =
        NestedResources(under: Routes.posts, param: "comment_id", create: CommentsController.create)
# }
```

### An action of your own

Publishing a post is none of the seven actions. Add it to the resource with
`Member`:

```swift app/config/publish_routes.swift
import CumulusCore

extension Routes {
    static let publishPost = Member(of: posts, post: "publish", PostsController.publish)
}
```

It answers `POST /posts/`, the id, then `/publish`. Send it from a form whose
`action` is `Routes.publishPost.path(post.id)`.

`Member` is always a `POST`, because it is for actions that change something.
For one that only shows a page, write a `Get` with an address such as
`posts/:id/preview`.

List all of these beside the posts:

```swift app/config/routes.swift again
import CumulusCore

enum Routes: RouteDefinition {
    static let root = Root(PagesController.home)

    static var body: some RouteContent {
        root
        posts
        postComments
        publishPost
        archive
        profile
    }
}
```

> **Coming from Rails:** these are nested `resources` and `member { post
> :publish }`. The parent is an argument and not a block, so every route is a
> value that knows its own path.

## Start a set of addresses with the same word

The pages where you write posts could all start with `/admin`. Make a
`Namespace` and pass it to each route:

```swift app/config/admin_routes.swift
# import CumulusCore
# import Vapor
#
/// The controllers for the admin pages.
enum Admin {}

# extension Admin {
#     struct DashboardController: Controller {
#         func show(_ req: Request) async throws -> String { "" }
#     }
#     struct PostsController: Controller {
#         func index(_ req: Request) async throws -> String { "" }
#     }
# }
#
extension Routes {
    static let admin = Namespace("admin")

    static let adminRoot = Root(in: admin, Admin.DashboardController.show)
    static let adminPosts = Resources(in: admin, index: Admin.PostsController.index)
}
```

`adminRoot` is `/admin` and `adminPosts` is `/admin/posts`. The controllers are
in an enum called `Admin`, so that the app can have two called
`PostsController`. Their files need different names, such as
`AdminPostsController.swift`, because Swift does not allow two files with the
same name in one app.

A namespace changes only the address. It does not protect the pages.

## Run a check before some routes

A filter is code that runs before an action and can stop the request. Put the
routes that need it in a `Group`:

```swift app/config/routes.swift again
import CumulusCore

enum Routes: RouteDefinition {
    static let root = Root(PagesController.home)

    static var body: some RouteContent {
        Group(before: StartFormToken()) {
            root
            posts
            postComments
            Group(before: RequireAuthentication()) {
                adminRoot
                adminPosts
            }
        }
        Get("up", HealthController.show)
    }
}
```

Filters run in the order you write them, the outer group's first. Here the admin
pages run `StartFormToken` and then `RequireAuthentication`, and `/up` runs
neither. [Controllers](controllers.md#run-code-before-an-action) shows how to
write a filter.

`StartFormToken` comes with Cumulus. It gives visitors the token that protects
forms, so every page with a form belongs in its group. `cumulus g auth` writes
`RequireAuthentication`, which sends a visitor who is not signed in to the
sign-in page.

When only some actions of a resource need a filter, name them on the resource:

```swift app/config/posts_routes.swift again
import CumulusCore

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

An action you add later is behind the filter until you name it here. To name the
actions that have the filter instead, write `only:`.

> **Warning:** a `Member` or a nested resource does not take over the filters of
> its parent. In the example above, `postComments` is open to everyone, although
> writing a post is not. Put such a route in the group that has the filter it
> needs.

> **Coming from Rails:** this is `before_action`, written with the routes and
> not in the controller. `cumulus routes` then shows which filters protect which
> address.

### A request from another server

Every route that is not a `GET` refuses a request without the form token, so
that another site cannot send a form in a visitor's name. Another server has no
token to send. When a payment service reports to your app, for example, skip the
check for that route, and use `PostRoute`:

```swift app/config/webhook_routes.swift
# import CumulusCore
#
# enum WebhookRoutes: RouteDefinition {
#     static var body: some RouteContent {
        Group(formToken: .skip) {
            PostRoute("webhooks/payments", WebhooksController.create)
        }
#     }
# }
```

> **Warning:** skip the check only for routes that no browser form uses, and
> that make sure of the sender in another way, such as a signature.

## Answer a program at the same address

A route can answer only requests that ask for a certain format. A program names
the format it wants in the `Accept` header:

```swift app/config/json_routes.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostDataController: Controller {
#     func show(_ req: Request, id: ObjectID) async throws -> JSONResponse<[String]> { .ok([]) }
# }
#
# extension Routes {
    static let postData = Get("posts/:id", PostDataController.show, accepts: [.json])
# }
```

With this and `posts` both in `body`, a program that asks for `application/json`
gets the first, and a browser gets the page.

## See every route

Run this in the app's folder:

```bash
cumulus routes
```

It prints one line for each route: the method, the address, the action, the
filters and the type of the value. This is a part of it:

```text
GET     /                                PagesController (App/routes.swift:4)            StartFormToken
GET     /posts                           PostsController#index                           StartFormToken
GET     /posts/new                       PostsController#new                             StartFormToken, RequireAuthentication
GET     /posts/:id                       PostsController#show                            StartFormToken                         ObjectId
DELETE  /posts/:id/comments/:comment_id  CommentsController#destroy                      StartFormToken                         ObjectId, ObjectId
GET     /admin                           DashboardController (App/admin_routes.swift:9)  StartFormToken, RequireAuthentication
GET     /up                              HealthController (App/routes.swift:16)
```

Routes with a name of their own, such as `Root` and `Get`, show where they are
declared instead of the action's name.

Some mistakes stop the app when it starts, with a message that names the route.
Two routes for the same method and address are one:

```text
GET /about is declared twice
```

Another is a `Get` whose address has a value that its action does not take.

## What's next

- [Controllers](controllers.md) shows what to write in the actions.
- [Queries](queries.md) finds the documents they show.
- [The template language](the-template-language.md) explains the pages that link
  to your routes.
