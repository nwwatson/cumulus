# Sessions and sign-in

This guide shows how to remember something about a visitor between two requests:
a message, a choice, or who they are.

After reading this guide, you will know:

- how to show a message on the next page
- how to keep a value in a cookie that a visitor cannot change
- how the token in every form protects your visitors
- how to add sign-in and protect pages with it
- how to sign someone out on every device

## Before you start

You need a Cumulus app. [Getting Started](getting-started.md) builds one.
[Routing](routing.md) and [Controllers](controllers.md) explain the routes,
actions and filters used here. A filter is code that runs before an action and
can stop the request. The examples use a blog's `Post`:

```swift app/models/Post.swift
# import CumulusData
# import Foundation
#
@Model("posts")
struct Post {
    var id: ObjectID
    var title: String
    var createdAt: Date
}
```

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PagesController: Controller {
#     func home(_ req: Request) async throws -> String { "" }
# }
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> String { "" }
#     func new(_ req: Request) async throws -> String { "" }
#     func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.posts.path()) }
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
#     func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path())
#     }
# }
```

```swift app/config/routes.swift
# import CumulusCore
#
# enum Routes: RouteDefinition {
#     static var body: some RouteContent {
#         Group(before: StartFormToken()) {
#             root
#             posts
#         }
#     }
# }
```

```swift app/config/posts_routes.swift
# import CumulusCore
#
# extension Routes {
#     static let root = Root(PagesController.home)
#     static let posts = Resources(
#         index: PostsController.index, new: PostsController.new, create: PostsController.create,
#         show: PostsController.show, destroy: PostsController.destroy)
# }
```

A web server does not know that two requests come from the same person. The
browser has to say so, with a cookie: a small text the server gives it, which it
sends back with every request.

## Set the secret key

Cumulus signs its cookies. The browser can read a signed cookie, but if someone
changes it, the signature no longer fits and the app ignores it. Turn this on in
`app/config/configure.swift`, before the routes:

```swift app/config/configure.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
    try app.cumulus.secrets.configure()
    try app.cumulus.routes(Routes.self)
# }
```

In development and in tests, the key is a fixed one that anyone can look up. In
production the app reads it from `SECRET_KEY_BASE`, and does not start without
it. Make one with:

```bash
openssl rand -hex 64
```

> **Warning:** keep this key out of your repository. Someone who has it can make
> a cookie for any visitor. If you change it, every cookie from before stops
> working, and everyone is signed out.

## Show a message once

After a form is saved, the visitor is sent to another page. A message for that
page is called a flash. Give it to the redirect:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PagesController: Controller {
#     func home(_ req: Request) async throws -> String { "" }
# }
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> String { "" }
#     func new(_ req: Request) async throws -> String { "" }
#     func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.posts.path()) }
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
#
    func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
        let post = try await Post.find(\.id, id, on: req.db)
        try await post.delete(on: req.db)
        return .redirect(to: Routes.posts.path(), notice: "The post is deleted.")
    }
# }
```

Show it in the layout, so that every page can have one:

```html app/views/layouts/application.html
@template(title: String, children: Slot)
<!DOCTYPE html>
<html>
  <head>
    <meta charset="utf-8">
    <title>{ title }</title>
    { context.csrfMetaTags }
    { context.importmapTags }
  </head>
  <body>
    @if let notice = context.flash.notice { <p>{ notice }</p> }
    @if let alert = context.flash.alert { <p>{ alert }</p> }
    <main>@children</main>
  </body>
</html>
```

There are two: `notice` for something that worked and `alert` for something that
did not. The first page that is shown uses up the message. It is gone after a
reload.

> **Note:** the pages that `cumulus g scaffold` writes show the `notice`
> themselves. When it is in the layout, delete that line from them, or the
> message appears twice.

In a filter, or in an action that redirects with `req.redirect`, set the message
on the request:

```swift app/controllers/flash_example.swift
# import CumulusCore
# import Vapor
#
# func refuse(_ req: Request) throws {
    req.flash.alert = "That page has moved."
    throw Abort.redirect(to: Routes.root.path())
# }
```

To show a message on the page you are answering with, and not on the next one,
give it to `render`: `render(page, alert: "…")`.

> **Coming from Rails:** a flash holds only `notice` and `alert`. The last case
> is `flash.now`. There is no `flash.keep`.

## Remember a choice

`req.signedCookies` keeps a value of your own in the visitor's browser. This
action remembers that a visitor closed the welcome box:

```swift app/controllers/WelcomeController.swift
import CumulusCore
import Foundation
import Vapor

struct WelcomeController: Controller {
    func destroy(_ req: Request) async throws -> FormOutcome {
        let nextYear = Date().addingTimeInterval(365 * 24 * 60 * 60)
        req.signedCookies.set("welcome_closed", "yes", expires: nextYear)
        return .redirect(to: req.back(or: Routes.root.path()))
    }
}
```

Read it with the same name, and delete it when it is no longer needed:

```swift app/controllers/welcome_example.swift
# import CumulusCore
# import Vapor
#
# func welcome(_ req: Request) -> Bool {
    let isClosed = req.signedCookies["welcome_closed"] == "yes"
#     return isClosed
# }
#
# func showWelcomeAgain(_ req: Request) {
    req.signedCookies.delete("welcome_closed")
# }
```

The value is `nil` when there is no such cookie, or when someone changed it.
Without `expires`, the browser forgets the cookie when it is closed.

> **Warning:** a signed cookie is not secret. The visitor can read it, and can
> send an old one again. Keep an id or a random token in it, and the rest in
> your database. A browser also refuses a cookie of more than about 4,000
> characters.

The names `flash` and `form_token` are taken, and `session_token` is the one
that sign-in uses.

> **Coming from Rails:** this is `cookies.signed`. There is no `session` hash
> and no encrypted cookie.

## Protect your forms

Another site could show a button that sends a form to yours. The browser would
add your visitor's cookies, and your app would think the visitor asked for it.
This is called cross-site request forgery, or CSRF.

A secret token prevents it. The visitor's browser has it in a cookie, and every
form sends it too. Another site cannot read it, so its form is refused. You need
three things:

1. The filter `StartFormToken`, around every page with a form. It gives the
   visitor a token.
2. `{ context.csrfTokenField }` in every form with `method="post"`.
3. `{ context.csrfMetaTags }` in the `<head>` of the layout, as above. Turbo,
   the script that a new app includes, reads the token there.

A form looks like this:

```html app/views/components/delete_post.html
@template(post: Post)
<form id="delete_post_form" action={ Routes.posts.path(post.id) } method="post">
  { context.csrfTokenField }
  <input type="hidden" name="_method" value="delete">
  <button>Delete</button>
</form>
```

Cumulus checks the token on every route that is not a `GET`, before any of your
code runs. You cannot forget the check, only the field. A request without the
right token gets status 422 and a page that says the form has expired.

If you send a request from JavaScript of your own, add the token as a header:

```text
fetch("/posts", {
  method: "POST",
  headers: {
    "X-CSRF-Token": document.querySelector("meta[name=csrf-token]").content,
    "Content-Type": "application/x-www-form-urlencoded",
  },
  body: new URLSearchParams({ title: "Hello" }),
})
```

> **Warning:** never change anything in a route that answers `GET`. Such a route
> has no check, and browsers and search engines open links by themselves.

## Add sign-in

One command writes sign-in for you:

```bash
cumulus g auth
```

It adds to your app:

- `User`, with an email address, a name, a role and a password
- `Session`, one document for each browser that is signed in
- pages to sign in, and to make the first user
- the filters `ResumeSession` and `RequireAuthentication`
- a small admin page, and tests for all of this

The code is yours. Read it and change it. It ends with a list of steps to do by
hand. First, the routes:

```swift app/config/routes.swift again
import CumulusCore

enum Routes: RouteDefinition {
    static var body: some RouteContent {
        Group(before: StartFormToken(), ResumeSession()) {
            root
            posts
            adminSetup
            adminSession
            Group(before: RequireAuthentication()) { adminRoot }
        }
    }
}
```

Then the models and a setting for the tests:

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
    app.cumulus.models = [Post.self, User.self, Session.self]
    // …
    try app.cumulus.secrets.configure()
    // Hashing a password is slow on purpose. Tests use a cheaper setting.
    if app.environment == .testing { app.passwords.use(.bcrypt(cost: 4)) }
    try app.cumulus.routes(Routes.self)
# }
```

And the indexes, one of which stops two users from having the same email
address:

```bash
cumulus db prepare
```

```swift app/controllers/auth_stand_ins.swift
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# enum Current {
#     static let session = RequestLocal<Session?>(default: nil)
#     static let user = RequestLocal<User?>(default: nil)
#     static let signedInUser = RequestLocal<User>()
# }
#
# @Model("users")
# struct User {
#     enum Role: String, Codable, Sendable {
#         case admin, writer
#     }
#
#     var id: ObjectID
#     var email: String
#     var displayName: String
#     var passwordDigest: String
#     var role: Role
#     var password: String?
#     var passwordConfirmation: String?
#     var createdAt: Date
#     var updatedAt: Date
# }
#
# extension User {
#     init(displayName: String, email: String, role: Role, passwordDigest: String = "") {
#         let now = Date()
#         self.init(
#             id: ObjectID(), email: email, displayName: displayName, passwordDigest: passwordDigest,
#             role: role, createdAt: now, updatedAt: now)
#     }
#
#     mutating func setPassword(
#         _ plain: String, confirmation: String?, using hasher: AsyncPasswordHasher
#     ) async throws {
#         password = plain
#         passwordConfirmation = confirmation
#         passwordDigest = try await hasher.hash(plain).get()
#     }
# }
#
# @Model("sessions")
# struct Session {
#     var id: ObjectID
#     var userID: ObjectID
#     var userAgent: String?
#     var createdAt: Date
#     var updatedAt: Date
# }
#
# func startSession(_ user: User, _ req: Request) async throws {}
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
#     func show(_ req: Request) async throws -> String { "" }
#     func new(_ req: Request) async throws -> String { "" }
#     func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.root.path()) }
#     func destroy(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.root.path()) }
# }
#
# enum Admin {
#     typealias SessionsController = StandInController
# }
#
# extension Routes {
#     static let admin = Namespace("admin")
#     static let adminRoot = Root(in: admin, StandInController.show)
#     static let adminSetup = Resource(
#         "setup", in: admin, new: StandInController.new, create: StandInController.create)
# }
```

```swift app/config/auth_routes.swift
# import CumulusCore
# import CumulusData
#
# extension Routes {
#     static let adminSession = Resource(
#         "session", in: admin,
#         new: Admin.SessionsController.new, create: Admin.SessionsController.create,
#         destroy: Admin.SessionsController.destroy
#     ).before(RateLimit(10, per: .seconds(180), name: "sign-in"), only: .create)
# }
```

Open [localhost:8080/admin](http://localhost:8080/admin). While there are no
users, it leads to a page that makes the first one, with the role `admin`. After
that, this page sends you to sign in.

> **Warning:** anyone who opens a new site first can make that first user. Do it
> yourself as soon as the site is running.

### What happens when someone signs in

The app checks the password and saves a `Session` with a long random token. The
browser gets the token in the cookie `session_token`. On each request,
`ResumeSession` looks the token up and finds the user.

A session lasts 14 days, and then the user signs in again. The number is
`lifetime` in `app/models/Session.swift`. The password is not stored, only a
bcrypt digest of it, from which it cannot be read back.

## Protect a page

Put the route behind `RequireAuthentication`. A visitor who is not signed in is
sent to the sign-in page:

```swift app/config/posts_routes.swift again
import CumulusCore

extension Routes {
    static let root = Root(PagesController.home)
    static let posts = Resources(
        index: PostsController.index,
        new: PostsController.new,
        create: PostsController.create,
        show: PostsController.show,
        destroy: PostsController.destroy
    ).before(RequireAuthentication(), except: .index, .show)
}
```

Everyone can read the posts here, and only signed-in users can write one. To
protect every route in a list, put them in a `Group(before:
RequireAuthentication())`, as `adminRoot` is above.

> **Note:** after signing in, the user always arrives at `/admin`, and not at
> the page they asked for first.

### Use the signed-in user

There are two ways to ask who it is:

- `Current.user.value` is the user, or `nil`. Any page behind `ResumeSession`
  can read it.
- `Current.signedInUser.value` is never `nil`. Read it only behind
  `RequireAuthentication`.

```html app/views/components/sign_in_status.html
@if let user = Current.user.value {
  <form action={ Routes.adminSession.path() } method="post">
    { context.csrfTokenField }
    <input type="hidden" name="_method" value="delete">
    <button>Sign out { user.displayName }</button>
  </form>
} @else {
  <a href={ Routes.adminSession.newPath() }>Sign in</a>
}
```

> **Warning:** reading `Current.signedInUser` on a route that is not behind
> `RequireAuthentication` stops the whole server. If you are not sure, use
> `Current.user`.

### Ask for more than a sign-in

`RequireAuthentication` checks that someone is signed in, and not what they may
do. Write a filter of your own for that:

```swift app/controllers/filters/RequireAdmin.swift
import CumulusCore
import Vapor

struct RequireAdmin: BeforeFilter {
    func before(_ req: Request) async throws {
        guard Current.user.value?.role == .admin else { throw Abort(.forbidden) }
    }
}
```

List it after the filter it depends on: `Group(before: RequireAuthentication(),
RequireAdmin())`.

A rule about one document belongs in the action, where the document is. For
example, a writer may delete only their own posts. Look the post up with both
ids, and someone else's post is a 404:

```swift app/controllers/OwnPostsController.swift
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# @Model("own_posts")
# struct OwnPost {
#     var id: ObjectID
#     var authorID: ObjectID
# }
#
# struct OwnPostsController: Controller {
#     typealias Post = OwnPost
#
    func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
        let writer = Current.signedInUser.value
        guard let post = try await Post.where(\.id == id, \.authorID == writer.id).first(on: req.db)
        else { throw Abort(.notFound) }
        try await post.delete(on: req.db)
        return .redirect(to: Routes.posts.path(), notice: "The post is deleted.")
    }
