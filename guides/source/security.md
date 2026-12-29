# Security

This guide shows what Cumulus does to protect your app, and what it leaves to
you.

After reading this guide, you will know:

- which attacks Cumulus stops without any work from you
- how to handle text, addresses and ids that come from a visitor
- how to keep keys and other secrets out of the wrong hands
- how to make a link that nobody can forge
- which protections you have to add yourself

## Before you start

You need a Cumulus app. [Getting Started](getting-started.md) builds one.
[Routing](routing.md) and [Controllers](controllers.md) explain the routes and
actions used here. The examples use a blog with posts and subscribers:

```swift app/models/Post.swift
# import CumulusData
# import Foundation
#
@Model("posts")
struct Post: Equatable {
    var id: ObjectID
    var authorID: ObjectID
    var title: String
    var website: String?
    var createdAt: Date
    var updatedAt: Date
}
```

```swift app/models/Subscriber.swift
# import CumulusData
# import Foundation
#
@Model("subscribers")
struct Subscriber: Equatable {
    var id: ObjectID
    var email: String
    var createdAt: Date
}
```

```swift app/config/routes.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PagesController: Controller {
#     func home(_ req: Request) async throws -> String { "" }
# }
#
# enum Routes: RouteDefinition {
#     static let root = Root(PagesController.home)
#     static let subscriptions = Resource(
#         "subscription", new: SubscriptionsController.new, create: SubscriptionsController.create)
#
#     static var body: some RouteContent {
#         Group(before: StartFormToken()) {
#             root
#             subscriptions
#         }
#     }
# }
```

```swift app/controllers/SubscriptionsController.swift
# import CumulusCore
# import Vapor
#
# struct SubscriptionsController: Controller {
#     func new(_ req: Request) async throws -> String { "" }
#     func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.root.path()) }
# }
```

## Know what Cumulus does

These work in every app, and most of them cannot be turned off by accident:

- **Text on a page is escaped.** If a visitor types `<script>`, the page shows
  those characters and runs nothing.
