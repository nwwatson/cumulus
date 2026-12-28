# Mail

This guide shows how to write an email, send it from an action or a job, and
read it on your own machine before anyone gets one.

After reading this guide, you will know:

- how to write an email as HTML and as plain text
- how to link from an email to a page of your app
- how to send an email without making the visitor wait
- how to read the emails that your app writes in development
- how to send real emails, and how to test them

## Before you start

You need a Cumulus app, and you should know how to write a page.
[The template language](the-template-language.md) explains that. The examples
use a blog where readers comment on a post:

```swift app/models/Post.swift
# import CumulusData
#
@Model("posts")
struct Post {
    var id: ObjectID
    var title: String
    var authorName: String
    var authorEmail: String?
}
#
# extension Post {
#     init() { self.init(id: ObjectID(), title: "", authorName: "") }
# }
```

```swift app/models/Comment.swift
# import CumulusData
#
@Model("comments")
struct Comment {
    var id: ObjectID
    var postID: ObjectID
    var name: String
    var body: String
}
#
# extension Comment {
#     init() { self.init(id: ObjectID(), postID: ObjectID(), name: "", body: "") }
# }
```

```swift app/config/routes.swift
# import CumulusCore
# import CumulusData
#
# enum Routes: RouteDefinition {
#     static let posts = Resources(show: PostsController.show)
#     static let comments = Resources(create: CommentsController.create)
#     static let subscription = Resource("subscription", edit: SubscriptionController.edit)
#     static var body: some RouteContent {
#         Group(before: StartFormToken()) {
#             posts
#             comments
#             subscription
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
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
# }
```

```swift app/controllers/SubscriptionController.swift
# import CumulusCore
# import Vapor
#
# struct SubscriptionController: Controller {
#     func edit(_ req: Request) async throws -> String { "" }
# }
```

```swift app/controllers/CommentsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct CommentsController: Controller {
#     func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.comments.path()) }
# }
```

## Write an email

The author of a post wants to know when someone comments on it. Make a mailer,
which is a struct with one method for each kind of email:

```bash
cumulus g mailer Comment new_comment
```

It writes these files:

- `app/mailers/CommentMailer.swift` is the mailer.
- `app/views/comment_mailer/new_comment.html` is the email as HTML.
- `app/views/comment_mailer/new_comment.text.txt` is the same email as plain
  text, for mail programs that do not show HTML.
- `app/views/layouts/mailer.html` is the layout around the HTML of every email.
- `Tests/AppTests/CommentMailerTests.swift` has a first test.

Write the mailer so that it takes what the email is about:

```swift app/mailers/CommentMailer.swift
import CumulusCore
import CumulusMail

struct CommentMailer: Sendable {
    var baseURL: BaseURL

    func newComment(_ comment: Comment, on post: Post, to address: String) -> Mail {
        let link = baseURL.absolute(Routes.posts.path(post.id))
        return Mail(
            to: EmailAddress(address, name: post.authorName),
            subject: "New comment on \(post.title)",
            html: CommentMailerNewComment(post: post, comment: comment, link: link),
            text: CommentMailerNewCommentText(post: post, comment: comment, link: link)
        )
    }
}
```

The method returns a `Mail` and does not send it. `CommentMailerNewComment` is
the HTML, and `CommentMailerNewCommentText` is the plain text. Both are
templates like those of your pages, and the email does not compile without both
of them.

> **Coming from Rails:** this is a class in `app/mailers`, and
> `mail(to:, subject:)` is the `Mail` that you return. There is no
> `ApplicationMailer`, no `default from:` and no `before_action`. The values
> that a view needs are its parameters and not instance variables.

### Write the HTML

This is `app/views/comment_mailer/new_comment.html`:

```html app/views/comment_mailer/new_comment.html
@template(post: Post, comment: Comment, link: String)
@layout(Layouts.Mailer())
<p>Hello { post.authorName },</p>
<p>{ comment.name } wrote a comment on "{ post.title }":</p>
<blockquote style="margin: 0; padding-left: 12px; border-left: 3px solid #d4d4d8;">{ comment.body }</blockquote>
<p><a href={ link } style="color: #1d4ed8;">Read it on the blog</a></p>
```

```html app/views/layouts/mailer.html
# @template(children: Slot)
# <!DOCTYPE html>
# <html>
#   <body>@children</body>
# </html>
```

Many mail programs ignore a style sheet, so the styles are on the elements
themselves. The generated layout is a table for the same reason. Change its
colors to those of your site.

> **Warning:** an email has no request. Do not use `context.assetPath`,
> `context.flash` or a value such as `Current.user` in one. For a picture, put
> the file in `public` and write its whole address, with `https://` and the name
> of your site.

### Write the plain text