# }
```

This `Post` has an `authorID`, which [Getting
Started](getting-started.md#remember-who-wrote-a-post) adds.

## Slow down guessing

The generated code limits how often one address on the network can try to sign
in: ten times in three minutes. The next try gets status 429, until the three
minutes are over. The limit is part of the route:

```swift app/config/auth_routes.swift again
# import CumulusCore
# import CumulusData
#
# extension Routes {
    static let adminSession = Resource(
        "session", in: admin,
        new: Admin.SessionsController.new, create: Admin.SessionsController.create,
        destroy: Admin.SessionsController.destroy
    ).before(RateLimit(10, per: .seconds(180), name: "sign-in"), only: .create)
# }
```

Change the numbers there. Only sending the form counts, not opening the page.
The counts are in the database, and `cumulus db prepare` creates their index.

If the app runs behind a proxy, set `app.cumulus.trustedProxies`, as
[Deploying](deploying.md#prepare-the-app) shows. Otherwise all visitors seem to
have the proxy's address and share one count.

## Sign someone out everywhere

Signing out deletes the session, so the cookie is worth nothing, even to someone
who copied it. To sign a user out on every device, delete all their sessions. Do
this when they change their password:

```swift app/models/User+Password.swift
import CumulusCore
import CumulusData
import Vapor

