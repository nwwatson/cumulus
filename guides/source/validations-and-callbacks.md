# Validations and callbacks

This guide shows how to keep bad data out of your database, and how to fill in
fields each time a document is saved.

After reading this guide, you will know:

- how to declare the rules a document must follow
- how to show a visitor what is wrong
- how to write a rule of your own
- how to change a document just before it is saved
- which ways of writing skip all of this

## Before you start

Read [Models basics](models-basics.md) first, or know how to declare a model.
The examples use this `Post`, from the blog that [Getting
Started](getting-started.md) builds, with a few more fields. The `slug` is the
part of a post's address that names it, such as `my-first-post`:

```swift app/models/Post.swift
import CumulusData
import Foundation

@Model("posts")
struct Post: Equatable {
    enum Status: String, Codable, Sendable {
        case draft, published
    }

    var id: ObjectID
    var title: String
    var slug: String
    var subtitle: String?
    var body: String
    var status: Status = .draft
    var publishedAt: Date?
    var authorID: ObjectID?
    var tagIDs: [ObjectID] = []
    var readingMinutes = 0
    var previewToken = ""
    var createdAt: Date
    var updatedAt: Date
}
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), title: "", slug: "", body: "", createdAt: now, updatedAt: now)
#     }
# }
```

```swift app/models/User.swift
# import CumulusData
#
# @Model("users")
# struct User {
#     var id: ObjectID
#     var displayName: String
# }
```

## Refuse a post without a title

A rule that a document must follow is called a validation. List the rules in
`validations`, inside the struct:

```swift app/models/Post.swift again
# import CumulusData
# import Foundation
#
@Model("posts")
struct Post: Equatable {
#     enum Status: String, Codable, Sendable {
#         case draft, published
#     }
#
    // …
    static var validations: [ValidationRule<Post>] {
        [.presence(\.title), .length(\.title, max: 100)]
    }
#
#     var id: ObjectID
#     var title: String
#     var slug: String
#     var subtitle: String?
#     var body: String
#     var status: Status = .draft
#     var publishedAt: Date?
#     var authorID: ObjectID?
#     var tagIDs: [ObjectID] = []
#     var readingMinutes = 0
#     var previewToken = ""
#     var createdAt: Date
#     var updatedAt: Date
}
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), title: "", slug: "", body: "", createdAt: now, updatedAt: now)
#     }
# }
```

Now `create` and `save` check the post before they write it. If a rule fails,
they throw `ValidationFailed` and the database does not change.

`\.title` is a key path, Swift's way to name a property without reading it. The
compiler checks it, so a rule for a field that does not exist does not compile:

```swift app/models/Post+Rules.swift fails: value of type 'Post' has no member 'titel'
# import CumulusData
#
# extension Post {
#     static var rules: [ValidationRule<Post>] {
        [.presence(\.titel)]
#     }
# }
```

> **Warning:** use only stored fields in a rule. A computed property, or a field
> inside an optional embedded value, compiles, but then every `create` and
> `save` of a post throws an error and writes nothing.

> **Coming from Rails:** this is `validates :title, presence: true, length: {
> maximum: 100 }`. Each rule is a value in an array, so a field with two rules
> is listed twice.

## Show what is wrong

`ValidationFailed` holds a message for every rule that failed. Catch it in the
action that receives the form, and show the form again:

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> String { "" }
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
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
# }
```

```swift app/config/routes.swift
# import CumulusCore
#
# enum Routes: RouteDefinition {
#     static let posts = Resources(
#         index: PostsController.index, create: PostsController.create, show: PostsController.show)
#
#     static var body: some RouteContent { posts }
# }
```

```swift app/models/Post+Draft.swift
# extension Post {
#     struct Draft: Decodable, Sendable {
#         var title: String
#         var slug: String
#         var body: String
#     }
#
#     mutating func apply(_ draft: Draft) {
#         title = draft.title
#         slug = draft.slug
#         body = draft.body
#     }
# }
```

```html app/views/posts/new.html
@template(post: Post, errors: [String])
<form action={ Routes.posts.path() } method="post">
  { context.csrfTokenField }
  @for message in errors {
    <p>{ message }</p>
  }
  <label for="title">Title</label>
  <input id="title" type="text" name="title" value={ post.title }>
  <!-- … -->
  <button>Create post</button>
