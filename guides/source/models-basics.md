# Models basics

This guide shows how to describe the data your app stores: which fields it has,
what belongs together in one document, and how one document refers to another.

After reading this guide, you will know:

- how a Swift struct becomes a document in MongoDB
- how to choose a type for each field, and when to give it a default
- when to keep data inside a document and when to refer to another one
- how Cumulus keeps the time a document was created and last changed
- how to change a model that already has data

## Before you start

You need a Cumulus app and a running MongoDB. [Getting
Started](getting-started.md) sets up both. The examples are from the blog it
builds, and you can read this guide without having built it.

## Describe a post

MongoDB stores data as documents, which are sets of named values. Documents of
the same kind are kept in a collection. A model is a Swift struct that describes
the documents in one collection. Each model has its own file in `app/models`:

```swift app/models/Post.swift
import CumulusData
import Foundation

@Model("posts")
struct Post: Equatable {
    var id: ObjectID
    var title: String
    var body: String
    var createdAt: Date
    var updatedAt: Date
}
```

- `@Model("posts")` names the collection. It is a macro: when the app is built,
  it writes the code that turns a `Post` into a document and back.
- `id` tells one document from every other. Each model needs one, and its type
  is `ObjectID`. MongoDB calls this field `_id`.
- Every other property is a field, stored under its own name.
- `Equatable` is optional. It lets you compare two posts in a test.

Leave out the `id`, and the model does not compile:

```swift app/models/Post.swift fails: '@Model' struct 'Post' needs a stored property 'id: ObjectID'
# import CumulusData
#
@Model("posts")
struct Post {
    var title: String
    var body: String
}
```

> **Coming from Rails:** there is no schema file, and no migration that creates
> a table. The struct is the only place that lists the fields, and MongoDB
> creates the collection when you save the first document.

## Choose a type for each field

