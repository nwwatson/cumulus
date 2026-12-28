# Attachments

This guide shows how to let people upload files: pictures for your pages, in the
sizes you need, and private files that only some people may open.

After reading this guide, you will know:

- how to add a picture to a model and to its form
- how to show that picture in several sizes
- how to replace and delete a picture without leaving files behind
- how to keep a file private
- what your server needs, and how to test an upload

## Before you start

Read [Forms](forms.md) first, or know how a form becomes a `Draft`. The examples
give the posts of a blog a picture.

An attachment is a file that belongs to a document. The file itself is on the
disk of your server, and the document in MongoDB holds its name, type and size.

> **Coming from Rails:** this is Active Storage with `has_one_attached`. The
> link to the file is a field of the document, and there are no tables for blobs
> and attachments. Files go to the disk of the server only: there is no service
> for S3 or other storage in the cloud.

## Set up storage

Say where the files go, in `app/config/configure.swift`:

```swift app/config/configure.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
#     app.cumulus.models = [Post.self]
#     try app.cumulus.secrets.configure()
    try app.cumulus.attachments.configure(
        root: app.directory.workingDirectory + "storage/", variants: ImageVariant.self)
#     app.middleware.use(
#         FileMiddleware(publicDirectory: app.directory.workingDirectory + "public/", cachePolicy: .noCache))
#     try app.cumulus.routes(Routes.self)
# }
```

Put it before the line with `FileMiddleware`. Git ignores the folder `storage`.

`ImageVariant` lists the sizes that your pages use. Put it in
`app/models/ImageVariant.swift`:

```swift app/models/ImageVariant.swift
import CumulusCore

enum ImageVariant: AttachmentVariant {
    case card, column, wide

    var transform: ImageTransform {
        switch self {
        case .card: .fill(width: 400, height: 225, format: .webp(quality: 80))
        case .column: .limit(width: 768, format: .webp(quality: 80))
        case .wide: .limit(width: 1536, format: .webp(quality: 80))
        }
    }
}
```

- `limit` makes a picture smaller until it has at most this width. It keeps the
  shape, and never makes a picture larger.
- `fill` makes a picture of exactly this size, and cuts off what does not fit.
- `format` is the kind of file. WebP files are small, and every current browser
  shows them. `.original` keeps the format of the upload.

