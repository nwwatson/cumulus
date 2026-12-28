# Testing

This guide shows how to test a Cumulus app: its data and rules, its pages and
forms, and what happens behind sign-in and in the background.

After reading this guide, you will know:

- how to run your tests, and what they need
- how to test a model against a real database
- how to test a page and a form as a visitor's browser would use them
- how to test a page that needs sign-in
- how to keep tests from disturbing each other

## Before you start

You need a Cumulus app with a model and a few pages. [Getting
Started](getting-started.md) builds one. The tests use Swift Testing, which
comes with Swift: a function marked `@Test` is a test, and `#expect` checks
something in it. The examples use a blog's `Post`:

```swift app/models/Post.swift
# import CumulusData
# import Foundation
#
@Model("posts")
struct Post: Equatable {
    enum Status: String, Codable, Sendable {
        case draft, published
    }

    var id: ObjectID
    var title: String
    var body: String
    var status: Status = .draft
    var createdAt: Date
    var updatedAt: Date

    static var published: Query<Post> { Post.where(\.status == .published) }

    static var validations: [ValidationRule<Post>] { [.presence(\.title)] }
}
#
# extension Post {
#     init(title: String = "", body: String = "", status: Status = .draft) {
#         let now = Date()
#         self.init(id: ObjectID(), title: title, body: body, status: status, createdAt: now, updatedAt: now)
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
#     static let admin = Namespace("admin")
#     static let adminRoot = Root(in: admin, DashboardController.show)
#     static let posts = Resources(
#         index: PostsController.index, new: PostsController.new, create: PostsController.create,
#         show: PostsController.show)
#
#     static var body: some RouteContent {
#         Group(before: StartFormToken()) {
#             posts
#             adminRoot
#         }
#     }
# }
```