extension User {
    mutating func changePassword(to new: String, confirmation: String, on req: Request) async throws {
        try await setPassword(new, confirmation: confirmation, using: req.passwordHasher)
        try await save(on: req.db)
        try await Session.where(\.userID == id).deleteAll(on: req.db)
        try await startSession(self, req)
    }
}
```

`setPassword` and `startSession` are in the generated code. `save` checks the
rules for a password and throws if the new one does not follow them, so nobody
is signed out by a mistake. The last line signs in the browser that asked, with
a new session.

> **Note:** an empty new password changes nothing, and `save` then succeeds.
> Check for it before you call this.

## Add more users

There is no page where people sign up, and none to reset a forgotten password.
You write the ones you need. This is the part that saves a new user:

```swift app/controllers/admin/UsersController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func addWriter(name: String, email: String, password: String, on req: Request) async throws -> User {
    var user = User(displayName: name, email: email, role: .writer)
    try await user.setPassword(password, confirmation: password, using: req.passwordHasher)
    try await user.create(on: req.db)
#     return user
# }
```

> **Coming from Rails:** `cumulus g auth` is close to `bin/rails generate
> authentication`, without its password reset.

## What's next

- [Forms](forms.md) shows how to write the forms that the token protects.
- [Turbo](turbo.md) updates a page without loading it again.
- [Validations and callbacks](validations-and-callbacks.md) shows how to check
  what a new user types.