</form>
```

`cumulus g scaffold` writes this for you. `Post.Draft` holds what the visitor
typed, as [Getting Started](getting-started.md#receive-the-form) explains.
`post` still has those values after a failure, so the visitor does not have to
type them again.

`fullMessages` is an array of sentences, in the order of your rules. Every rule
runs, so the visitor sees all the mistakes at once:

```text
Title can't be blank
Slug has already been taken
```

To put a message beside its field, ask for that field's messages. They come
without the field's name, and the array is empty when nothing is wrong:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func titleErrors(_ failed: ValidationFailed<Post>) -> [String] {
        let titleErrors = failed.errors[\.title]  // ["can't be blank"]
#         return titleErrors
#     }
# }
```

> **Note:** if you do not catch `ValidationFailed`, the visitor gets an error
> page with status 500. Only routes in a `Group(errors: .json)` answer it by
> themselves, with status 422 and the messages as JSON.

> **Coming from Rails:** `create` and `save` behave like `create!` and `save!`.
> There is no version that returns `false`, no `valid?`, and the errors are on
> the thrown error and not on the post.

## Choose the rules

Cumulus has four ready-made rules: `presence`, `length`, `format` and `unique`.
All but `presence` accept a field with no value, so an optional field can stay
empty. Add `presence` when it must be filled in.

### Require a value

`presence` works on three kinds of field:

```swift app/models/Post.swift
#
# extension Post {
#     static var required: [ValidationRule<Post>] {
#         [
            .presence(\.title),
            .presence(\.authorID),
            .presence(\.tagIDs),
#         ]
#     }
# }
```

A text must have more in it than spaces, an optional must not be `nil`, and an
array must not be empty. Other fields, such as a `Bool` or an `Int`, always have
a value and need no such rule.

### Limit the length

Give `length` a `max` or a `min`. For both, use two rules:

```swift app/models/Post.swift
#
# extension Post {
#     static var lengths: [ValidationRule<Post>] {
#         [
            .length(\.title, min: 3),
            .length(\.title, max: 100),
            .length(\.subtitle, max: 200),
#         ]
#     }
# }
```

It counts the characters a reader sees, so an emoji is one.

### Match a pattern

`format` compares a text with a regular expression, a pattern written between
two slashes. This slug may contain only small letters, numbers and dashes:

```swift app/models/Post.swift
#
# extension Post {
#     static var formats: [ValidationRule<Post>] {
#         [
            .format(\.slug, /[a-z0-9-]+/, message: "can only have a-z, 0-9 and dashes")
#         ]
#     }
# }
```

The whole text must match, not only a part of it. The usual message is "is
invalid", which tells nobody what to change, so write your own. Every ready-made
rule takes a `message`. It follows the field's name: "Slug can only have a-z,
0-9 and dashes".

To use a pattern in two places, make it a computed property with braces. Swift
does not accept a `static let`:

```swift app/models/Post+Rules.swift fails: is not concurrency-safe because non-'Sendable' type 'Regex<Substring>'
# extension Post {
    static let slugFormat = /[a-z0-9-]+/
# }
```

```swift app/models/Post+Rules.swift
# extension Post {
    static var slugFormat: Regex<Substring> { /[a-z0-9-]+/ }
# }
```

### Allow a value only once

Two posts cannot share an address. `unique` looks for another document with the
same value:

```swift app/models/Post.swift
#
# extension Post {
#     static var uniques: [ValidationRule<Post>] {
#         [
            .unique(\.slug)
#         ]
#     }
# }
```

