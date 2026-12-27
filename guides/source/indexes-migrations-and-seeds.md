# Indexes, migrations and seeds

This guide shows how to look after the database behind your models: keep
queries fast, change documents that are already stored, and fill a new database
with example data.

After reading this guide, you will know:

- which queries need an index, and how to declare one
- what `cumulus db prepare` changes, and what it leaves alone
- how to make sure that no two documents have the same value
- how to change stored documents without breaking the app that is running
- how to write example data that you can load again and again

## Before you start

You need a Cumulus app and a running MongoDB. [Getting
Started](getting-started.md) sets up both. Read [Models
basics](models-basics.md) first, or know how to declare a model. The examples
are from the same blog.

Some commands use `mongosh`, MongoDB's own shell. They name the database
`blog_development`, which is what an app called `blog` uses on your machine.

## Make a list fast

The front page shows the newest published posts:

```swift app/models/Post+Scopes.swift
import CumulusData

extension Post {
    static var newest: Query<Post> {
        Post.where(\.status == .published).sort(\.publishedAt, .descending)
    }
}
```

To answer this, MongoDB reads every post, keeps the published ones and sorts
them. That is fine for a hundred posts and slow for a hundred thousand. An index
is a sorted list of the values of some fields, which MongoDB keeps up to date
beside the documents. With one, it goes straight to the posts it needs.

Declare the index in the model:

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
    var body: String
    var status: Status = .draft
    var publishedAt: Date?
    var createdAt: Date
    var updatedAt: Date

    static var indexes: [Index<Post>] {
        [Index(\.status, \.publishedAt)]
    }
}
```

The compiler checks the names. A misspelled field does not compile:

```swift app/models/Post.swift fails: has no member 'publishedOn'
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
#     var status: Status = .draft
#     var publishedAt: Date?
#
    static var indexes: [Index<Post>] {
        [Index(\.status, \.publishedOn)]
    }
# }
```

> **Coming from Rails:** this is `add_index :posts, [:status, :published_at]`,
> written in the model and not in a migration. The model always shows the
> indexes the app needs now.

### Choose the fields

- **The order matters.** Put the fields you compare with `==` first, then the
  field you sort by. An index on `status` and `publishedAt` helps a query on
  `status`, or on both. It does not help a query on `publishedAt` alone.
- **One direction is enough.** MongoDB reads an index from either end, so the
  one above works for the oldest posts first and for the newest first.
- **`id` has an index already,** in every collection.
- **References need one.** To find the comments of a post, index `postID`.
  `cumulus g model Comment post:references` writes that index for you.
- **Each index has a cost.** MongoDB updates all of them whenever a document
  changes. Declare one for a query that you run often, and not for every field.

An index does not help `.contains`, which looks for a part of a text. For a
search box, declare a [text index](queries.md#search-the-text).

## Create the indexes

Declaring an index does not create it. First, check that the model is in the
list in `app/config/configure.swift`:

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

Then run this in the app's folder:

```bash
cumulus db prepare
```

It builds the app, compares the indexes in your models with those in the
database, and creates the ones that are missing:

```text
create     posts.status_1_publishedAt_1  { status: 1, publishedAt: 1 }
created 1 index
```

An index is named after its fields. The `1` means that the values are in
ascending order. Run the command again, and it says `nothing to do`.

- **In development,** the server logs a warning at start while an index is
  missing. It names the index and this command.
- **In production,** the containers from [Getting
  Started](getting-started.md#run-it-in-containers) run `db prepare` each time
  they start, before the server. If you deploy in another way, run
  `./App db prepare` before `./App serve`.
- **To look without changing anything,** use `cumulus db prepare --check`. It
  lists what is missing and exits with status 1 if there is anything to do, so a
  script can use it.

> **Note:** the database for your tests is a separate one, and nothing prepares
> it for you. If a test depends on an index, run
> `swift run App db prepare --env testing` first.

### See if a query uses an index

Ask MongoDB how it would run the query. This is the query for the front page,
as `mongosh` writes it:

```bash
mongosh blog_development --eval 'db.posts.find({status: "published"}).sort({publishedAt: -1}).explain("executionStats")'
```

The answer is long. Look for two things:

- **`stage`** inside `winningPlan`. `IXSCAN` means that MongoDB used an index,
  and `COLLSCAN` that it read the whole collection.
- **`totalDocsExamined`,** the number of documents it read. It should be close
  to `nReturned`, the number it gave back.

To see the filter and sort of one of your own queries, [print
it](queries.md#see-what-a-query-asks).

## Allow a value only once

Two tags with the same name are a mistake. A unique index makes MongoDB refuse
the second one:

```swift app/models/Tag.swift
import CumulusData
import Foundation

