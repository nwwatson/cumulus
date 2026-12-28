# Writes

This guide shows how to change what is stored in MongoDB: one document, one
field of it, or many documents at once.

After reading this guide, you will know:

- how to create, save and delete a document
- how to change one field and leave the others alone
- how to keep a counter right when many people use your app at once
- how to change or delete many documents with one command
- which ways to write skip your checks

## Before you start

Read [Models basics](models-basics.md) and [Queries](queries.md) first, or know
how to declare a model and find its documents.
The examples use this `Post`, from the blog that [Getting
Started](getting-started.md) builds, with a few more fields:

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
    var subtitle: String?
    var body: String
    var status: Status = .draft
    var featured = false
    var tagIDs: [ObjectID] = []
    var commentsCount = 0
    var announcedAt: Date?
    var createdAt: Date
    var updatedAt: Date

    static var validations: [ValidationRule<Post>] { [.presence(\.title)] }
}
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), title: "", body: "", createdAt: now, updatedAt: now)
#     }
# }
```

The last line is a rule that refuses a post without a title. This guide shows
which ways to write check such rules.

```swift app/models/Comment.swift
# import CumulusData
# import Foundation
#
# @Model("comments")
# struct Comment: Equatable {
#     var id: ObjectID
#     var postID: ObjectID
#     var author: String
#     var body: String
#     var createdAt: Date
#     var updatedAt: Date
# }
```

## Create a document

Make a value, fill it in and call `create`:

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func create(_ req: Request) async throws {
        var post = Post()
        post.title = "Hello"
        post.body = "My first post."
        try await post.create(on: req.db)
#     }
# }
```

`Post()` is the short initializer that the generator writes for you. `req.db`
is the database, which every action can reach.