This is not enough by itself. Two people can save at the same moment, and both
checks find nothing. Only the database can prevent that, with a unique index.
Declare one next to the rule:

```swift app/models/Post.swift
#
# extension Post {
    static var indexes: [Index<Post>] { [Index(\.slug, unique: true)] }
# }
```

Check that `Post.self` is in `app.cumulus.models` in
`app/config/configure.swift`, then create the index:

```bash
cumulus db prepare
```

When the index refuses a post, you get the same `ValidationFailed` with the same
message, so your action needs nothing more.

To treat "Swift" and "swift" as the same name, tell both to ignore case:

```swift app/models/Tag.swift
# import CumulusData
#
@Model("tags")
struct Tag {
    var id: ObjectID
    var name: String

    static var indexes: [Index<Tag>] {
        [Index(\.name, unique: true, caseInsensitive: true)]
    }

    static var validations: [ValidationRule<Tag>] {
        [.presence(\.name), .unique(\.name, caseSensitive: false)]
    }
}
```

> **Note:** posts that are already stored need different slugs before MongoDB
> can create the index. If two are the same, `cumulus db prepare` fails.

> **Coming from Rails:** there is no `scope:`, `inclusion` or `numericality`. An
> enum allows only its own cases. For the others, write your own rule.

## Write your own rule

`custom` takes a closure with the post, its errors and the write. The rule
passes when you add no error. A draft may be unfinished, but a published post
needs a body:

```swift app/models/Post.swift
#
# extension Post {
#     static var customs: [ValidationRule<Post>] {
#         [
            .custom { post, errors, _ in
                if post.status == .published, post.body.isEmpty {
                    errors.add(\.body, "can't be blank in a published post")
                }
            }
#         ]
#     }
# }
```

This is also how a rule applies only sometimes. The visitor sees "Body can't be
blank in a published post".

A rule can ask the database, through `write.db`. MongoDB does not check that a
post's `authorID` leads to a user, but a rule can:

```swift app/models/Post.swift
#
# extension Post {
#     static var writerRules: [ValidationRule<Post>] {
#         [
            .custom { post, errors, write in
                guard let authorID = post.authorID else { return }
                let exists = try await User.where(\.id == authorID).exists(on: write.db)
                if !exists { errors.add(base: "The writer no longer exists") }
            }
#         ]
#     }
# }
```

`add(base:)` adds a whole sentence that belongs to no field. With `\.authorID`,
the message would start with "Author id". As in every rule, name only stored
fields here.

`write.operation` is `.create` or `.update`, for a rule that only new documents
must follow. `write.now` is the time of the write.

> **Coming from Rails:** this is `validate :body_is_present`. It also takes the
> place of `if:` and `on: :create`.

## Expect older documents

Rules check a post when it is saved, never when it is read. A new rule does not
change or report the posts you already have. But the next `save` of an old post
checks all of it. If its title is too long, even a change to its body is
refused until someone shortens the title.

Before you add a rule, count the posts that break it, or correct them first.

## Fill in fields before the rules run

A callback is a method that Cumulus calls for you when a document is saved.
`beforeValidation` runs first, so the rules check what it changed. Add it in
`app/models/Post+Callbacks.swift`:

```swift app/models/Post+Callbacks.swift
import CumulusCore
import CumulusData
import Foundation

extension Post {
    mutating func beforeValidation(_ write: WriteContext) async throws {
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if slug.isEmpty { slug = title.parameterized }
        if status == .published, publishedAt == nil { publishedAt = write.now }
    }
}
```

- **The title loses the spaces around it.** People often paste one along with
  the text.
- **An empty slug is made from the title.** `parameterized` turns "Hello, Café
  World!" into `hello-cafe-world`. A slug that is already there stays, so the
  address does not change when someone corrects the title.
- **A post gets its date when it is first published.** `write.now` is the same
  moment that goes into `updatedAt`.