```swift app/config/configure.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
#     app.cumulus.models = [Post.self]
#     try app.cumulus.secrets.configure()
#     try app.cumulus.routes(Routes.self)
# }
```

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct DashboardController: Controller {
#     func show(_ req: Request) async throws -> String { "" }
# }
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> some AsyncResponseEncodable {
#         render(PostsIndex(posts: try await Post.published.all(on: req.db)))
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
# }
```

```html app/views/layouts/application.html
# @template(title: String, children: Slot)
# <!DOCTYPE html>
# <html>
#   <head>
#     <title>{ title }</title>
#     { context.csrfMetaTags }
#   </head>
#   <body>
#     @if let notice = context.flash.notice { <p>{ notice }</p> }
#     @children
#   </body>
# </html>
```

```html app/views/posts/index.html
# @template(posts: [Post])
# @layout(Layouts.Application(title: "Posts"))
# @for post in posts { <h2>{ post.title }</h2> }
```

```html app/views/posts/show.html
# @template(post: Post)
# @layout(Layouts.Application(title: post.title))
# <h1>{ post.title }</h1>
# <p>{ post.body }</p>
```

```html app/views/posts/new.html
# @template(post: Post, errors: [String])
# @layout(Layouts.Application(title: "New post"))
# <form id="post_form" action={ Routes.posts.path() } method="post">
#   { context.csrfTokenField }
#   @for error in errors { <p>{ error }</p> }
#   <input type="text" name="title" value={ post.title }>
#   <textarea name="body">
# { post.body }</textarea>
#   <button>Create post</button>
# </form>
```

## Run the tests

The tests are in `Tests/AppTests`. A new app has a few, and generators such as
`cumulus g scaffold` and `cumulus g auth` write tests for the code they make. Run
them all with:

```bash
swift test
```

While you work on one thing, run only the tests whose suite, function or file
matches a word:

```bash
swift test --filter PostsTests
```

`bin/check` checks the formatting, builds the app and runs every test. Run it
before you commit. A new app also has `.github/workflows/ci.yml`, which does the
same on GitHub each time you push to the branch `master` or open a pull request
for it. If your branch has another name, change it in that file.

### Know where the tests run

Each test starts the real app, with its routes and its database, but without a
server. So MongoDB has to be running. The tests of an app called `blog` use the
database `blog_test`. They never read `MONGO_URL`, so they cannot reach the
posts that you wrote in development. To use another address, set
`CUMULUS_TEST_MONGO_URL`:

```bash
CUMULUS_TEST_MONGO_URL=mongodb://db.example.com:27017/blog_test swift test
```

Nothing creates the indexes of this database for you. If a test needs one, for
example because two users must not have the same email address, run this once:

```bash
swift run App db prepare --env testing
```

Some things are different in tests, so that they are quick and send nothing:

- The app signs its cookies with a fixed key, and needs no `SECRET_KEY_BASE`.
- Jobs wait in the queue until a test runs them.
- An error shows the page that a visitor sees, and not its cause. The cause is
  in the output of the test.

> **Coming from Rails:** this is `bin/rails test` with the `test` environment.
> There are no fixtures, and a test does not run in a transaction that is undone
> at the end. What it stores stays in the database, so each test clears what it
> needs.

## Test a model

A rule or a query is best tested against a real database, because that is where
it runs. Write `Tests/AppTests/PostTests.swift`:

```swift Tests/AppTests/PostTests.swift
# import CumulusCore
# import CumulusData
# import Testing
# import Vapor
# import VaporTesting
#
@Suite("Post", .serialized)
struct PostTests {
    @Test("the published posts have no drafts among them")
    func published() async throws {
        try await withApp(configure: configure) { app in
            let db = try #require(app.cumulus.database.current)
            try await Post.where().deleteAll(force: true, on: db)
            var draft = Post(title: "Not yet", status: .draft)
            try await draft.create(on: db)
            var post = Post(title: "Hello", status: .published)
            try await post.create(on: db)

            let found = try await Post.published.all(on: db)

            #expect(found.map(\.title) == ["Hello"])
        }
    }

    @Test("a post needs a title")
    func needsATitle() async throws {
        try await withApp(configure: configure) { app in
            let db = try #require(app.cumulus.database.current)
            var post = Post(title: "")

            let failed = await #expect(throws: ValidationFailed<Post>.self) {
                try await post.create(on: db)
            }

            #expect(failed?.errors[\.title] == ["can't be blank"])
        }
    }
}
```

The file starts with these lines, as the tests that the generators write do.
Later examples in this guide leave them out:

```text
import CumulusCore
import CumulusData
import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import App
```

- `withApp(configure: configure)` starts the app as your `configure` sets it up,
  and stops it when the test ends.
- `app.cumulus.database.current` is the database. A test has no request, so
  there is no `req.db`.
- `deleteAll(force: true)` empties the collection, because an earlier run may
  have left posts there. Without `force`, Cumulus refuses to delete everything.
- `#expect(throws:)` gives back the error, so you can look at its messages.

`Post(title:status:)` is an initializer of your own that fills in the rest. With
one, a test names only the fields it is about.

> **Note:** if `cumulus g scaffold` made your posts, there is a suite for them
> already, called `PostsTests`. Put your tests in `extension PostsTests { }`
> instead of making a second suite.

A function that needs no database is an ordinary Swift function. Test it without
`withApp`, and the test takes no time at all.

## Test a page

A test of a page sends a request through your routes and looks at the answer.
Most of them do the same few things, so write a helper once. This one acts like
a visitor. Put it in `Tests/AppTests/Visitor.swift`:

```swift Tests/AppTests/Visitor.swift
# import CumulusCore
# import CumulusTesting
# import Vapor
# import VaporTesting
#
struct Visitor {
    let app: Application
    var browser = TestBrowser()

    /// Opens a page.
    mutating func open(_ path: some CustomStringConvertible) async throws -> TestingHTTPResponse {
        let response = try await app.testing().sendRequest(
            .GET, path.description, headers: browser.headers)
        browser.absorb(response.headers, body: response.body)
        return response
    }

    /// Sends a form.
    mutating func send(
        _ fields: [String: String], to path: some CustomStringConvertible
    ) async throws -> TestingHTTPResponse {
        let response = try await app.testing().sendRequest(
            .POST, path.description, headers: browser.headers,
            beforeRequest: { try $0.content.encode(fields, as: .urlEncodedForm) })
        browser.absorb(response.headers, body: response.body)
        return response
    }
}
```

`TestBrowser` comes from the module `CumulusTesting`. It keeps the cookies and
the form token of each answer that you give to `absorb`, and `headers` sends
them with the next request.

Now a test reads like the visit it describes. This is
`Tests/AppTests/PostPagesTests.swift`:

```swift Tests/AppTests/PostPagesTests.swift
# import CumulusCore
# import CumulusData
# import CumulusTesting
# import Testing
# import Vapor
# import VaporTesting
#
extension PostTests {
    @Test("a post has a page")
    func show() async throws {
        try await withApp(configure: configure) { app in
            let db = try #require(app.cumulus.database.current)
            var post = Post(title: "Cats & dogs", body: "My first post.")
            try await post.create(on: db)
            var visitor = Visitor(app: app)

            let page = try await visitor.open(Routes.posts.path(post.id))

            #expect(page.status == .ok)
            #expect(page.body.string.contains("Cats &amp; dogs"))
        }
    }

    @Test("a post that is gone is a 404")
    func missing() async throws {
        try await withApp(configure: configure) { app in
            var visitor = Visitor(app: app)
            let page = try await visitor.open(Routes.posts.path(ObjectID()))
            #expect(page.status == .notFound)
        }
    }
}
```

The tests are in an `extension` of the suite from before, because both files use
the collection of posts. [Keep tests apart](#keep-tests-apart) explains why that
matters.

Take the address from `Routes`, and the test still works when you change a path.
The page has the title as HTML, so `&` is `&amp;` there, and an apostrophe is
`&#39;`.

Look for a short piece of the page that matters. A test that compares the whole
page fails with every change to the design.

> **Coming from Rails:** this is an integration test. `get` and `post` are
> functions that you write yourself, and there is no `assert_select`. Cumulus
> has no system tests: nothing here runs JavaScript. For that, use a tool that
> drives a real browser.

## Test a form

Open the page with the form first. It gives the browser the form token, and
without that the app refuses the form, in tests too:

```swift Tests/AppTests/PostPagesTests.swift
#
# extension PostTests {
    @Test("a new post is saved and shown")
    func create() async throws {
        try await withApp(configure: configure) { app in
            var visitor = Visitor(app: app)
            _ = try await visitor.open(Routes.posts.newPath())

            let answer = try await visitor.send(
                ["title": "Hello", "body": "My first post."], to: Routes.posts.path())

            #expect(answer.status == .seeOther)
            let address = try #require(answer.headers.first(name: .location))
            let page = try await visitor.open(address)
            #expect(page.body.string.contains("Post was successfully created."))
            #expect(page.body.string.contains("Hello"))
        }
    }

    @Test("a post without a title is not saved")
    func createWithoutATitle() async throws {
        try await withApp(configure: configure) { app in
            var visitor = Visitor(app: app)
            _ = try await visitor.open(Routes.posts.newPath())

            let answer = try await visitor.send(["title": "", "body": "Hi"], to: Routes.posts.path())

            #expect(answer.status == .unprocessableEntity)
            #expect(answer.body.string.contains("Title can&#39;t be blank"))
        }
    }
# }
```

A form that changes or deletes something is sent as a `POST` with the field
`_method`, as the page does it. To delete a post, open its page and send
`["_method": "delete"]` to its address.

These tests type the names of the fields themselves, so they do not notice a
wrong name in the HTML. `RenderedForm` does, and [Forms](forms.md#test-a-form)
shows how to use it.

## Test a page behind sign-in

`cumulus g auth` writes a helper for this in
`Tests/AppTests/SignedInBrowser.swift`. It makes a user, signs in with the real
form, and gives you the browser:

```swift Tests/AppTests/SignedInBrowser.swift
# import CumulusCore
# import CumulusData
# import CumulusTesting
# import Vapor
#
# func withSignedInBrowser(
#     _ app: Application, _ db: Database, _ test: (inout TestBrowser) async throws -> Void
# ) async throws {
#     var browser = TestBrowser()
#     try await test(&browser)
# }
```

```swift Tests/AppTests/DashboardTests.swift
# import CumulusCore
# import CumulusData
# import CumulusTesting
# import Testing
# import Vapor
# import VaporTesting
#
# struct DashboardTests {
    @Test("the dashboard opens for a signed-in user, and for nobody else")
    func needsSignIn() async throws {
        try await withApp(configure: configure) { app in
            let db = try #require(app.cumulus.database.current)
            try await withSignedInBrowser(app, db) { browser in
                var writer = Visitor(app: app, browser: browser)
                let page = try await writer.open(Routes.adminRoot.path())
                #expect(page.status == .ok)

                var stranger = Visitor(app: app)
                let answer = try await stranger.open(Routes.adminRoot.path())
                #expect(answer.status == .seeOther)
            }
        }
    }
# }
```

If writing a post needs sign-in in your app, start the tests of its form in the
same way.

Always test the second half too. A page that opens for a signed-in user says
nothing about who else can open it.

The helper deletes all users first, and lets only one test at a time use them.
So do not call it inside itself, and make other users inside its braces.

> **Note:** if you limit how often someone can sign in, as [Sessions and
> sign-in](sessions-and-sign-in.md#slow-down-guessing) shows, all your tests
> count as one visitor, and after a few of them sign-in answers with status 429.
> Put `try await app.cumulus.rateLimits.reset(named: "sign-in")` at the start of
> the helper.

## Test an API

A program that reads JSON sends other headers than a browser. `jsonHeaders` asks
for JSON, and a token goes where
[Controllers](controllers.md#answer-a-program-with-json) reads it:

```swift app/controllers/api_stand_ins.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostJSON: Content {
#     var title: String
# }
```

```swift Tests/AppTests/PostsAPITests.swift
# import CumulusCore
# import CumulusData
# import CumulusTesting
# import Testing
# import Vapor
# import VaporTesting
#
# struct PostsAPITests {
#     func readsPosts(_ app: Application, token: String) async throws {
        var headers = TestBrowser().jsonHeaders
        headers.bearerAuthorization = BearerAuthorization(token: token)
        let answer = try await app.testing().sendRequest(.GET, "/api/posts", headers: headers)
        #expect(answer.status == .ok)
        let posts = try answer.content.decode([PostJSON].self)
#         #expect(posts.count == 1)
#     }
# }
```

`PostJSON` is the struct that the action sends. Send one request without the
token as well, and expect the status `.unauthorized`.

## Test what happens in the background

The module `CumulusTesting` has a replacement for each part that a test should
not wait for, or not really do:

- **Jobs.** `app.cumulus.queue.performEnqueued()` runs the jobs that wait. If
  one of them throws, so does this line. [Jobs](jobs.md#test-a-job) has an
  example.
- **Mail.** `app.cumulus.mail.recording()` keeps every email instead of sending
  it, and gives you the list. An email sent with `deliverLater` is on it after
  `performEnqueued()`. [Mail](mail.md#test-an-email) has an example.
- **Uploaded files.** `app.cumulus.attachments.configureTemporaryRoot()` stores
  them in a folder that is deleted after the test.
  [Attachments](attachments.md#test-an-upload) has an example.
- **Changes to an open page.** `app.cumulus.streams.record(…)` records what is
  broadcast. [Turbo](turbo.md#test-it) has an example.
- **Requests from a payment or mail service.** `WebhookTestSignature` signs one
  as Stripe or SendGrid does.
- **Limits.** `app.cumulus.rateLimits.at(date) { }` runs the code in the braces
  as if it were that moment, to test a limit without waiting for its time to
  pass.

## Keep tests apart

Swift Testing runs many tests at the same time, and they all share one database.
If one test deletes every post while another opens the page of its own, the
second one fails, but not each time.

`.serialized` in `@Suite("Post", .serialized)` runs the tests of that suite one
after another. Other suites still run beside it. So follow two rules:

1. Only one suite may empty a collection, and all tests that use this collection
   are in it. A suite can be spread over several files with `extension`, as
   above.
2. A test in another suite that needs a post makes its own, finds it by its
   `id`, and never counts all posts.

The queue is a collection too. Put the tests that use `performEnqueued` in one
suite.

When a test fails only now and then, run them all one after another:

```bash
swift test --no-parallel
```

If it no longer fails, two suites probably use the same collection.

## What's next

- [Forms](forms.md#test-a-form) shows how to check that a form keeps every
  value.
- [Turbo](turbo.md#test-it) shows how to test a change to an open page.
- [Sessions and sign-in](sessions-and-sign-in.md) explains the sign-in that the
  helper uses.