Some people read their email as plain text, and an email without it is more
likely to be taken for spam. This is
`app/views/comment_mailer/new_comment.text.txt`:

```txt app/views/comment_mailer/new_comment.text.txt
@template(post: Post, comment: Comment, link: String)
Hello { post.authorName },

{ comment.name } wrote a comment on "{ post.title }":

{ comment.body }

Read it on the blog: { link }
```

It has no layout. [Non-HTML templates](non-html-templates.md) says more about
templates that write text.

### Link to your app

A link in an email needs the whole address, because a mail program does not know
which site it came from. `baseURL.absolute` puts the address of your site in
front of a path.

In development that address is `http://localhost:8080`. In production it comes
from `APP_URL`, and the app does not start without it:

```bash
APP_URL=https://blog.example.com
```

It never comes from the request. Someone who sends your app a request with a
false host name cannot change where the links in your emails go.

## Choose the sender

A new app has no sender, and sending an email throws an error that says so. Set
one in `app/config/configure.swift`:

```swift app/config/configure.swift
# import CumulusCore
# import CumulusData
# import CumulusMail
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
#     if app.environment == .development {
#         app.cumulus.mail.delivery = .file(directory: "tmp/mail")
#     }
    app.cumulus.mail.defaultFrom = EmailAddress("hello@blog.example.com", name: "The blog")
#     try app.cumulus.secrets.configure()
#     try app.cumulus.routes(Routes.self)
# }
```

Every email comes from this address. The line also starts the workers that send
email in the background.

## Send an email

`deliverLater` stores the email in MongoDB and returns. A worker inside your app
sends it as a [job](jobs.md), usually at once, and the visitor does not wait for
it:

```swift app/controllers/CommentsController.swift again
# import CumulusCore
# import CumulusData
# import CumulusMail
# import Vapor
#
# struct CommentsController: Controller {
#     struct Draft: Content {
#         var postID: ObjectID
#         var name: String
#         var body: String
#     }
#
    func create(_ req: Request) async throws -> FormOutcome {
        let draft = try req.form(Draft.self)
        let post = try await Post.find(\.id, draft.postID, on: req.db)
        var comment = Comment(id: ObjectID(), postID: post.id, name: draft.name, body: draft.body)
        try await comment.create(on: req.db)

        if let address = post.authorEmail {
            let mailer = CommentMailer(baseURL: req.application.cumulus.baseURL)
            try await mailer.newComment(comment, on: post, to: address).deliverLater(on: req.queue)
        }
        return .redirect(to: Routes.posts.path(post.id), notice: "Thank you for your comment.")
    }
# }
```

The email is written when you call `deliverLater`, and not when it is sent. If
the title of the post changes in between, the email has the old one.

There is also `deliverNow(on: req.mail)`, which sends the email before it
returns. If the mail service is slow or down, so is your page. Use it only when
the visitor has to know at once whether it worked.

> **Coming from Rails:** these are `deliver_later` and `deliver_now`. The first
> stores the finished email, where Action Mailer stores the arguments and
> renders the email in the job.

### Know what happens when sending fails

When the mail service is down, a worker tries again, five times in all over
about six minutes. When the service refuses the email, for example because the
address is not one, trying again cannot help, and the job fails at once. Both
write the error to the log, and the email stays in the collection `cumulus_jobs`
with its error.

> **Warning:** an email is sent at least once, and in rare cases twice. This
> happens when your app stops after the service took the email and before the
> job is marked as done.

> **Warning:** the whole email is in your database until it is sent, and longer
> if sending fails. If it has a link that signs someone in, let that link stop
> working after a short time.

### Send from a job

A [job](jobs.md) has a queue and a database but no request. This one tells the
author later about a comment:

```swift app/jobs/NewCommentJob.swift
import CumulusCore
import CumulusData
import CumulusMail
import CumulusQueue

struct NewCommentJob: Job {
    var commentID: ObjectID

    func perform(_ job: JobContext) async throws {
        guard let comment = try await Comment.where(\.id == commentID).first(on: job.db),
            let post = try await Post.where(\.id == comment.postID).first(on: job.db),
            let address = post.authorEmail
        else { return }
        let mailer = CommentMailer(baseURL: job.application.cumulus.baseURL)
        try await mailer.newComment(comment, on: post, to: address).deliverLater(on: job.queue)
    }
}
```

To send one email to many people, make one `Mail` for each of them. An email has
one recipient, so nobody sees the address of someone else.

## Read your emails in development

In development your app sends nothing. It writes each email to a file in
`tmp/mail`, with the time and the address in its name:

```text
tmp/mail/20261228T184502.311Z-ada@example.com.eml
```

Open the file with your mail program to see the email as its reader will. Or
open it with a text editor, to copy a link out of it. Git ignores the folder.

