# Controllers

This guide shows how to write the code that answers a request: with a page, a
redirect, an error or JSON.

After reading this guide, you will know:

- how to load data and show it on a page
- how to answer when something is missing or not allowed
- how to answer a form
- how to run the same code before many actions
- how to answer another program with JSON

## Before you start

You need a Cumulus app, which [Getting Started](getting-started.md) builds, and
to know how to connect an address to an action. [Routing](routing.md) explains
that. The examples use a blog's `Post`:

```swift app/models/Post.swift
# import CumulusData
# import Foundation
#
@Model("posts")
struct Post {
    var id: ObjectID
    var title: String
    var body: String
    var published = false
    var createdAt: Date
    var updatedAt: Date
#
#     static var validations: [ValidationRule<Post>] { [.presence(\.title)] }
}
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), title: "", body: "", createdAt: now, updatedAt: now)
#     }
#
#     struct Draft: Decodable, Sendable {
#         var title: String
#         var body: String
#     }
#
#     mutating func apply(_ draft: Draft) {
#         title = draft.title
#         body = draft.body
#     }
# }
```

```swift app/config/routes.swift
# import CumulusCore
# import CumulusData
#
# enum Routes: RouteDefinition {
#     static let root = Root(PostsController.index)
#     static let posts = Resources(
#         index: PostsController.index, new: PostsController.new, create: PostsController.create,
#         show: PostsController.show)
#
#     static var body: some RouteContent {
#         Group(before: StartFormToken()) {
#             root
#             posts
#         }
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
#     func new(_ req: Request) async throws -> String { "" }
#     func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.posts.path()) }
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
# }
```

```html app/views/posts/index.html
# @template(posts: [Post])
# <ul>@for post in posts { <li><a href={ Routes.posts.path(post.id) }>{ post.title }</a></li> }</ul>
```

```html app/views/posts/new.html
# @template(post: Post, errors: [String])
# <form id="post_form" action={ Routes.posts.path() } method="post">
#   { context.csrfTokenField }
#   @for error in errors { <p>{ error }</p> }
#   <input type="text" name="title" value={ post.title }>
#   <textarea name="body">
# { post.body }</textarea>
#   <button>Create post</button>
# </form>
```

## Show a page

A controller is a struct whose functions are actions. Each action gets the
request and returns the answer:

```swift app/controllers/PostsController.swift again
import CumulusCore
import CumulusData
import Vapor

struct PostsController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        let posts = try await Post.where(\.published == true)
            .sort(\.createdAt, .descending)
            .all(on: req.db)
        return render(PostsIndex(posts: posts))
    }

    func show(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
        render(PostsShow(post: try await Post.find(\.id, id, on: req.db)))
    }
#
#     func new(_ req: Request) async throws -> some AsyncResponseEncodable {
#         render(PostsNew(post: Post(), errors: []))
#     }
#
#     func create(_ req: Request) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path())
#     }
}
```

`PostsShow` is the template `app/views/posts/show.html`. Its first line says
which values it needs:

```html app/views/posts/show.html
@template(post: Post)
<h1>{ post.title }</h1>
<p>{ post.body }</p>
```

`render` takes the template with its values and makes the page. `some
AsyncResponseEncodable` means "something that can be an answer", so you do not
have to write the page's full type.

`req.db` is the database. `id` comes from the address, already checked and
turned into an `ObjectID`.