The sizes are made by [libvips](https://www.libvips.org), a program for
pictures. Install it on your Mac:

```bash
brew install vips
```

On Ubuntu:

```bash
sudo apt-get install libvips-tools
```

Without it, your app still works in development and shows each picture in its
original size. The log says so.

## Add a picture to a model

The field has the type `Attachment?`:

```swift app/models/Post.swift
import CumulusCore
import CumulusData

@Model("posts")
struct Post {
    var id: ObjectID
    var title: String
    var image: Attachment?

    static var readonlyFields: [PartialKeyPath<Post>] { [\.image] }
    static var validations: [ValidationRule<Post>] { [.presence(\.title)] }
}
#
# extension Post {
#     init() { self.init(id: ObjectID(), title: "") }
# }
```

An attachment must be in `readonlyFields`, and the app does not start if it is
not. This keeps `save` from writing the field. Say that one person changes the
title while another one changes the picture. Without the rule, the first save
could bring back a picture whose file is already deleted.

## Add the file to the form

A form that sends a file needs `enctype="multipart/form-data"`:

```html app/views/posts/edit.html
@template(post: Post, errors: [String])
<h1>Edit post</h1>
<form id="post_form" action={ Routes.posts.path(post.id) } method="post" enctype="multipart/form-data">
  { context.csrfTokenField }
  <input type="hidden" name="_method" value="patch">
  <FormErrors messages={ errors } />
  <label for="title">Title</label>
  <input id="title" type="text" name="title" value={ post.title }>
  <label for="image">Picture</label>
  <input id="image" type="file" name="image" accept="image/jpeg,image/png,image/gif,image/webp">
  <button>Save</button>
</form>
```

```html app/views/components/form_errors.html
# @template(messages: [String])
# @for message in messages { <li>{ message }</li> }
```

`accept` makes the browser offer only pictures. It is a help for the visitor and
not a check.

In the `Draft`, the file is an `UploadedFile?`. It is `nil` when the visitor did
not choose one:

```swift app/models/Post+Draft.swift
import CumulusCore

extension Post {
    struct Draft: Decodable, Sendable {
        var title: String
        var image: UploadedFile?
    }
}
```

Then allow uploads on the route, in `app/config/routes.swift`, and say how large
they may be:

```swift app/config/routes.swift
# import CumulusCore
# import CumulusData
#
# enum Routes: RouteDefinition {
    static let posts = Resources(
        index: PostsController.index,
        show: PostsController.show,
        edit: PostsController.edit,
        update: PostsController.update,
        destroy: PostsController.destroy
    ).acceptingUploads(upTo: "10mb")
#     static let contracts = Resources(create: ContractsController.create, show: ContractsController.show)
#         .acceptingUploads(upTo: "10mb")

    static var body: some RouteContent {
        Group(before: StartFormToken()) {
            posts
#             contracts
        }
    }
# }
```

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> String { "" }
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
#     func edit(_ req: Request, id: ObjectID) async throws -> String { "" }
#     func update(_ req: Request, id: ObjectID) async throws -> FormOutcome { .redirect(to: Routes.posts.path()) }
#     func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome { .redirect(to: Routes.posts.path()) }
# }
```

```swift app/controllers/ContractsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct ContractsController: Controller {
#     func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.contracts.path()) }
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
# }
```

A request larger than 10 MB is refused with status 413, before your action runs.
Without `acceptingUploads`, a route refuses every form that sends a file, with
status 415 or 422. `StartFormToken` gives the form its token, as for [every
other form](forms.md#protect-the-form).

> **Note:** the server reads the whole upload before it runs a filter. So a
> visitor who is not signed in can make it write as much as the limit. Choose a
> limit that fits your files.

## Save the picture

`attach` stores the file, saves the post, and deletes the picture that the new
one replaces:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> String { "" }
#
#     func show(_ req: Request, id: ObjectID) async throws -> Rendered<PostsShow> {
#         render(PostsShow(post: try await Post.find(\.id, id, on: req.db)))
#     }
#
#     func edit(_ req: Request, id: ObjectID) async throws -> Rendered<PostsEdit> {
#         render(PostsEdit(post: try await Post.find(\.id, id, on: req.db), errors: []))
#     }
#
    func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
        var post = try await Post.find(\.id, id, on: req.db)
        let draft = try req.form(Post.Draft.self)
        post.title = draft.title
        do {
            try await req.attachments.attach(draft.image, to: \.image, of: &post, on: req.db) { post in
                try await post.save(on: req.db)
            }
        } catch let failed as ValidationFailed<Post> {
            return .invalid(render(PostsEdit(post: post, errors: failed.errors.fullMessages)))
        }
        return .redirect(to: Routes.posts.path(post.id), notice: "The post is saved.")
    }
#
#     func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(id))
#     }
# }
```

```html app/views/posts/show.html
# @template(post: Post)
# <h1>{ post.title }</h1>
```

- When no file was sent, `attach` runs only the `save`, and the post keeps the
  picture it has.
- When the post is not valid, the new file is deleted and the old picture stays.
- For a new post, call `create` in place of `save`.

The visitor has to choose the file again when the form comes back with an error.
A browser never fills in a file by itself.

> **Coming from Rails:** `post.update(params)` stores the file for you there.
> Here `attach` is a call of its own, because a model does not know about the
> request or the disk.

### Know which files are accepted

`attach` takes JPEG, PNG, GIF and WebP pictures with at most 40 million pixels.
It looks at what is in the file, and not at its name or at what the browser says
it is. Anything else is an error on the field, such as "Image must be a JPEG,
PNG, GIF or WebP image".

That leaves out SVG, because an SVG can hold a script, which would then run on
your site. It also leaves out HEIC, the format of the iPhone's camera. With the
`accept` above, an iPhone usually sends a JPEG instead.

## Show the picture

`url` gives the address of a picture in one of your sizes:

```html app/views/posts/show.html again
@template(post: Post)
<h1>{ post.title }</h1>
@if let image = post.image {
  <img src={ image.url(ImageVariant.column) } srcset={ image.srcset([ImageVariant.column, .wide]) }
       sizes="(max-width: 768px) 100vw, 768px" alt="">
}
```

- `srcset` lists several sizes, and the browser loads the one that fits the
  screen. `sizes` tells it how wide the picture is on the page.
- `alt` is what a visitor hears who cannot see the picture. If the picture
  matters, give the post a field for this text and let the writer fill it in.
- `image.url` without a size is the original file.

Each size is made when a browser first asks for it, and then kept. The first
visitor waits a moment longer.

The smaller pictures do not have the hidden data that a camera writes, such as
the place where a photo was taken. The original keeps it, so show one of your
sizes and not the original.

> **Warning:** anyone who has the address of a picture can open it, signed in or
> not. The address has a long random part, so nobody can guess it, but it can be
> passed on. For a file that must stay secret, see [Keep a file
> private](#keep-a-file-private).

> **Coming from Rails:** `image.url(ImageVariant.card)` is
> `image.variant(resize_to_fill: [400, 225])`. The sizes are a list in one
> place, so a wrong name does not compile. A size that is not in the list does
> not exist, so nobody can ask your server for thousands of them.

## Delete a picture

To remove the picture and keep the post, use `purge` with the field:

```swift app/controllers/PostImagesController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostImagesController: Controller {
    func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
        var post = try await Post.find(\.id, id, on: req.db)
        try await req.attachments.purge(\.image, of: &post, on: req.db)
        return .redirect(to: Routes.posts.editPath(post.id), notice: "The picture is deleted.")
    }
# }
```

This empties the field and deletes the file with all its sizes.

Deleting a post does not delete its file. Do that yourself, after the post is
gone:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> String { "" }
#
#     func show(_ req: Request, id: ObjectID) async throws -> Rendered<PostsShow> {
#         render(PostsShow(post: try await Post.find(\.id, id, on: req.db)))
#     }
#
#     func edit(_ req: Request, id: ObjectID) async throws -> Rendered<PostsEdit> {
#         render(PostsEdit(post: try await Post.find(\.id, id, on: req.db), errors: []))
#     }
#
#     func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         .redirect(to: Routes.posts.path(id))
#     }
#
    func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
        let post = try await Post.find(\.id, id, on: req.db)
        if try await post.delete(on: req.db) {
            await req.attachments.purge(post.image)
        }
        return .redirect(to: Routes.posts.path(), notice: "The post is deleted.")
    }
# }
```

In this order, a problem halfway leaves a file that nobody uses. The other way
round, it could leave a post with a broken picture.

> **Coming from Rails:** there is no `dependent: :purge_later`. Nothing deletes
> a file when a document is deleted.

## Keep a file private

A contract or an export of your data must not have an address that anyone can
open. Store such a file with `storePrivate`. It takes any type of file:

```swift app/models/Contract.swift
import CumulusCore
import CumulusData

@Model("contracts")
struct Contract {
    var id: ObjectID
    var title: String
    var file: PrivateAttachment
}
```

```swift app/controllers/ContractsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct ContractsController: Controller {
#     struct Draft: Decodable, Sendable {
#         var title: String
#         var file: UploadedFile
#     }
#
    func create(_ req: Request) async throws -> FormOutcome {
        let draft = try req.form(Draft.self)
        let file = try await req.attachments.storePrivate(draft.file)
        var contract = Contract(id: ObjectID(), title: draft.title, file: file)
        do {
            try await contract.create(on: req.db)
        } catch {
            await req.attachments.purge(file)
            throw error
        }
        return .redirect(to: Routes.contracts.path(contract.id), notice: "The contract is stored.")
    }

    func show(_ req: Request, id: ObjectID) async throws -> Response {
        let contract = try await Contract.find(\.id, id, on: req.db)
        return try await req.attachments.download(contract.file)
    }
# }
```

The only way to such a file is an action of yours, `show` in this example. Put a
filter on its route, so that only the right people get there. [Sessions and
sign-in](sessions-and-sign-in.md#protect-a-page) shows how.

- `download` makes the browser save the file.
- `serve` lets the browser show it on the page. That works for PDF files and for
  the usual kinds of sound and video. Any other file is saved, so an uploaded
  HTML page never runs on your site. `contract.file.inlineType` tells you which
  of the two will happen.

> **Warning:** the filter is the only protection. If the route has none,
> everyone who knows the id of the contract can read it.

A [job](jobs.md) can store a file that your app has made itself, such as an
export:

```swift app/jobs/ExportPostsJob.swift
# import CumulusCore
# import CumulusData
# import CumulusQueue
# import Foundation
# import Vapor
#
# struct ExportPostsJob: Job {
#     func perform(_ job: JobContext) async throws {
        let titles = try await Post.all(on: job.db).map(\.title).joined(separator: "\n")
        let file = try await job.application.cumulus.attachments.storePrivate(
            Data(titles.utf8), filename: "posts.txt", contentType: .plainText)
#         job.logger.info("stored \(file.filename)")
#     }
# }
```

## Prepare your server

In production, an app that stores files needs three things. It does not start
without them, and the error says which one is missing:

- **A folder that it can write to.** The `compose.yaml` of your app keeps
  `storage` on a volume, so the files are still there after a deploy. If you run
  the app in another way, mount a volume at `/app/storage`. Without one, each
  deploy deletes every upload.
- **libvips**, if you have a list of sizes. Remove the `#` in front of the line
  with `libvips-tools` in your `Dockerfile`.
- **`SECRET_KEY_BASE`**, because a form needs it. [Sessions and
  sign-in](sessions-and-sign-in.md#set-the-secret-key) explains it.

Back up `storage` together with the database. One is of no use without the
other.

> **Warning:** the files are on one server. If you run the app on several, give
> them one shared folder, or a picture that one of them stored is missing on the
> others.

## Test an upload

`configureTemporaryRoot` gives a test a folder of its own, which is deleted at
the end. `multipart` makes the request that a browser sends for a form with a
file. Both come from the module `CumulusTesting`:

```swift Tests/AppTests/PostImageTests.swift
# import CumulusCore
# import CumulusData
# import CumulusTesting
# import Foundation
# import Testing
# import Vapor
# import VaporTesting
#
# struct PostImageTests {
    @Test("a post gets a picture")
    func attachesAPicture() async throws {
        try await withApp(configure: configure) { app in
            try app.cumulus.attachments.configureTemporaryRoot(variants: ImageVariant.self)
            let db = try #require(app.cumulus.database.current)
            var post = Post()
            post.title = "Hello"
            try await post.create(on: db)

            var browser = TestBrowser()
            let editPage = Routes.posts.editPath(post.id).description
            try await app.testing().test(.GET, editPage) { response in
                browser.absorb(response.headers, body: response.body)
            }
            let form = browser.multipart(
                fields: ["_method": "patch", "title": "Hello"],
                files: ["image": .init(filename: "dot.gif", contentType: "image/gif", bytes: dot)])
            let page = Routes.posts.path(post.id).description
            try await app.testing().test(.POST, page, headers: form.headers, body: form.body) { response in
                #expect(response.status == .seeOther)
            }

            let stored = try await Post.find(\.id, post.id, on: db)
            #expect(stored.image?.filename == "dot.gif")
        }
    }

    /// A picture of one pixel.
    let dot = Array(Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")!)
# }
```

`TestBrowser` first loads the form, because it needs the form token that is on
the page. The test sends a real picture: a file that only has the name of one is
refused, as it would be from a visitor.

> **Note:** Swift Testing has a type called `Attachment` too. If a test names
> the type, write `CumulusCore.Attachment`.

## What's next

- [Forms](forms.md) has the other kinds of fields, and shows how to test that a
  form keeps every one.
- [Sessions and sign-in](sessions-and-sign-in.md) shows how to decide who may
  upload a file, and who may open a private one.
- [Writes](writes.md) explains `readonlyFields`, and what happens when two
  people save at the same time.