> **Coming from Rails:** this is `delivery_method :file`, with one file for each
> email. There are no mailer previews. Send the email once, and open the file.

## Send real emails

Cumulus sends email through [SendGrid](https://sendgrid.com). Make an account
there, verify the address that you send from, and make an API key.
`app/config/configure.swift` has the lines that use them. Remove the `//` in
front, and the `defaultFrom` line you wrote before:

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import CumulusMail
# import Vapor
#
# struct ConfigurationMissing: Error { var name: String }
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
#     if app.environment == .development {
#         app.cumulus.mail.delivery = .file(directory: "tmp/mail")
#     }
    app.cumulus.mail.defaultFrom = EmailAddress(Environment.get("MAIL_FROM") ?? "noreply@localhost")
    if app.environment == .production {
        guard let key = Environment.get("SENDGRID_API_KEY"), !key.isEmpty else {
            throw ConfigurationMissing(name: "SENDGRID_API_KEY")
        }
        app.cumulus.mail.delivery = .sendGrid(apiKey: key)
    }
#     try app.cumulus.secrets.configure()
#     try app.cumulus.routes(Routes.self)
# }
```

Then set `SENDGRID_API_KEY` and `MAIL_FROM` on your server. If you run the app
with its `compose.yaml`, that file has a line for each, which you uncomment.

- Without the key, production does not start, and the error names it.
- `MAIL_FROM` must be the address that you verified. SendGrid refuses email from
  another one.
- An app with a sender and no way to send does not start either, outside
  development and tests. If you have a server for trying things out, choose
  there what it does with email.

To check your key without sending anything, use
`.sendGrid(apiKey: key, sandbox: true)`. SendGrid then checks each email and
throws it away.

## Use another mail service

Cumulus has no other service built in, and it does not speak SMTP. To use one
that takes email over HTTP, write a type that conforms to `MailDelivery`:

```swift app/config/PostboxDelivery.swift
import CumulusMail
import Vapor

struct PostboxDelivery: MailDelivery {
    var apiKey: String

    struct Message: Content {
        var from: String
        var to: String
        var subject: String
        var html: String
        var text: String
    }

    func deliver(
        _ mail: Mail, from: EmailAddress, client: any Client, logger: Logger
    ) async throws(MailDeliveryError) {
        let message = Message(
            from: from.address, to: mail.to.address,
            subject: mail.subject, html: mail.html, text: mail.text)
        let response: ClientResponse
        do {
            response = try await client.post("https://api.postbox.example/send") { request in
                request.headers.bearerAuthorization = BearerAuthorization(token: apiKey)
                try request.content.encode(message)
            }
        } catch {
            throw .transport("\(error)")
        }
        switch response.status.code {
        case 200..<300: return
        case 429, 500...: throw .unavailable(status: Int(response.status.code))
        default: throw .rejected(status: Int(response.status.code), body: "")
        }
    }
}
```

Postbox is not a real service. Read in the manual of yours what it expects. The
error that you throw decides what happens next: `transport` and `unavailable`
are tried again, and `rejected` is not.

Then use it in `configure.swift`, in place of `.sendGrid`:

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import CumulusMail
# import Vapor
#
# struct ConfigurationMissing: Error { var name: String }
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
#     if app.environment == .development {
#         app.cumulus.mail.delivery = .file(directory: "tmp/mail")
#     }
#     app.cumulus.mail.defaultFrom = EmailAddress(Environment.get("MAIL_FROM") ?? "noreply@localhost")
#     if app.environment == .production {
#         guard let key = Environment.get("POSTBOX_API_KEY"), !key.isEmpty else {
#             throw ConfigurationMissing(name: "POSTBOX_API_KEY")
#         }
        app.cumulus.mail.delivery = PostboxDelivery(apiKey: key)
#     }
#     try app.cumulus.secrets.configure()
#     try app.cumulus.routes(Routes.self)
# }
```

## Let people unsubscribe

A newsletter needs a way out. Give the `Mail` an address that unsubscribes the
reader, and mail programs show their own button for it:

```swift app/mailers/NewsletterMailer.swift
# import CumulusCore
# import CumulusMail
#
# struct NewsletterMailer: Sendable {
#     var baseURL: BaseURL
#
    func issue(_ post: Post, to address: String, token: String) -> Mail {
        let leave = baseURL.absolute(Routes.subscription.editPath().query(["token": token]))
        return Mail(
            to: EmailAddress(address), subject: post.title,
            html: NewsletterMailerIssue(post: post, leave: leave),
            text: NewsletterMailerIssueText(post: post, leave: leave),
            listUnsubscribe: leave
        )
    }
# }
```

```html app/views/newsletter_mailer/issue.html
# @template(post: Post, leave: String)
# @layout(Layouts.Mailer())
# <h1>{ post.title }</h1>
# <p><a href={ leave }>Unsubscribe</a></p>
```

```txt app/views/newsletter_mailer/issue.text.txt
# @template(post: Post, leave: String)
# { post.title }
#
# Unsubscribe: { leave }
```

Put the same link in the email itself, because not every program has the button.

- `token` is a long random text that you store with the reader. Without it,
  anyone could unsubscribe anyone.
- The button of a mail program sends a `POST` to that address, without a cookie
  or a form token. Answer it with a `PostRoute` for the same path, as
  [Routing](routing.md#a-request-from-another-server) shows, and unsubscribe the
  reader there.
- A click on the link in the email is a `GET`. Show a page with a button for it,
  and do not unsubscribe at once, because some mail programs open every link to
  check it.

## Know what an email cannot have

- It has one recipient, and no copies (`cc` and `bcc`).
- It has no attached files. Link to a file instead, such as one that you keep
  with [Attachments](attachments.md).
- It has no other reply address: answers go to the sender.

SendGrid can also tell you what happened to an email, such as that it was
opened. `Mail` takes `tracking: [.opens, .clicks]` to ask for that, and
`metadata:` with values that SendGrid sends back to you.

## Test an email

Call the mailer to test what an email says. This test needs no database, and
goes in the file that the generator wrote,
`Tests/AppTests/CommentMailerTests.swift`:

```swift Tests/AppTests/CommentMailerTests.swift
# import CumulusCore
# import CumulusData
# import CumulusMail
# import Testing
#
# struct CommentMailerTests {
    @Test("the email has the comment and a link to the post")
    func newComment() throws {
        var post = Post()
        post.title = "Hello"
        var comment = Comment()
        comment.body = "Nice post!"
        let mailer = CommentMailer(baseURL: try BaseURL("https://blog.example.com"))

        let mail = mailer.newComment(comment, on: post, to: "ada@example.com")

        #expect(mail.subject == "New comment on Hello")
        #expect(mail.html.contains("Nice post!"))
        #expect(mail.text.contains("https://blog.example.com/posts/\(post.id.hexString)"))
    }
# }
```

The test that the generator wrote calls `newComment(to:)`, which you have
changed, so replace it.

To test that an action sends an email, record what the app sends. `recording`
comes from the module `CumulusTesting`:

```swift Tests/AppTests/CommentsTests.swift
# import CumulusCore
# import CumulusData
# import CumulusMail
# import CumulusQueue
# import CumulusTesting
# import Testing
# import Vapor
# import VaporTesting
#
# struct CommentsTests {
    @Test("the author gets an email about a comment")
    func emailsTheAuthor() async throws {
        try await withApp(configure: configure) { app in
            let outbox = app.cumulus.mail.recording()
            let db = try #require(app.cumulus.database.current)
            try await app.cumulus.queue.reset()
            var post = Post()
            post.title = "Hello"
            post.authorEmail = "ada@example.com"
            try await post.create(on: db)

            let page = Routes.posts.path(post.id).description
            var browser = TestBrowser()
            try await app.testing().test(.GET, page) { response in
                browser.absorb(response.headers, body: response.body)
            }
            let form = ["postID": post.id.hexString, "name": "Grace", "body": "Nice post!"]
            try await app.testing().test(
                .POST, Routes.comments.path().description, headers: browser.headers,
                beforeRequest: { request in
                    try request.content.encode(form, as: .urlEncodedForm)
                })
            try await app.cumulus.queue.performEnqueued()

            let sent = try #require(outbox.last(to: "ada@example.com"))
            #expect(sent.mail.subject == "New comment on Hello")
            #expect(sent.linkPaths == [page])
        }
    }
# }
```

- `TestBrowser` keeps the cookies and the form token of the page it loaded, and
  sends them with the form, as a browser does.
- `deliverLater` only stores the email, and workers do not run in tests.
  `performEnqueued` does their work.
- `last(to:)` gives the newest email to that address, and `all` gives every one.
- `linkPaths` has the links in the HTML that go to your own site. Request
  one to follow it as the reader would.

> **Note:** tests in different suites run at the same time and share one
> database, and so one queue. Put the tests that use `performEnqueued` in one
> suite, marked with `@Suite(.serialized)`.

> **Coming from Rails:** `outbox` is `ActionMailer::Base.deliveries`, but each
> test has its own.

## What's next

- [Non-HTML templates](non-html-templates.md) explains the plain text part, and
  shows how to write feeds and other formats.
- [Jobs](jobs.md) explains what happens when sending fails, and how to send an
  email on a schedule.
- [Forms](forms.md) has the form that a reader fills in to comment.