> **Warning:** Cumulus makes one copy of a controller and uses it for every
> request, often for several at once. Do not keep anything about a visitor in a
> property. Use a local variable, or [a value for one
> request](#share-a-value-with-every-page).

> **Coming from Rails:** a page gets its values as arguments, not as instance
> variables, so a page with a missing value does not compile. There is no
> implicit render: an action returns its page.

### Read the rest of the address

An address can end with a query, such as `/posts?q=swift&page=2`. Ask for each
value by name and type:

```swift app/controllers/SearchController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
struct SearchController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        let search = req.query[String.self, at: "q"] ?? ""
        let page = max(1, req.query[Int.self, at: "page"] ?? 1)

        let posts = try await Post.where(\.published == true, .contains(\.title, search))
            .sort(\.createdAt, .descending)
            .skip((page - 1) * 20)
            .limit(20)
            .all(on: req.db)
        return render(PostsIndex(posts: posts))
    }
}
```

A value that is missing, or that is not a number where you ask for an `Int`, is
`nil`. A visitor can type anything here, so choose what `nil` means, and set a
limit where a large number would cost you something.

## Answer without a page

An action can return other things than a page. A `String` is sent as plain text:

```swift app/controllers/HealthController.swift
# import CumulusCore
# import Vapor
#
struct HealthController: Controller {
    func show(_ req: Request) async throws -> String { "ok" }
}
```

Templates for [feeds and plain text](non-html-templates.md) go through the same
`render`, which sets the right content type for each.

### Say that something is not there

`find` throws when there is no such post, and the visitor gets a 404 page. Throw
an `Abort` to do the same yourself:

```swift app/controllers/PublishedPostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
struct PublishedPostsController: Controller {
    func show(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
        let post = try await Post.find(\.id, id, on: req.db)
        guard post.published else { throw Abort(.notFound) }
        return render(PostsShow(post: post))
    }
}
```

`.notFound` is status 404. Others you may need are `.forbidden`, for a visitor
who is known but may not do this, and `.tooManyRequests`.

A new app has pages for 404, 422 and 500 in its `public` folder. Edit
`public/404.html` to change what a visitor sees. Any other status gets a plain
page with its name. A visitor never sees the text of an error, so you can write
a `reason` for yourself, and it goes to the log:

```swift app/controllers/PublishedPostsController.swift
#
# func refuse(_ post: Post) throws {
    throw Abort(.forbidden, reason: "post \(post.id.hexString) is not published")
# }
```

An error that is not an `Abort` gives a 500 page. In development, a 500 page
shows the cause.

### Send the visitor to another page

An action that shows pages can redirect instead. It then returns two kinds of
answer, so write `any` in place of `some`:

```swift app/controllers/RandomPostController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
struct LatestPostController: Controller {
    func show(_ req: Request) async throws -> any AsyncResponseEncodable {
        let latest = try await Post.where(\.published == true)
            .sort(\.createdAt, .descending)
            .first(on: req.db)
        guard let latest else { return render(PostsIndex(posts: [])) }
        return req.redirect(to: Routes.posts.path(latest.id).description)
    }
}
```

`req.redirect` takes text, so end the path with `.description`. For an address
that has moved for good, add `redirectType: .permanent`. Browsers remember that
answer, so be sure of it.

> **Warning:** never redirect to an address that came from the visitor, such as
> a `?next=` in the query. Someone could then make a link to your site that ends
> on theirs. Redirect to one of your own routes.

## Answer a form

An action that changes something, such as `create`, `update` and `destroy`,
returns a `FormOutcome`. It is either a redirect or the form again:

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
#         render(PostsShow(post: try await Post.find(\.id, id, on: req.db)))
#     }
#
    func new(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(PostsNew(post: Post(), errors: []))
    }

    func create(_ req: Request) async throws -> FormOutcome {
        var post = Post()
        post.apply(try req.form(Post.Draft.self))
        do {
            try await post.create(on: req.db)
        } catch let failed as ValidationFailed<Post> {
            return .invalid(render(PostsNew(post: post, errors: failed.errors.fullMessages)))
        }
        return .redirect(to: Routes.posts.path(post.id), notice: "Post created.")
    }
# }
```

`req.form` reads the form into `Post.Draft`, a struct with the fields a visitor
may set, and `apply` copies them to the post. [Forms](forms.md) explains both,
and the page with the form.

- `.redirect` sends the browser to another page with status 303. Reloading that
  page does not send the form a second time. The page after it can show the
  `notice`, as
  [Sessions and sign-in](sessions-and-sign-in.md#show-a-message-once) explains.
- `.invalid` shows a page with status 422, which says that something in the form
  was wrong.

A page by itself is not accepted. The route expects a `WriteResponse`, which
`FormOutcome` is and a page is not, so the app does not compile:

```swift app/controllers/PostsController.swift fails: async throws -> any WriteResponse'
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> some AsyncResponseEncodable {
#         render(PostsIndex(posts: []))
#     }
#
#     func new(_ req: Request) async throws -> some AsyncResponseEncodable {
#         render(PostsNew(post: Post(), errors: []))
#     }
#
#     func show(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
#         render(PostsShow(post: Post()))
#     }
#
    func create(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(PostsShow(post: Post()))
    }
# }
```

This is on purpose. A new app includes Turbo, a script that sends forms without
loading the whole page again, and Turbo treats a plain page as an error when it
expects an answer to a form.

### Go back to where the form was

A button can be on many pages. To return the visitor to the one they were on,
ask the request:

```swift app/controllers/BookmarksController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
struct BookmarksController: Controller {
    func create(_ req: Request, postID: ObjectID) async throws -> FormOutcome {
        // …
        .redirect(to: req.back(or: Routes.root.path()), notice: "Bookmarked.")
    }
}
```

`back` reads the page's address from the request. If the browser did not send
one, or it is on another site, the visitor goes to the path after `or:`.

### Send the visitor to another site

To send someone to a payment page, for example, use `toExternal:`:

```swift app/controllers/CheckoutController.swift
# import CumulusCore
# import Foundation
# import Vapor
#
# struct CheckoutController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        let page = try await startCheckout(req)
        return try .redirect(toExternal: page)
    }
#
#     private func startCheckout(_ req: Request) async throws -> URL {
#         guard let url = URL(string: "https://example.com/pay") else { throw Abort(.internalServerError) }
#         return url
#     }
# }
```

Add `data-turbo="false"` to the form that leads here. Turbo cannot follow a
redirect to another site, and the button would seem to do nothing.

## Run code before an action

A filter is a struct with one function, `before`. It runs before the action, and
the action does not run if it throws:

```swift app/controllers/filters/BlogIsOpen.swift
import CumulusCore
import Vapor

struct BlogIsOpen: BeforeFilter {
    func before(_ req: Request) async throws {
        guard Environment.get("BLOG_CLOSED") == nil else { throw Abort(.serviceUnavailable) }
    }
}
```

Give it to a `Group` in the routes, and it runs before every action in there:

```swift app/config/routes.swift again
# import CumulusCore
# import CumulusData
#
enum Routes: RouteDefinition {
#     static let root = Root(PostsController.index)
#     static let posts = Resources(
#         index: PostsController.index, new: PostsController.new, create: PostsController.create,
#         show: PostsController.show)
#
    // …
    static var body: some RouteContent {
        Group(before: BlogIsOpen(), StartFormToken()) {
            root
            posts
        }
    }
}
```

To put a filter on some actions of a resource and not on others, write it on the
resource, such as `.before(BlogIsOpen(), only: .new, .create)`.
[Routing](routing.md#run-a-check-before-some-routes) explains this.

A filter cannot return a page. It lets the request through or throws. To send
the visitor elsewhere, throw a redirect:

```swift app/controllers/filters/BlogIsOpen.swift
#
struct ClosedPageInstead: BeforeFilter {
    func before(_ req: Request) async throws {
        guard Environment.get("BLOG_CLOSED") == nil else {
            throw Abort.redirect(to: Routes.root.path())
        }
    }
}
```

Do not put the page it leads to behind the same filter, or the visitor goes in
circles.

> **Coming from Rails:** a filter is a type and not a method of the controller.
> There is no `after_action` and no `around_action`. For code around every
> request, write a Vapor middleware.

### Share a value with every page

Some values belong on every page, such as the categories in a menu. Load them in
a filter instead of in every action. A `RequestLocal` holds a value for one
request:

```swift app/models/Current.swift
import CumulusCore

enum Current {
    static let categories = RequestLocal<[Category]>(default: [])
}
```

```swift app/models/Category.swift
# import CumulusData
#
# @Model("categories")
# struct Category {
#     var id: ObjectID
#     var name: String
# }
```

The filter sets it:

```swift app/controllers/filters/LoadCategories.swift
import CumulusCore
import CumulusData
import Vapor

struct LoadCategories: BeforeFilter {
    func before(_ req: Request) async throws {
        Current.categories.value = try await Category.where().sort(\.name).all(on: req.db)
    }
}
```

Any template can read it, a layout or a component too:

```html app/views/components/category_menu.html
<nav>
  @for category in Current.categories.value { <span>{ category.name }</span> }
</nav>
```

The value is gone when the request ends, and two requests never see each
other's.

> **Warning:** a `RequestLocal` without a `default` stops the whole server when
> something reads it before it was set. Leave the default out only when every
> route that reads it is behind the filter.

> **Coming from Rails:** this is `Current`, from
> `ActiveSupport::CurrentAttributes`.

If you ran `cumulus g auth`, your app already has a `Current`. Add your own
values there.

## Answer a program with JSON

Another program does not want a page. Say which fields it gets in a struct of
its own, so that a new field in the model is not made public by accident:

```swift app/controllers/api/PostData.swift
import CumulusData
import Foundation

struct PostData: Codable, Sendable {
    var id: String
    var title: String
    var createdAt: Date

    init(_ post: Post) {
        id = post.id.hexString
        title = post.title
        createdAt = post.createdAt
    }
}
```

An action returns it in a `JSONResponse`, and reads what the program sent with
`req.json`:

```swift app/controllers/api/APIPostsController.swift
import CumulusCore
import CumulusData
import Vapor

enum API {}

extension API {
    struct PostsController: Controller {
        struct NewPost: Decodable, Sendable {
            var title: String
            var body: String
        }

        func index(_ req: Request) async throws -> JSONResponse<[PostData]> {
            let posts = try await Post.where(\.published == true).limit(50).all(on: req.db)
            return .ok(posts.map(PostData.init))
        }

        func create(_ req: Request) async throws -> JSONResponse<PostData> {
            let sent = try req.json(NewPost.self)
            var post = Post()
            post.title = sent.title
            post.body = sent.body
            try await post.create(on: req.db)
            return .created(PostData(post))
        }
    }
}
```

The file is not called `PostsController.swift`, because Swift does not allow two
files with the same name in one app.

`.ok` is status 200 and `.created` is 201. `.noContent` has no body. For any
other, write `.status(.accepted, …)`.

There is no `do` and `catch` in `create`. In a group with `errors: .json`, every
error becomes JSON by itself:

```swift app/config/api_routes.swift
# import CumulusCore
# import CumulusData
#
# enum APIRoutes: RouteDefinition {
    static let api = Namespace("api")
    static let apiPosts = Resources(
        in: api, index: API.PostsController.index, create: API.PostsController.create)

    static var body: some RouteContent {
        Group(
            before: RateLimit(60, per: .seconds(60), name: "api"), RequireAPIToken(),
            formToken: .skip, errors: .json
        ) {
            apiPosts
        }
    }
# }
```

- A post that breaks a rule gives status 422 and `{"error":"Title can't be
  blank"}`.
- A body that is not JSON, or that lacks a key, gives 400 or 415 and names the
  key.
- An error you did not expect gives 500 and `{"error":"Internal server error"}`.
  The cause is only in the log.

`formToken: .skip` turns off the check that protects browser forms, because a
program has no form token. Something else must then say who is asking. Here it
is a secret that each program sends in a header:

```swift app/controllers/filters/RequireAPIToken.swift
import CumulusCore
import CumulusData
import Vapor

struct RequireAPIToken: BeforeFilter {
    func before(_ req: Request) async throws {
        guard let token = req.headers.bearerAuthorization?.token,
            try await APIToken.where(\.digest == APIToken.digest(of: token)).exists(on: req.db)
        else { throw Abort(.unauthorized, reason: "Invalid API token") }
    }
}
```

```swift app/models/APIToken.swift
import CumulusData
import Vapor

@Model("api_tokens")
struct APIToken {
    var id: ObjectID
    var name: String
    var digest: String
    var createdAt: Date

    static var indexes: [Index<APIToken>] { [Index(\.digest, unique: true)] }

    static func digest(of token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).hex
    }
}
```

The database holds only a digest, from which nobody can work out the token. Make
a token with `SecureToken.urlSafe(bytes: 32)`, show it once, and store its
digest. Add `APIToken.self` to the models in `app/config/configure.swift`, and
run `cumulus db prepare`.

`RateLimit` allows each address on the network 60 requests a minute and answers
the next one with status 429. It is first in the list, so that wrong tokens
count too. Behind a proxy, such as a load balancer, every request seems to come
from the proxy. Set `app.cumulus.trustedProxies` so that Cumulus can tell
visitors apart.

> **Warning:** here `reason` is public. In a group with `errors: .json`, the
> text of an `Abort` is sent to the program.

> **Coming from Rails:** `errors: .json` takes the place of `rescue_from` in a
> base controller, and `RateLimit` is `rate_limit`. There is no `respond_to`.
> Give JSON a route of its own.

## What's next

- [Sessions and sign-in](sessions-and-sign-in.md) shows how to remember a visitor
  and protect pages.
- [Turbo](turbo.md) changes part of a page after a form.
- [Validations and callbacks](validations-and-callbacks.md) explains the rules
  that `create` checks.