@Model("tags")
struct Tag: Equatable {
    var id: ObjectID
    var name: String
    var createdAt: Date
    var updatedAt: Date

    static var indexes: [Index<Tag>] {
        [Index(\.name, unique: true, caseInsensitive: true)]
    }

    static var validations: [ValidationRule<Tag>] {
        [.presence(\.name), .unique(\.name, caseSensitive: false)]
    }
}
```

Add `Tag.self` to the models in `app/config/configure.swift` too, and run
`cumulus db prepare`.

The two lines about uniqueness do different jobs:

- **The validation** looks for another tag with the name before it saves, so the
  form can show "has already been taken" with its other messages.
- **The index** is what guarantees it. Two people can save the same name at the
  same moment, and both validations pass. MongoDB then refuses one of them, and
  Cumulus turns the refusal into the same message.

`caseInsensitive: true` makes "Swift" and "swift" the same name, and each tag
keeps the spelling it was saved with. Leave it out here and `caseSensitive:
false` out of the validation, and they are two different names.

> **Warning:** until you run `cumulus db prepare`, there is no index and nothing
> stops two people who save at the same moment.

> **Coming from Rails:** this is `add_index :tags, :name, unique: true` with
> `validates :name, uniqueness: true`. You need both, for the same reason.

### Allow many documents without a value

Say that some posts came from an older blog, and you keep their old address to
send visitors to the right page. No two posts can have the same one, but most
have none. Add `sparse: true`, which leaves documents without the field out of
the index:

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
#     var id: ObjectID
#     var title: String
    // …
    var oldAddress: String?
#     var body: String
#     var status: Status = .draft
#     var publishedAt: Date?
#     var createdAt: Date
#     var updatedAt: Date

    static var indexes: [Index<Post>] {
        [
            Index(\.status, \.publishedAt),
            Index(\.oldAddress, unique: true, sparse: true),
        ]
    }
}
```

Without `sparse`, a missing value counts as a value, and MongoDB refuses the
second post that has no old address.

### Repair duplicates first

MongoDB cannot create a unique index while two documents have the same value.
`cumulus db prepare` then stops with MongoDB's error, shortened here:

```text
error      tags.name_1  Index build failed: … (DuplicateKey, code 11000)
stopped at the error; dropped before it: nothing; created before it: nothing
```

`--check` cannot tell you this, because only MongoDB finds out, while it builds
the index. In the containers the server does not start until the duplicates are
gone. So look for them before you deploy a new unique index:

```bash
mongosh blog_development --eval 'db.tags.aggregate([{$group: {_id: {$toLower: "$name"}, count: {$sum: 1}}}, {$match: {count: {$gt: 1}}}])'
```

This prints each name that is used more than once, and an empty list when there
is none. Rename or delete the extra tags, then prepare the database.

## Change or remove an index

`cumulus db prepare` only adds indexes. While you deploy, the old and the new
version of the app can use the same database, and the old one may still need an
index that the new one does not.

**When you delete an index from a model,** the command reports it and keeps it:

```text
undeclared posts.title_1  { title: 1 } (kept; --prune drops it)
nothing to do
```

Once no old version of the app is running, drop it by hand with `--prune`:

```bash
cumulus db prepare --prune
```

> **Warning:** in the collections of your models, `--prune` drops every index
> that no model declares. That includes one that somebody made with `mongosh`.
> Run `cumulus db prepare --prune --check` first to see which they are.

**When you change an option,** such as making an index unique, the database has
an index with the same fields that does not match. That is a conflict. The
command exits with status 1, so in the containers the server does not start:

```text
conflict   tags.name_1  declared { name: 1 } unique, live { name: 1 }
1 conflict; rerun with --force to drop and recreate (data-affecting)
```

`--force` replaces the old index with the one in the model:

```bash
cumulus db prepare --force
```

A query can be slow while the index is replaced, so pick a quiet moment. If
duplicates prevent the new index, the old one stays or is put back.