A field can be a `String`, `Int`, `Double`, `Bool`, `Date` or `ObjectID`, or an
array of one of these. It can also be a type of your own, as the enum below and
[`SharePreview`](#keep-details-inside-the-document) are.

Give the post a subtitle, a status and a mark for the front page:

```swift app/models/Post.swift again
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
    var subtitle: String?
    var body: String
    var status: Status = .draft
    var featured = false
    var createdAt: Date
    var updatedAt: Date
}
```

The three new fields show the three choices you have:

- **Optional.** Not every post has a subtitle, so its type is `String?`. When it
  is `nil`, the document has no `subtitle` at all.
- **One of a fixed list.** `status` is an enum, and the document stores the name
  of the case, such as `"draft"`. The enum needs `String`, `Codable` and
  `Sendable`, as above.
- **With a default.** A new post is a draft and not featured unless you say
  otherwise. A post in the database that has no such field gets the default when
  you read it.

A field with neither `?` nor a default is required. A document without it cannot
be read, which matters when you
[change a model that has data](#change-a-model-that-has-data).

`featured` needs no type, because `false` can only be a `Bool`. The macro reads
your code before Swift works out the types, so it understands only plain text,
numbers, `true` and `false`. Write the type for any other default:

```swift app/models/Post.swift fails: stored property 'status' needs a type annotation
# import CumulusData
# import Foundation
#
# @Model("posts")
# struct Post: Equatable {
#     enum Status: String, Codable, Sendable {
#         case draft, published
#     }
#
#     var id: ObjectID
    var status = Status.draft
# }
```

> **Note:** MongoDB keeps a `Date` to the millisecond, and Swift's is more
> precise. A date you set yourself can come back slightly earlier than it went
> in.

## Create a post and save it

Swift gives every struct an initializer that takes its fields. A shorter one is
useful when a page needs an empty post, for example for a form. Put it in an
extension in `app/models/Post.swift`, because an initializer inside the struct
would replace Swift's own:

```swift app/models/Post.swift
#
extension Post {
    init() {
        let now = Date()
        self.init(id: ObjectID(), title: "", body: "", createdAt: now, updatedAt: now)
    }
}
```

`ObjectID()` makes a new id. Your app makes it and not the database, so you know
a post's id before you save it.

`create` writes a new document, and `save` replaces the stored document with the
one you changed. Both need the database, which an action reaches as `req.db`:

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func example(_ req: Request) async throws {
        var post = Post()
        post.title = "Hello"
        post.body = "My first post."
        try await post.create(on: req.db)

        post.status = .published
        try await post.save(on: req.db)
#     }
# }
```

This is now in the `posts` collection. There is no `subtitle`, because it was
`nil`:

```text
{
  "_id": ObjectId("694fe1a27c3b5d0012a4e8f1"),
  "title": "Hello",
  "body": "My first post.",
  "status": "published",
  "featured": false,
  "createdAt": ISODate("2026-12-27T14:30:10.123Z"),
  "updatedAt": ISODate("2026-12-27T14:30:10.131Z")
}
```

A post is a value, like every struct. Changing it changes nothing in the
database until you save it, and two copies of the same post do not affect each
other.

### Add the model to the app

List every model in `app/config/configure.swift`:

```swift app/config/configure.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
    app.cumulus.models = [Post.self]
# }
```

You can read and save a model that is not in the list. But `cumulus db prepare`,
the command that creates indexes, only looks at the models that are.

## Generate a model

The generator writes the same kind of file for you. This makes a tag with a name
and an optional description:

```bash
cumulus g model Tag name 'description:text?'
```

```swift app/models/Tag.swift
# import CumulusData
# import Foundation
#
@Model("tags")
struct Tag: Equatable {
    var id: ObjectID
    var name: String
    var description: String?
    var createdAt: Date
    var updatedAt: Date

    static var validations: [ValidationRule<Tag>] { [.presence(\.name)] }
}
#
# extension Tag {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), name: "", description: nil, createdAt: now, updatedAt: now)
#     }
# }
```

It also writes the short initializer. The `validations` line refuses to save a
tag without a name. [Validations and callbacks](validations-and-callbacks.md)
has the other rules.

Write each field as its name, a colon and a type. The types are `string`,
`text`, `int`, `double`, `bool`, `datetime` and `references`. A field without a
type is a `string`. A `?` makes the field optional, and the quotes stop your
shell from reading it as a pattern.

The generator has no types for enums, arrays or documents inside documents. Add
those fields by hand. It refuses to replace a file that is already there, so
use it to start a model and not to change one.

## Keep details inside the document

Other sites show a preview when someone shares a link to a post. The post can
have its own title and description for that. They mean nothing without the post,
so keep them inside it. Describe them with `@Embedded`, in
`app/models/SharePreview.swift`:

```swift app/models/SharePreview.swift
import CumulusData

@Embedded
struct SharePreview: Equatable {
    var title: String?
    var description: String?
}
```

An embedded struct has no `id` and no collection. Its fields follow the same
rules as a model's. Use it as the type of a field:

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
    var preview: SharePreview = SharePreview()
#
#     var id: ObjectID
#     var title: String
#     var subtitle: String?
#     var body: String
#     var status: Status = .draft
#     var featured = false
#     var createdAt: Date
#     var updatedAt: Date
}
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), title: "", body: "", createdAt: now, updatedAt: now)
#     }
# }
```

The document now has a smaller document inside it:

```text
{
  "title": "Hello",
  "preview": {
    "description": "Why I started a blog."
  }
}
```

It is read and saved with the post. You can also search by its fields. This
finds the posts that still need a description:

```swift app/models/Post+Preview.swift
import CumulusData

extension Post {
    static var withoutPreview: Query<Post> {
        Post.where(\.preview.description == nil)
    }
}
```

> **Warning:** do not make the embedded value itself optional. With
> `var preview: SharePreview?`, posts are still read and saved, and a query on
> `\.preview?.description` compiles. But that query throws an error when it runs.
> Make the fields inside optional, or give them defaults.

A field can also hold an array of embedded values, such as `[SharePreview]`.
They are read and saved with the post, but a query cannot look at the fields
inside them.

> **Coming from Rails:** this is what a `has_one` with its own table often
> becomes. There is no second table to join, so there is nothing to preload.

## Refer to another document

A comment is different. A post can have any number of them, and each one is
written at a different time by a different person. Comments get a collection of
their own, and each comment holds the id of its post:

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
}
```

`cumulus g model Comment post:references author body:text` writes this field and
its index. An index lets MongoDB find the comments of one post without reading
all of them. [Indexes, migrations and
seeds](indexes-migrations-and-seeds.md#make-a-list-fast) says more.

A post refers to other documents in the same way. It has one writer and any
number of tags:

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
    var authorID: ObjectID?
    var tagIDs: [ObjectID] = []
#
#     var id: ObjectID
#     var title: String
#     var subtitle: String?
#     var body: String
#     var status: Status = .draft
#     var featured = false
#     var preview: SharePreview = SharePreview()
#     var createdAt: Date
#     var updatedAt: Date
}
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), title: "", body: "", createdAt: now, updatedAt: now)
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

These fields are only ids. To get from an id to its document, write the query
yourself. `app/models/Post+References.swift` is a good place for all three:

```swift app/models/Post+References.swift
import CumulusData

extension Post {
    var comments: Query<Comment> {
        Comment.where(\.postID == id).sort(\.createdAt)
    }

    var tags: Query<Tag> {
        Tag.where(.in(\.id, tagIDs))
    }

    func author(on db: Database) async throws -> User? {
        guard let authorID else { return nil }
        return try await User.where(\.id == authorID).first(on: db)
    }
}
```

`comments` and `tags` are queries and have not run yet. They run when you ask
for the answer, with `try await post.comments.all(on: req.db)`. `author` runs
its query at once, because there is at most one answer.

> **Coming from Rails:** these three take the place of `has_many`,
> `has_and_belongs_to_many` and `belongs_to`. A Cumulus model never loads
> another one by itself.

### Load the writers of a list

A page that lists posts with their writers should not run one query for each
post. Collect the ids and ask for all the writers at once:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        let posts = try await Post.all(on: req.db)
        let authorIDs = posts.compactMap(\.authorID)
        let authors = try await User.where(.in(\.id, authorIDs)).all(on: req.db).byID()
        return render(PostsIndex(posts: posts, authors: authors))
    }
# }
```

`byID()` turns the array into a dictionary, so the page can look up each writer:

```html app/views/posts/index.html
@template(posts: [Post], authors: [ObjectID: User])
@for post in posts {
  <h2>{ post.title }</h2>
  @if let authorID = post.authorID, let author = authors[authorID] {
    <p>Written by { author.displayName }</p>
  }
}
```

That is two queries, however many posts there are.

### Expect a missing document

MongoDB does not check that a reference leads anywhere. If you delete a user,
their posts keep the old `authorID`, and `author(on:)` returns `nil`. Either
write pages that expect this, as the one above does, or delete or change the
documents that refer to the user first. [Getting
Started](getting-started.md#delete-a-post-and-its-comments) shows how to delete
a post with its comments.

> **Note:** every id has the type `ObjectID`, so the compiler does not notice if
> you use a post's id where a user's belongs. The query then finds nothing.

### Embed or refer

Keep data inside the document when:

- it belongs to that document alone
- you show it whenever you show the document
- there is a small, limited amount of it

Give it a collection of its own when:

- more than one document uses it, as with tags and writers
- you list it, search it or change it by itself
- it can keep growing, as comments do

A document can be at most 16 MB. Long before that, reading and saving a post
with thousands of comments inside it would be slow.

## Keep the time of each change

`createdAt` and `updatedAt` are ordinary fields with special names. `create`
sets both to the current time. `save` sets `updatedAt` and leaves `createdAt` as
it was.

Declare both, one or neither. Cumulus sets a field only when it has exactly one
of these names, is a `var` and has the type `Date`. It does not set a `Date?`.

Two ways to write skip this. `insert` stores a document exactly as you give it,
which is what you want when you copy posts from another blog and keep their
dates. `updateAll` changes many documents at once and does not touch
`updatedAt`. [Writes](writes.md) explains both.

> **Coming from Rails:** these are `created_at` and `updated_at`, and
> `updateAll` skips them as `update_all` does.

## Work out a value

Do not store what you can work out from the other fields. Add a computed
property, for example in `app/models/Post+ReadingTime.swift`:

```swift app/models/Post+ReadingTime.swift
extension Post {
    var readingMinutes: Int {
        let words = body.split(whereSeparator: \.isWhitespace).count
        return max(words / 200, 1)
    }
}
```

Use it in code and in templates like any other property. It is not in the
document.

> **Warning:** a query can only use stored fields. `Post.sort(\.readingMinutes)`
> compiles, but it throws an error when it runs, and the visitor gets a 500. If
> you need to sort or search by such a value, store it in a field.

## Change a model that has data

Changing the struct does not change the documents that are already stored. What
happens to them depends on the change.

### Add a field

Make the new field optional or give it a default. Older documents do not have
it, and they read as `nil` or the default. You do not have to change them.

> **Warning:** if a new field has neither, no older document can be read. Even
> `Post.all` fails when one post in the collection lacks the field.

A default applies when a document is read, and MongoDB does not know about it.
So `Post.where(\.featured == false)` does not find a post that was saved before
you added `featured`. `Post.where(\.featured != true)` finds it. To make both
work, write the default into the older documents once, with a
[migration](indexes-migrations-and-seeds.md#change-documents-that-are-already-stored):

```swift app/migrations/FillInFeatured.swift
import CumulusData

struct FillInFeatured: Migration {
    @Model("posts")
    struct Post {
        var id: ObjectID
        var featured: Bool?
    }

    func run(on db: Database) async throws {
        try await Post.where(\.featured == nil).updateAll(.set(\.featured, to: false), on: db)
    }
}
```

### Remove a field

Delete it from the struct. Cumulus ignores the value in older documents when it
reads them. Saving a document replaces all of it, so the old value goes away the
next time each post is saved.

### Rename a field

To Cumulus, a new name is a new field. The old values are still stored under the
old name, and saving a post deletes its old value. So rename the field in the
documents as well, with a migration that knows both names:

```swift app/migrations/RenameSubtitle.swift
import CumulusData

struct RenameSubtitle: Migration {
    @Model("posts")
    struct Post {
        var id: ObjectID
        var subtitle: String?
        var summary: String?
    }

    func run(on db: Database) async throws {
        for try await post in Post.where(\.subtitle != nil).each(on: db) {
            try await Post.where(\.id == post.id)
                .updateAll(.set(\.summary, to: post.subtitle), .set(\.subtitle, to: nil), on: db)
        }
    }
}
```

> **Warning:** back up the database first, and stop the old version of the app
> before the migration runs. The old version does not know the new name, so a
> post that it saves afterwards loses the value.

The same care applies when you change a field's type or remove a case from an
enum. A document that holds the old kind of value can no longer be read, so
change the documents in a migration, which runs before the new version of the app
starts.

## What's next

- [Queries](queries.md) shows how to find, sort, count and search the documents
  you describe here.
- [Getting Started](getting-started.md) uses these models in a whole app, with
  pages, forms and tests. It also shows how to [check a post before saving
  it](getting-started.md#check-a-post-before-saving-it).
- MongoDB's own guide to
  [data modeling](https://www.mongodb.com/docs/manual/data-modeling/) says more
  about when to embed and when to refer.