- **Forms carry a token.** Another site cannot send a form in your visitor's
  name. [Sessions and
  sign-in](sessions-and-sign-in.md#protect-your-forms) explains how.
- **Cookies are signed.** A visitor who changes one loses it. JavaScript cannot
  read them, and in production browsers send them only over HTTPS.
- **Queries take values, not commands.** In `Post.where(\.title == title)`, the
  title is always text to compare with, whatever it contains.
- **A form sets only the fields you list** in its `Draft`. [Forms](forms.md#read-the-form)
  shows one.
- **Error pages say nothing about the cause.** Only development shows it.

> **Coming from Rails:** the list is close to what Rails does. The largest
> differences are the headers in [Add security headers](#add-security-headers),
> which Rails sends and Cumulus does not.

## Show what visitors typed

Write `{ post.title }`, and the text is safe. Three cases need more:

**HTML that you want to keep.** Clean it with `HTMLSanitizer`, as [Rich
text](rich-text.md) shows. Never pass a visitor's text to
`SafeHTML(trusted:)`, which checks nothing.

**A value for a script.** Inside `<script>`, escaping does not help, so the
template does not compile:

```html app/views/components/player.html fails: An interpolation cannot sit inside <script>
@template(post: Post)
<script>const title = "{ post.title }"</script>
```

Put the value in an attribute, and let a script in `app/javascript` read it from
there:

```html app/views/components/player.html
@template(post: Post)
<div data-title={ post.title }></div>
```

**An address.** An address that starts with `javascript:` runs code when someone
clicks it. Check it before you save it. This rule allows only web addresses:

```swift app/models/Post+Validations.swift
# import CumulusData
import Foundation

extension Post {
    static var validations: [ValidationRule<Post>] {
        [
            .custom { post, errors, _ in
                guard let website = post.website else { return }
                let scheme = URL(string: website)?.scheme?.lowercased()
                if scheme != "https", scheme != "http" {
                    errors.add(\.website, "must start with https:// or http://")
                }
            }
        ]
    }
}
```

## Decide who may do what

Cumulus does not know who may see a post. Two questions need an answer in every
route:

1. **Must the visitor be signed in?** Put the route behind
   `RequireAuthentication`. [Sessions and
   sign-in](sessions-and-sign-in.md#protect-a-page) shows how.
2. **Is this document theirs?** Anyone can change the id in an address. Look up
   the document with its id and its owner together:

```swift app/controllers/examples.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func ownPost(_ req: Request, id: ObjectID, writerID: ObjectID) async throws -> Post {
    guard
        let post = try await Post.where(\.id == id, \.authorID == writerID).first(on: req.db)
    else { throw Abort(.notFound) }
#     return post
# }
```

Leaving out a link or a button protects nothing. The address behind it still
works for anyone who types it.

> **Note:** an id is not a secret. A MongoDB id contains the time it was made,
> and the ids after it can be guessed. Where the address itself must be the
> secret, store a random token in the document and look it up by that.
> `SecureToken.urlSafe(bytes: 32)` makes one.

An uploaded picture has an address that anyone can open. For a file that only
some people may see, [Attachments](attachments.md#keep-a-file-private) shows
another way.

## Send visitors only where you mean to

Many apps remember where a visitor came from, in an address such as
`/session/new?next=/posts`. If your app redirects to that value without a check,
someone can send around a link to your site that ends at theirs.

- To go back to the page before, use `req.back(or: Routes.root.path())`. It
  returns only an address of your own site.
- Give `.redirect(toExternal:)` an address from your own code or from a service
  you trust, and never one from the request.

## Keep secrets out of your code

Passwords for services and secret keys belong in environment variables. In
development, they can be in the file `.env`, which a new app keeps out of Git.
[Configuring](configuring.md#set-the-environment-variables) explains both. Read
one with `Environment.get`:

```swift app/config/payment_settings.swift
# import Vapor
#
# func paymentSecret() -> String? {
    Environment.get("PAYMENT_WEBHOOK_SECRET")
# }
```

If a secret was in a commit once, it stays in the history after you delete it.
Get a new one from the service, and stop the old one.

Be as careful with the log. Never write a password, a token or a whole form to
it.

### Store a secret in the database

Some secrets belong to one document, for example a key that your app makes for
each customer. Give the field the type `EncryptedString`:

```swift app/models/Webhook.swift
import CumulusData
import Foundation

@Model("webhooks")
struct Webhook {
    var id: ObjectID
    var url: String
    var signingSecret: EncryptedString
}
```

Turn encryption on in `configure`, next to the line for the cookies:

```swift app/config/configure.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
    try app.cumulus.secrets.configure()
    try app.cumulus.secrets.configureEncryption()
#     try app.cumulus.routes(Routes.self)
# }
```

Make the id first, because the secret is tied to it:

```swift app/controllers/webhook_examples.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func makeWebhook(_ req: Request) async throws {
    let secrets = req.application.cumulus.secrets
    let id = ObjectID()
    let secret = SecureToken.urlSafe(bytes: 32)
    var webhook = Webhook(
        id: id,
        url: "https://example.com/hooks",
        signingSecret: try EncryptedString(secret, for: \Webhook.signingSecret, of: id, with: secrets))
    try await webhook.create(on: req.db)
# }
```

Read it only where you need it:

```swift app/controllers/webhook_examples.swift
#
# func readSecret(_ webhook: Webhook, _ req: Request) throws -> String {
    let secret = try webhook.decrypt(\.signingSecret, with: req.application.cumulus.secrets)
#     return secret
# }
```

Outside development and tests, the key comes from the variable
`ENCRYPTION_KEY`, and the app does not start without it. Make it with
`openssl rand -hex 64`. It must not be the same as `SECRET_KEY_BASE`.

> **Warning:** keep a copy of `ENCRYPTION_KEY` in a safe place that is not the
> database. If you lose or change it, nothing encrypted with it can be read
> again. Cumulus cannot replace an old key with a new one.

You cannot search for an encrypted value. A password is a different case: store
a digest of it, which nobody can turn back into the password. That is what
`cumulus g auth` does.

> **Coming from Rails:** there is no `credentials.yml.enc`. `EncryptedString` is
> `encrypts`, except that you decrypt by hand, and there is no deterministic
> mode.

## Make a link that cannot be forged

An email often has a link that does something without sign-in, such as ending a
subscription. With `/unsubscribe?id=…`, anyone could end the subscription of
someone else. Sign what the link says:

```swift app/models/UnsubscribeLink.swift
import CumulusCore
import CumulusData

struct UnsubscribeLink: SignedMessage {
    static let purpose = "unsubscribe"
    static let lifetime: Duration = .seconds(30 * 24 * 60 * 60)

    let subscriberID: ObjectID
}
```

`sign` makes a token to put in the address:

```swift app/controllers/unsubscribe_examples.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func token(for subscriber: Subscriber, _ req: Request) throws -> String {
    let link = UnsubscribeLink(subscriberID: subscriber.id)
    let token = try link.sign(with: req.application.cumulus.secrets)
#     return token
# }
```

`verify` gives the message back, or `nil` when the token is too old, was changed
or was made for another purpose:

```swift app/controllers/unsubscribe_examples.swift
#
# func subscriberID(from token: String, _ req: Request) throws -> ObjectID {
    guard
        let link = req.application.cumulus.secrets.verify(token, as: UnsubscribeLink.self)
    else { throw Abort(.notFound) }
#     return link.subscriberID
# }
```

> **Warning:** a signed token is not secret. Whoever has the link can read what
> is in it and can use it more than once until it is too old. You cannot take
> one back.

> **Note:** mail programs open links to check them. Let the link show a page
> with a button, and do the work in the form that the button sends.

## Check requests from other services

A payment service tells your app about a payment with a request. Anyone can send
such a request, so the service signs it. Cumulus checks the signatures of Stripe
and SendGrid:

```swift app/controllers/PaymentWebhookController.swift
import CumulusCore
import Foundation
import Vapor

struct PaymentWebhookController: Controller {
    struct Event: Decodable {
        var id: String
        var type: String
    }

    func create(_ req: Request) async throws -> HTTPStatus {
        let signature = WebhookSignature.stripe(secret: Environment.get("PAYMENT_WEBHOOK_SECRET"))
        let body = try req.verifiedWebhookBody(signature)
        let event = try JSONDecoder().decode(Event.self, from: body)
        req.logger.info("payment event \(event.type)")
        return .ok
    }
}
```

Decode the `body` that comes back, and not `req.content`. A request with a wrong
signature is refused, and so is every request while there is no secret.
[Routing](routing.md#a-request-from-another-server) shows the route for it,
which has no form token.

A service may send the same event twice, and someone who copied a request can
send it again for five minutes. So remember the ids of the events you have
handled.

## Limit how often something can be done

Sign-in, a form that sends an email and an expensive search can all be used too
much. `RateLimit` counts the requests from each address on the network:

```swift app/config/limited_routes.swift
# import CumulusCore
# import CumulusData
#
# enum LimitedRoutes: RouteDefinition {
#     static var body: some RouteContent {
        Group(before: RateLimit(10, per: .seconds(3600), name: "subscribe")) {
            Routes.subscriptions
        }
#     }
# }
```

After ten requests in an hour, the next one gets status 429. The counts are in
the database, so run `cumulus db prepare` for their index.

It slows down one visitor who tries many times. It does not stop an attack from
thousands of addresses. For that, you need a service in front of your app.

> **Warning:** behind a proxy, all visitors seem to have the proxy's address and
> share one count. Set `app.cumulus.trustedProxies` to the address of the proxy.
> Name only the proxy itself, because whoever you trust here can claim any
> address. [Deploying](deploying.md#prepare-the-app) shows how.

## Add security headers

A browser protects your visitors better when the app asks for it, with a few
headers in each response. Cumulus does not send them. Add them with a piece of
Vapor middleware, which is code that runs around every request:

```swift app/config/SecurityHeaders.swift
import CumulusCore
import Vapor

struct SecurityHeaders: AsyncMiddleware {
    let usesHTTPS: Bool

    func respond(to req: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let response = try await next.respond(to: req)
        response.headers.replaceOrAdd(name: .xContentTypeOptions, value: "nosniff")
        response.headers.replaceOrAdd(name: .xFrameOptions, value: "SAMEORIGIN")
        response.headers.replaceOrAdd(name: "Referrer-Policy", value: "strict-origin-when-cross-origin")
        if usesHTTPS {
            response.headers.replaceOrAdd(name: .strictTransportSecurity, value: "max-age=86400")
        }
        return response
    }
}
```

Use it in `configure`, after the line with `errorPages`. `at: .beginning` puts it
around everything else, so error pages get the headers too:

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
#     app.cumulus.errorPages(in: app.directory.workingDirectory + "public/")
#     try app.cumulus.secrets.configure()
#     try app.cumulus.secrets.configureEncryption()
    let usesHTTPS = Environment.get("APP_URL")?.hasPrefix("https://") ?? false
    app.middleware.use(SecurityHeaders(usesHTTPS: usesHTTPS), at: .beginning)
#     try app.cumulus.routes(Routes.self)
# }
```

- `X-Content-Type-Options` stops the browser from treating a file as something
  other than what the app says it is.
- `X-Frame-Options` stops another site from showing your pages inside its own
  and catching the clicks.
- `Referrer-Policy` sends other sites only the name of your site, and not the
  whole address of the page that a visitor came from.
- `Strict-Transport-Security` tells the browser to use only HTTPS for your site,
  here for one day after each visit. It does not include subdomains.

> **Warning:** a browser remembers `Strict-Transport-Security` until its time is
> over. If HTTPS stops working, visitors who have been to your site cannot open
> it. Start with one day, and choose a longer time when you are sure. To turn it
> off, send `max-age=0` while HTTPS still works. Each browser forgets it on its
> next visit.

There is one more, `Content-Security-Policy`, which says what scripts a page may
run. The layout of a Cumulus app has two small scripts in the page itself, from
`context.importmapTags`. A strict policy blocks them, and Cumulus has no way yet
to mark them as allowed. So this guide does not add one.

## Keep your packages up to date

Your app contains the code of Cumulus, Vapor, MongoKitten and the packages they
use. `Package.resolved` lists the version of each. To move to the newest ones
that `Package.swift` allows, run:

```bash
swift package update
```

Then run your tests, and commit the changed `Package.resolved`. Nothing in
Cumulus tells you that a package has a security problem. GitHub can, if your
code is there: turn on Dependabot alerts in the settings of the repository.

## Before you open your app to everyone

- Make the first user as soon as the site runs. Until then,
  [anyone can](sessions-and-sign-in.md#add-sign-in).
- Check that sign-in is limited, as [Sessions and
  sign-in](sessions-and-sign-in.md#slow-down-guessing) shows. The code that
  `cumulus g auth` writes does it for you.
- Open every private page in a browser that is not signed in.
- Make sure that nobody but your app can reach the database.

## What's next

- [Sessions and sign-in](sessions-and-sign-in.md) adds users and protects pages.
- [Rich text](rich-text.md) shows what the cleaning of HTML keeps and removes.
- [Validations and callbacks](validations-and-callbacks.md) shows more ways to
  check what a visitor sends.