In the containers from Getting Started, the same commands are:

```bash
docker compose run --rm app ./App db prepare --prune
```

```bash
docker compose run --rm app ./App db prepare --force
```

A changed list of fields is a different index with a different name. The command
creates the new one and reports the old one, which you drop with `--prune`.

> **Note:** a model can declare the kinds of index on this page and a text
> index. For any other kind that MongoDB has, such as one that covers only some
> documents or deletes them after a time, use `mongosh`. `--prune` drops such an
> index, so do not use it in that app.

## Change documents that are already stored

Many changes to a model need no migration. MongoDB does not keep a list of
fields, so there is no table to alter, and [Models
basics](models-basics.md#change-a-model-that-has-data) shows which changes are
safe by themselves.

Sometimes the stored documents must change too. Say that posts get a slug, the
readable part of an address such as `/posts/hello-a4e8f1`. New posts can get one
when they are created, but those in the database have none.

Cumulus has no migration files and does not record which changes have run. You
write a command of your own and run it once.

### Add the field as an optional

Older posts do not have the field, so it must be optional for now:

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
#     var id: ObjectID
#     var title: String
    // …
    var slug: String?
#     var body: String
#     var status: Status = .draft
#     var publishedAt: Date?
#     var createdAt: Date
#     var updatedAt: Date
#
#     static var indexes: [Index<Post>] {
#         [Index(\.status, \.publishedAt)]
#     }

    mutating func beforeCreate(_ write: WriteContext) async throws {
        slug = slug ?? Post.slug(for: title, id: id)
    }
}
```

`beforeCreate` runs when a new post is created, just before it is stored. The
slug is made in `app/models/Post+Slug.swift`, from the title and the end of the
id, so two posts with the same title get different ones:

```swift app/models/Post+Slug.swift
import CumulusData

extension Post {
    static func slug(for title: String, id: ObjectID) -> String {
        let words = title.lowercased().split { !$0.isLetter && !$0.isNumber }
        let ending = id.hexString.suffix(6)
        return (words + [ending]).joined(separator: "-")
    }
}
```

### Write the command

The command goes through the posts without a slug and gives each one its own.
Put it in `app/commands/AddSlugs.swift`:

```swift app/commands/AddSlugs.swift
import CumulusCore
import CumulusData
import Vapor

struct AddSlugs: AsyncCommand {
    struct Signature: CommandSignature {}

    let help = "Give a slug to each post that has none."

    func run(using context: CommandContext, signature: Signature) async throws {
        guard let db = context.application.cumulus.database.current else { return }
        var changed = 0
        for try await post in Post.where(\.slug == nil).each(on: db) {
            let slug = Post.slug(for: post.title, id: post.id)
            changed += try await Post.where(\.id == post.id, \.slug == nil)
                .updateAll(.set(\.slug, to: slug), on: db)
        }
        context.console.print("Added \(changed) slugs.")
    }
}
```

- **It can run twice.** It looks only for posts without a slug, so if it stops
  halfway, you run it again and it continues.
- **It changes one field.** `updateAll` writes the slug and leaves the rest of
  the document alone. `save` would write the whole post, and could undo what
  someone else changed in the meantime.
- **It runs no validations or callbacks,** and `updatedAt` stays as it was. For
  a change like this, that is what you want.
- **It does not load all posts at once.** `each` reads 1,000 at a time.

When every document gets the same value, you do not need the loop. One
`updateAll` does it, as in [Models basics](models-basics.md#add-a-field).

Give the command a name in `app/config/configure.swift`:

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
#     app.cumulus.models = [Post.self, Tag.self]
    app.asyncCommands.use(AddSlugs(), as: "add-slugs")
# }
```

Now run it on your machine:

```bash
swift run App add-slugs
```

```text
Added 12 slugs.
```

> **Coming from Rails:** this takes the place of a data migration, or of a Rake
> task that fills in a new column. There is no `schema_migrations` table, so
> nothing stops you from running it twice. Write it so that this does no harm.

### Run it in production

Back up the database, and try the command on a copy of it first. Then:

1. Deploy this version of the app. New posts get a slug from now on.
2. Wait until the old version has stopped. It does not know the field, so it
   creates posts without a slug, and removes the slug of a post that it saves.
3. Run the command. In the containers from Getting Started, that is:

```bash
docker compose run --rm app ./App add-slugs
```

Run it a second time. When it says `Added 0 slugs.`, every post has one.

## Make the new field required

Now that every post has a slug, a second deploy can rely on it. Remove the `?`
and add the unique index:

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
#     var id: ObjectID
#     var title: String
    // …
    var slug: String
#     var body: String
#     var status: Status = .draft
#     var publishedAt: Date?
#     var createdAt: Date
#     var updatedAt: Date

    static var indexes: [Index<Post>] {
        [
            Index(\.status, \.publishedAt),
            Index(\.slug, unique: true),
        ]
    }

    mutating func beforeCreate(_ write: WriteContext) async throws {
        if slug.isEmpty { slug = Post.slug(for: title, id: id) }
    }
}
```

`Post.where(\.slug == nil)` no longer compiles, because a slug is never `nil`
now. Delete the command and its line in `configure.swift`. It has done its work,
and git remembers it.

```swift app/commands/AddSlugs.swift again
# // Deleted: it has run.
```

```swift app/config/configure.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# func configure(_ app: Application) async throws {
#     try await app.cumulus.database.connect()
#     app.cumulus.models = [Post.self, Tag.self]
#     app.cumulus.seeds = seeds
# }
```

> **Warning:** do not make both changes in one deploy. A post without a slug
> cannot be read by the second version, and every page that lists it fails.

The same two deploys work for other changes: first a version that can read the
old documents and the new ones, then the command, then a version that needs the
new ones.

## Fill the database with example data

A new developer, or you on another machine, needs a few posts to see anything.
Seeds are the function that writes them. It is in `app/config/seeds.swift`, and
starts out empty:

```swift app/config/seeds.swift
import CumulusData
import Foundation
import Vapor

@Sendable func seeds(_ app: Application, _ db: Database) async throws {
    for name in ["Swift", "MongoDB"] {
        _ = try await Tag.where(\.name == name).firstOrInsert(on: db) {
            Tag(id: ObjectID(), name: name, createdAt: .now, updatedAt: .now)
        }
    }

    _ = try await Post.where(\.slug == "hello").firstOrInsert(on: db) {
        Post(
            id: ObjectID(), title: "Hello", slug: "hello", body: "My first post.",
            status: .published, publishedAt: .now, createdAt: .now, updatedAt: .now)
    }
}
```

`cumulus new` has already told the app about this function, with the line
`app.cumulus.seeds = seeds` in `app/config/configure.swift`. Run it with:

```bash
cumulus db seed
```

```text
seeded: posts 1, tags 2
```

The numbers are all the documents in each collection, not only the new ones.

`firstOrInsert` looks for a document first, and inserts the one in the braces
only if there is none. So you can run the seeds again, and the numbers stay the
same. Search by something that does not change, such as a slug or a name.

> **Warning:** the document in the braces must match the query. If you search
> for the slug `hello` and insert `helo`, it is stored, and then the command
> stops with an error. Correct the seed and delete that document before you run
> the seeds again.

`firstOrInsert` stores the document exactly as you write it. It runs no
validations or callbacks and sets no times, which is why the seeds above give
every value.

> **Coming from Rails:** this is `db/seeds.rb`, and `firstOrInsert` is close to
> `find_or_create_by!`, but without its validations and callbacks.

### Change the seeds

`firstOrInsert` never changes a document that is there. After you edit a seed,
start again with an empty database:

```bash
mongosh blog_development --eval 'db.dropDatabase()'
```

```bash
cumulus db prepare
```

```bash
cumulus db seed
```

> **Warning:** the first command deletes everything in the database, including
> the indexes and the users. Check its name before you press Return.

### Keep seeds out of production

Seeds are example data, so `cumulus db seed` refuses to run in production. The
containers never run it. If the real site needs some documents from the start,
such as a fixed list of tags, write a command for them as you did for the slugs.
`firstOrInsert` works there too.

`bin/setup`, which a developer runs once after cloning the app, prepares the
database and then runs the seeds.

## What's next

- [Queries](queries.md) shows the queries that these indexes make fast, and how
  to search text.
- [Models basics](models-basics.md#change-a-model-that-has-data) explains which
  changes to a model are safe for the documents you have.
- MongoDB's own manual says more about
  [choosing indexes](https://www.mongodb.com/docs/manual/applications/indexes/).