A second post with the same title gets the same slug, and `unique` refuses it.
The form then shows the slug that was tried, and the writer can change it. A
title with no Latin letters or numbers, such as "日本語", gives an empty slug.
Add `.presence(\.slug)` to the rules to refuse it.

A model has one method for each moment, not a list. Do several things one after
the other, as here, and return early for what applies only sometimes.

> **Warning:** write the method's first line exactly as above. A method with a
> misspelled name, such as `beforeValidate`, compiles, but Cumulus never calls
> it.

> **Coming from Rails:** this is `before_validation :generate_slug`. You see the
> order in the method, and there are no symbols to look up.

## Work out a stored value

[Models basics](models-basics.md#work-out-a-value) works out a post's reading
time each time it is used, and a query cannot sort by that. This `Post` stores
it in a field instead, `readingMinutes`. Posts saved before you added the field
read as 0.

`beforeSave` runs after the rules pass, on every `create` and `save`. It keeps
the number correct when the body changes:

```swift app/models/Post+Callbacks.swift
#
extension Post {
    mutating func beforeSave(_ write: WriteContext) async throws {
        let words = body.split(whereSeparator: \.isWhitespace).count
        readingMinutes = max(words / 200, 1)
    }
}
```

No rule checks what `beforeSave` sets. If a value can be wrong, set it in
`beforeValidation`.

## Set something once

`beforeCreate` runs for a new document only. Here it fills in `previewToken`, a
secret that you can put in a link to show a draft to a friend:

```swift app/models/Post+Callbacks.swift
#
extension Post {
    mutating func beforeCreate(_ write: WriteContext) async throws {
        previewToken = SecureToken.urlSafe(bytes: 32)
    }
}
```

`SecureToken` gives 43 random characters that nobody can guess. A later `save`
does not call `beforeCreate`, so the link keeps working.

## Know the order

`create` does these things, one after the other:

1. It calls `beforeValidation`.
2. It checks every rule, and throws `ValidationFailed` if one or more fail.
3. It calls `beforeSave`.
4. It calls `beforeCreate`.
5. It sets `createdAt` and `updatedAt`.
6. It writes the document.

`save` does the same without step 4, and leaves `createdAt` as it was.

An error that a callback or a rule of your own throws stops the write, and your
action receives that error. The document is not written, but `post` keeps what
the callbacks changed before that.

> **Warning:** a callback can write to other collections through `write.db`, but
> that is not undone if a later step fails. Do not call `save` on the same post
> in a callback. It calls the callback again, without end.

## Do something after a save

There is no callback for after a write. Put the next step on the next line:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func publish(_ req: Request, post: Post) async throws {
#         var post = post
        post.status = .published
        try await post.save(on: req.db)
        req.logger.info("Published \(post.slug)")
#     }
# }
```

`save` throws when it does not write, so the last line runs only after a post is
stored. If several actions need the same steps, move them all into a method of
`Post`.

> **Coming from Rails:** there is no `after_save` or `after_commit`, and no
> callback for a delete, and no `dependent: :destroy`. [Getting
> Started](getting-started.md#delete-a-post-and-its-comments) shows how to
> delete a post's comments with it.

## Know what skips the rules

Only `create` and `save` run the rules and the callbacks. These do not:

- `insert`, which stores a document exactly as you give it
- `firstOrInsert`, which inserts a document if there is none
- `updateAll`, which changes many documents at once

They are useful to copy data from another blog, to add the first data to an app
and to change many posts quickly. Give them values that are already correct. A
unique index still applies, because the database checks it.

> **Warning:** never pass what a visitor typed to one of these without checking
> it yourself. An `updateAll` that sets a slug stores any text, and
> `readingMinutes` stays as it was when `updateAll` changes a body.

## What's next

- [Queries](queries.md) shows how to find the documents that break a new rule,
  and how to ask the database a question inside your own.
- [Models basics](models-basics.md) explains the fields that your rules check,
  and how to change a model that already has data.
- [Forms](forms.md) shows how to build the form, and which HTML to write for
  each kind of field.