`create` checks the model's rules first. If they pass, it sets `createdAt` and
`updatedAt` to the current time and stores the document. If one fails, it throws
an error of the type `ValidationFailed` and stores nothing. [Getting
Started](getting-started.md#check-a-post-before-saving-it) shows how to catch it
and give the visitor the form again.

Because `create` sets the two dates on your value, the value must be a `var`:

```swift app/controllers/PostsController.swift fails: cannot use mutating member on immutable value: 'post' is a 'let' constant
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func create(_ req: Request) async throws {
        let post = Post()
        try await post.create(on: req.db)
#     }
# }
```

> **Coming from Rails:** `create` and `save` are both `save!`. They throw when a
> post is not valid, and there is no version that returns `false`. You choose
> between a new document and a stored one yourself.

## Change a document

Load the document, change the value and call `save`:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func update(_ req: Request, id: ObjectID) async throws {
        var post = try await Post.find(\.id, id, on: req.db)
        post.title = "Hello, world"
        post.subtitle = nil
        try await post.save(on: req.db)
#     }
# }
```

`save` checks the rules, as `create` does, and sets `updatedAt`. Then it
replaces the whole stored document with your value. The subtitle is now gone
from the document, because it is `nil`.

`save` never creates a document. If someone deleted the post after you loaded
it, `save` throws an error that becomes a 404 page.

> **Warning:** the last `save` wins. If two people open the same post and both
> save it, the second save also puts back the old value of every field that the
> first person changed. Cumulus does not notice this. When you want to change
> only one field, [change that field alone](#change-one-field).

## Delete a document

`delete` removes one document:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func destroy(_ req: Request, id: ObjectID) async throws {
        let post = try await Post.find(\.id, id, on: req.db)
        try await post.delete(on: req.db)
#     }
# }
```

It is not an error if the document is already gone. `delete` returns `true` when
it removed the document and `false` when there was nothing to remove. You can
ignore the answer, as above, or use it to [keep a count
right](#count-without-losing-any).

> **Warning:** `delete` removes that document and nothing else. The comments of
> a deleted post stay in the database. [Getting
> Started](getting-started.md#delete-a-post-and-its-comments) shows how to
> delete them with it.

## Change one field

To put a post on the front page, you do not need to load it and replace all of
it. Describe the post with `where`, and give `updateAll` the change:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# struct PostsController: Controller {
#     func feature(_ req: Request, id: ObjectID) async throws {
        let found = try await Post.where(\.id == id)
            .updateAll(.set(\.featured, to: true), on: req.db)
        guard found == 1 else { throw Abort(.notFound) }
#     }
# }
```

MongoDB changes `featured` and leaves the other fields as they are, so nobody
else's change is lost. `updateAll` returns how many documents matched the
`where`. Here that is 1, or 0 when there is no such post. A post that was
already featured counts too.

The value must have the field's type:

```swift app/controllers/PostsController.swift fails: cannot convert value of type 'String' to expected argument type 'Bool'
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func feature(_ req: Request, id: ObjectID) async throws {
        try await Post.where(\.id == id)
            .updateAll(.set(\.featured, to: "yes"), on: req.db)
#     }
# }
```

You can make several changes in one call. Set an optional field to `nil` to
remove it:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func publish(_ req: Request, id: ObjectID) async throws {
        try await Post.where(\.id == id).updateAll(
            .set(\.status, to: .published),
            .set(\.subtitle, to: nil),
            .set(\.updatedAt, to: .now),
            on: req.db)
#     }
# }
```

> **Warning:** `updateAll` does not check the model's rules, so it can store an
> empty title. It also leaves `updatedAt` as it was, unless you set it as above.
> Use it for values that your own code chooses, and `save` for what a visitor
> typed.

> **Coming from Rails:** this is `update_all`, and it skips the same things.
> There is no `update_column` for one record. Use `where` with its id.

## Change an array

`tagIDs` holds the ids of a post's tags. `addToSet` adds one, unless the array
already has it, and `pull` removes it:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func tag(_ req: Request, id: ObjectID, tagID: ObjectID) async throws {
        try await Post.where(\.id == id)
            .updateAll(.addToSet(\.tagIDs, tagID), on: req.db)
#     }
#
#     func untag(_ req: Request, id: ObjectID, tagID: ObjectID) async throws {
        try await Post.where(\.id == id)
            .updateAll(.pull(\.tagIDs, tagID), on: req.db)
#     }
# }
```

Two people can tag the same post at the same moment, and both tags are kept. If
each of them loaded the post, changed the array and saved it, one tag would be
lost.

The same change works on many posts. When you delete a tag, take it off every
post that has it:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func removeTag(_ req: Request, tagID: ObjectID) async throws {
        try await Post.where(.contains(\.tagIDs, tagID))
            .updateAll(.pull(\.tagIDs, tagID), on: req.db)
#     }
# }
```

> **Warning:** one call can change each field once. Two changes to the same
> field, such as two `addToSet` on `tagIDs`, compile, but the call throws an
> error and changes nothing. Make one call for each tag. A change to `id` throws
> an error too.

## Count without losing any

A list of posts can show the number of comments without counting them each time,
if every post keeps the number in `commentsCount`. Add to it with `increment`:

```swift app/controllers/CommentsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct CommentsController: Controller {
#     func create(_ req: Request, comment given: Comment) async throws {
#         var comment = given
        try await comment.create(on: req.db)
        try await Post.where(\.id == comment.postID)
            .updateAll(.increment(\.commentsCount, by: 1), on: req.db)
#     }
# }
```

MongoDB does the adding, so when two comments arrive at the same moment, both
are counted. With `post.commentsCount += 1` and `save`, both could start from
the same number, and one would be lost.

To count down, increment by `-1`. Do it only if `delete` returned `true`. A
visitor who clicks "Delete" twice sends two requests, and only one of them
removes the comment:

```swift app/controllers/CommentsController.swift
#
# extension CommentsController {
#     func destroy(_ req: Request, comment: Comment) async throws {
        if try await comment.delete(on: req.db) {
            try await Post.where(\.id == comment.postID)
                .updateAll(.increment(\.commentsCount, by: -1), on: req.db)
        }
#     }
# }
```

`increment` works on an `Int` field that is not optional. Nothing stops the
number from going below zero.

> **Note:** the comment and the count are two separate writes. If the app stops
> between them, the count is wrong by one. To repair it, count the comments and
> `set` the result.

> **Coming from Rails:** this is what `counter_cache: true` does for you.
> Cumulus has no such option, so write the two calls.

## Do something only once

When a post is published, the blog emails its readers. That must not happen
twice, even if two requests arrive together. Let the database decide which one
is first:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# struct PostsController: Controller {
#     func emailReaders(about post: Post) async throws {}
#
#     func announce(_ req: Request, post: Post) async throws {
        let claimed = try await Post.where(\.id == post.id, \.announcedAt == nil)
            .updateAll(.set(\.announcedAt, to: .now), on: req.db)
        if claimed == 1 {
            try await emailReaders(about: post)
        }
#     }
# }
```

`emailReaders` stands for your own code, and [Mail](mail.md) shows how to write
it. MongoDB checks the condition and makes the change as one step. The first
request gets 1. For the second, `announcedAt` is no longer `nil`, so nothing
matches and it gets 0.

The post is marked before the email is sent. If sending fails, the post stays
marked and nobody is emailed. For most emails that is better than sending them
twice, but it is your choice: to try again, set `announcedAt` back to `nil`.

## Protect a field from `save`

`save` replaces the whole document, so it can undo the last two sections.
Someone opens a post to edit it, three comments arrive, and then the edit is
saved with the old `commentsCount`. List the fields that only `updateAll` should
change in `readonlyFields`:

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
    static var readonlyFields: [PartialKeyPath<Post>] {
        [\.commentsCount, \.announcedAt]
    }
#
#     var id: ObjectID
#     var title: String
#     var subtitle: String?
#     var body: String
#     var status: Status = .draft
#     var featured = false
#     var tagIDs: [ObjectID] = []
#     var commentsCount = 0
#     var announcedAt: Date?
#     var createdAt: Date
#     var updatedAt: Date
#
#     static var validations: [ValidationRule<Post>] { [.presence(\.title)] }
}
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), title: "", body: "", createdAt: now, updatedAt: now)
#     }
# }
```

`save` now keeps the stored values of these two fields, whatever your value
holds. `create` still writes them, and so does `updateAll`.

Write the line inside the struct and with exactly this type. Anywhere else, or
with another type, it does not compile.

> **Note:** setting such a field and calling `save` is not an error. Your value
> keeps what you set, and the database keeps what it had. Load the post again to
> see the stored value.

> **Coming from Rails:** this is `attr_readonly`, except that `updateAll` is the
> normal way to change such a field.

## Change many documents

Every `updateAll` above works on as many documents as its `where` matches. This
takes all the older posts off the front page:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# struct PostsController: Controller {
#     func unfeature(_ req: Request, lastMonth: Date) async throws {
        let changed = try await Post.where(\.featured == true, \.createdAt < lastMonth)
            .updateAll(.set(\.featured, to: false), on: req.db)
        req.logger.info("\(changed) posts left the front page")
#     }
# }
```

It is one command, however many posts there are, and it loads none of them. To
change every document, use `Post.where()` with nothing between the parentheses.

Each document is changed completely or not at all, but the command as a whole is
not. If MongoDB refuses a change halfway, for example because a value must be
unique, `updateAll` throws an error, and the documents it had already changed
stay changed.

> **Warning:** do not use `updateAll` or `deleteAll` on a query with `skip` or
> `limit`. It compiles, but the call throws an error and writes nothing.

### Check each document

`updateAll` writes the same value to every document and checks no rules. When
the new value depends on the document, or the rules must hold, go through the
documents and save each one:

```swift app/models/Post+Tidy.swift
import CumulusData
import Foundation

extension Post {
    static func trimTitles(on db: Database) async throws {
        for try await var post in Post.where().each(on: db) {
            post.title = post.title.trimmingCharacters(in: .whitespaces)
            try await post.save(on: db)
        }
    }
}
```

`each` loads 1,000 posts at a time and gives you one after the other. This is
one write for each post, so it is much slower than `updateAll`. It stops at the
first post that `save` refuses, and the posts before it stay changed.

## Delete many documents

`deleteAll` deletes every document that a query matches and returns how many
there were:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# struct PostsController: Controller {
#     func deleteOldDrafts(_ req: Request, lastYear: Date) async throws {
        let deleted = try await Post.where(\.status == .draft, \.updatedAt < lastYear)
            .deleteAll(on: req.db)
        req.logger.info("\(deleted) old drafts deleted")
#     }
# }
```

A query without conditions would delete the whole collection. That is rarely
what you want, so `deleteAll` throws an error instead and deletes nothing. If
you do mean it, say so with `force`:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func deleteEverything(_ req: Request) async throws {
        try await Post.where().deleteAll(force: true, on: req.db)
#     }
# }
```

`deleteAll` cannot be used with `skip` or `limit`. To keep the newest 100
comments, look up the last one that you want to keep. Then delete those that are
older:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func keepNewestComments(_ req: Request) async throws {
        let lastToKeep = try await Comment.sort(\.createdAt, .descending)
            .skip(99).first(on: req.db)
        if let lastToKeep {
            try await Comment.where(\.createdAt < lastToKeep.createdAt)
                .deleteAll(on: req.db)
        }
#     }
# }
```

> **Coming from Rails:** this is `delete_all`, except that it refuses an empty
> query. There is no `destroy_all`. To run your own code for each document, loop
> with `each` and call `delete`.

## Copy documents from somewhere else

When you move posts from another blog, you want to keep their dates. `insert`
stores a document exactly as you give it. Give it an array to store many with
one command:

```swift app/models/Post+Import.swift
import CumulusData

extension Post {
    static func importAll(_ posts: [Post], on db: Database) async throws {
        for start in stride(from: 0, to: posts.count, by: 500) {
            try await Post.insert(Array(posts[start...].prefix(500)), on: db)
        }
    }
}
```

Store a large import in groups, as here. One `insert` is one command, and
MongoDB refuses a command that is larger than 48 MB or has more than 100,000
documents.

If MongoDB refuses one, for example because its `id` is already stored, `insert`
throws an error. The documents before it are stored, and the ones after it are
not.

> **Warning:** `insert` checks no rules and does not set `createdAt` or
> `updatedAt`. Check the posts yourself before you import them.

## Make several writes in a row

Cumulus has no transactions, which would make several writes succeed or fail
together. Each write stands alone, and the app can stop between two of them. You
can plan for that:

- **Keep together what changes together.** One document is always written
  completely or not at all. If two values must agree, put them in the same
  document.
- **Choose an order that you can repeat.** Delete the comments first and the
  post last. If the second step fails, the post is still there, and deleting it
  again finishes the work.
- **Prefer writes that do no harm twice.** `set`, `addToSet` and `pull` give the
  same result when you repeat them. `increment` does not.

> **Coming from Rails:** there is no `transaction` block, and no `after_save` or
> `after_commit`. Work that follows a write is the next line of your action.

## Choose a way to write

- **`create`** stores a new document. It checks the rules and sets both dates.
- **`save`** replaces a stored document. It checks the rules, sets `updatedAt`
  and leaves the `readonlyFields` alone.
- **`updateAll`** changes the fields you name in every document that matches. It
  checks nothing and sets no dates.
- **`insert`** stores new documents as they are. It checks nothing and sets no
  dates.
- **`delete`** removes one document, and **`deleteAll`** every one that matches.
  Neither touches the documents that refer to them.

No method creates a document or changes it if it is already there. Look for it
with `first`, then call `create` or `save`.

## What's next

- [Queries](queries.md) has all the conditions that `updateAll` and `deleteAll`
  can use.
- [Models basics](models-basics.md) explains when to keep data in one document,
  which decides how many writes you need.
- [Getting Started](getting-started.md) uses these writes in a whole app, with
  forms, error messages and tests.
