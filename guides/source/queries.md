# Queries

This guide shows how to read documents from MongoDB: one at a time, as a
filtered and sorted list, or as a count.

After reading this guide, you will know:

- how to find one document, and what happens when there is none
- how to filter, sort and page through a list
- how to give a query a name and build on it
- how to count and group documents without loading them
- how to search the text of your documents

## Before you start

Read [Models basics](models-basics.md) first, or know how to declare a model.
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
    var publishedAt: Date?
    var authorID: ObjectID?
    var tagIDs: [ObjectID] = []
    var createdAt: Date
    var updatedAt: Date
}
```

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
#
#     static var indexes: [Index<Comment>] { [Index(\.postID)] }
# }
```

## Find one post

Use `find` when exactly one post should match. Give it a field and a value:

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# struct PostsController: Controller {
#     func show(_ req: Request, id: ObjectID) async throws -> String {
        let post = try await Post.find(\.id, id, on: req.db)
#         return post.title
#     }
# }
```

`\.id` is a key path, Swift's way to name a property without reading it.
`req.db` is the database, which every action can reach. When no post matches,
`find` throws an error that becomes a 404 page, so the action needs no code for
that.

The compiler checks the field's name. A misspelled one does not compile:

```swift app/controllers/PostsController.swift fails: value of type 'Post' has no member 'titel'
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func show(_ req: Request) async throws -> String {
        let post = try await Post.find(\.titel, "Hello", on: req.db)
#         return post.body
#     }
# }
```

When it is normal that there is no post, ask for the `first` one that matches.
The answer is an optional, and `nil` means there is none:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func featured(_ req: Request) async throws -> String {
        let featured = try await Post.where(\.featured == true).first(on: req.db)
#         return featured?.title ?? ""
#     }
# }
```

If several posts match, `find` and `first` both give you one of them and do not
tell you that there are more. [Sort](#sort-a-list) the query to decide which.

> **Coming from Rails:** `Post.find(\.id, id, on: db)` is `Post.find(id)`, and
> `find` with another field is `find_by!`. A `find_by` without the `!` is
> `where` and `first`.

## Get a list

`all` loads every post in the collection, which is fine while there are few:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# struct PostsController: Controller {
#     func everything(_ req: Request) async throws -> [Post] {
        let posts = try await Post.all(on: req.db)
#         return posts
#     }
# }
```

Most lists need only some of the documents. `where` describes which, and `all`
loads them:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func published(_ req: Request) async throws -> [Post] {
        let posts = try await Post.where(\.status == .published).all(on: req.db)
#         return posts
#     }
# }
```

`Post.where(…)` is a `Query<Post>`, a value that describes what to read. Making
one does not contact the database. A query runs when you call a method that takes
the database, such as `all`, `first`, `count` or `exists`.

## Choose which documents match

A condition compares a field with a value. Compare with `==`, `!=`, `<`, `<=`,
`>` and `>=`:

```swift app/models/Post+Queries.swift
# import CumulusData
# import Foundation
#
# extension Post {
#     static func recent(since lastWeek: Date) -> [Query<Post>] {
        let hello = Post.where(\.title == "Hello")
        let featured = Post.where(\.featured == true)
        let recent = Post.where(\.createdAt >= lastWeek)
#         return [hello, featured, recent]
#     }
# }
```

The value must have the field's type. A date cannot be compared with a text:

```swift app/models/Post+Queries.swift fails: cannot convert value of type 'String' to expected argument type 'Date'
# import CumulusData
#
# extension Post {
#     static var recent: Query<Post> {
        Post.where(\.createdAt >= "Monday")
#     }
# }
```

### Ask for several things at once

Give `where` more than one condition, and all of them must hold:

```swift app/models/Post+Queries.swift
#
# extension Post {
#     static var several: Query<Post> {
        Post.where(\.status == .published, \.featured == true)
#     }
# }
```

You can also call `where` again on a query, which narrows it further. When one
of several conditions is enough, use `.or`:

```swift app/models/Post+Queries.swift
#
# extension Post {
#     static func either(_ userID: ObjectID) -> Query<Post> {
        Post.where(.or(\.status == .published, \.authorID == userID))
#     }
# }
```

This finds every published post, and also the drafts of one writer.

> **Note:** conditions are not joined with `&&` and `||`. Each part of an `.or`
> is a single condition, so it cannot hold "both of these". To ask for "A and B,
> or C", give `where` two of them: "A or C" and "B or C".

### Look for one of several values

`.in` matches a field that has any of the values in a list, and `.notIn` matches
one that has none of them:

```swift app/models/Post+Queries.swift
#
# extension Post {
#     static func byWriters(_ authorIDs: [ObjectID]) -> Query<Post> {
        Post.where(.in(\.authorID, authorIDs))
#     }
# }
```

### Look inside an array

`tagIDs` is an array. Ask whether it contains one tag, at least one tag of a
list, or none of them:

```swift app/models/Post+Queries.swift
#
# extension Post {
#     static func tagged(_ tag: ObjectID, _ tags: [ObjectID]) -> [Query<Post>] {
        let withTag = Post.where(.contains(\.tagIDs, tag))
        let withAny = Post.where(.containsAny(\.tagIDs, tags))
        let withNone = Post.where(.containsNone(\.tagIDs, tags))
#         return [withTag, withAny, withNone]
#     }
# }
```

### Look for part of a text

`==` compares the whole text, and upper and lower case count as different.
`.contains` looks for a part, and can ignore case:

```swift app/models/Post+Queries.swift
#
# extension Post {
#     static var aboutSwift: Query<Post> {
        Post.where(.contains(\.title, "swift", caseSensitive: false))
#     }
# }
```

The text is matched as it is written, so a `.` or a `%` that someone types has
no special meaning. MongoDB reads every title to answer this, which is fine for
a list of posts that only you see. For a public search box, see [Search the
text](#search-the-text).

### Expect fields with no value

An optional field can be `nil`, and then the document does not have the field at
all. Compare with `nil` to find those posts, or the others:

```swift app/models/Post+Queries.swift
#
# extension Post {
#     static var dated: [Query<Post>] {
        let undated = Post.where(\.publishedAt == nil)
        let dated = Post.where(\.publishedAt != nil)
#         return [undated, dated]
#     }
# }
```

The other comparisons treat a missing value like this:

- `<`, `<=`, `>` and `>=` never match it. `\.publishedAt <= .now` leaves out
  every post without a date.
- `!=`, `.notIn` and `.containsNone` do match it. `\.subtitle != "Draft"` also
  finds every post with no subtitle.

> **Warning:** a default in the struct is not in the database. If you add
> `featured = false` to a model that has data, `\.featured == false` misses the
> posts that were saved before, and `\.featured != true` finds them. [Models
> basics](models-basics.md#add-a-field) shows how to fill in the older posts.

## Sort a list

Without a sort, MongoDB promises no order. Sort by a field, smallest first or
with `.descending` for largest first:

```swift app/models/Post+Queries.swift
#
# extension Post {
#     static var newest: Query<Post> {
        Post.sort(\.createdAt, .descending)
#     }
# }
```

Call `sort` again for a second field, which decides between documents that are
equal in the first. This puts featured posts at the top and orders the rest by
date:

```swift app/models/Post+Queries.swift
#
# extension Post {
#     static var featuredFirst: Query<Post> {
        Post.sort(\.featured, .descending).sort(\.createdAt, .descending)
#     }
# }
```

> **Note:** text is sorted with every capital letter before every small one, so
> "Zebra" comes before "apple". A field with no value counts as the smallest.

## Show a list in pages

`limit` sets how many documents you get at most, and `skip` leaves out the first
ones. Together they make pages of ten posts:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# struct PostsController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        let page = min(max(req.query[Int.self, at: "page"] ?? 1, 1), 1000)
        let newest = Post.sort(\.createdAt, .descending).sort(\.id)
        let posts = try await newest.skip((page - 1) * 10).limit(10).all(on: req.db)
        let hasMore = try await newest.skip(page * 10).exists(on: req.db)
        return render(PostsIndex(posts: posts, page: page, hasMore: hasMore))
    }
# }
```

```html app/views/posts/index.html
@template(posts: [Post], page: Int, hasMore: Bool)
@for post in posts {
  <h2>{ post.title }</h2>
}
@if hasMore {
  <a href="/posts?page={ page + 1 }">Older posts</a>
}
```

- **The page number comes from the visitor,** so keep it between two limits.
  MongoDB refuses to skip a negative number of documents, and a huge number is
  too large to multiply, which stops the server.
- **The second sort is by `id`,** which is different for every post. Without it,
  two posts with the same date can change places between two pages, and a reader
  sees one twice and misses the other.
- **`exists` asks if at least one document is left.** It loads none of them.

MongoDB still walks past the documents it skips, so a page far down a long list
is slower than the first.

## Name a query you use often

A blog shows only the posts that are published and whose date has come. Write
that rule once, as a computed property in `app/models/Post+Scopes.swift`:

```swift app/models/Post+Scopes.swift
import CumulusData
import Foundation

extension Post {
    static var live: Query<Post> {
        Post.where(\.status == .published, \.publishedAt <= .now)
    }

    static func written(by authorID: ObjectID) -> Query<Post> {
        Post.where(\.authorID == authorID)
    }
}
```

`live` is a query like any other, so you can continue from it. Each call returns
a new query and leaves `live` as it was:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# struct PostsController: Controller {
#     func home(_ req: Request) async throws -> [Post] {
        let newest = try await Post.live.sort(\.publishedAt, .descending).limit(5).all(on: req.db)
#         return newest
#     }
# }
```

`find` works on it too. On a public page this matters, because a visitor who
guesses the address of a draft gets a 404 page:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func publicShow(_ req: Request, id: ObjectID) async throws -> String {
        let post = try await Post.live.find(\.id, id, on: req.db)
#         return post.title
#     }
# }
```

> **Warning:** write `static var` with braces, never `static let`. A `static
> let` is worked out once, so `.now` would stay at the moment of the first
> visit, and posts scheduled for later would never appear until you restart the
> app.

> **Coming from Rails:** this is a `scope`. There is no `default_scope`: a query
> has only the conditions you can see.

### Build a query in steps

A page with filters adds a condition only when the visitor chose one. Start with
a `var` and replace it as you go:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func filtered(_ req: Request) async throws -> [Post] {
        var query = Post.sort(\.updatedAt, .descending)
        if let status = req.query[String.self, at: "status"].flatMap(Post.Status.init) {
            query = query.where(\.status == status)
        }
        if let title = req.query[String.self, at: "title"], !title.isEmpty {
            query = query.where(.contains(\.title, title, caseSensitive: false))
        }
        let posts = try await query.limit(50).all(on: req.db)
#         return posts
#     }
# }
```

`Post.Status.init` gives `nil` for a word that is not a status, so a made-up one
in the address is ignored.

## Use one collection to search another

A query reads one collection, and Cumulus has no joins. To find the comments on
one writer's posts, ask for the posts' ids first and use them in a second query:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# struct PostsController: Controller {
#     func comments(_ req: Request, authorID: ObjectID) async throws -> [Comment] {
        let postIDs = try await Post.written(by: authorID).pluck(\.id, on: req.db)
        let comments = try await Comment.where(.in(\.postID, postIDs)).all(on: req.db)
#         return comments
#     }
# }
```

`pluck` reads one field of each document that matches and leaves the rest in the
database. Here it gives an array of ids. Ask for two or more fields, and you get
an array of tuples:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func titles(_ req: Request) async throws -> [String] {
        let rows = try await Post.live.pluck(\.id, \.title, on: req.db)
        for (id, title) in rows {
            req.logger.info("\(id): \(title)")
        }
#         return rows.map(\.1)
#     }
# }
```

To show a list with its writers, see [Models
basics](models-basics.md#load-the-writers-of-a-list).

> **Coming from Rails:** the two queries take the place of `joins`, and `pluck`
> is the one you know.

## Count documents

`count` tells you how many documents match, and `exists` whether there are any.
Use `exists` when you do not need the number, because it stops at the first
match:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# struct PostsController: Controller {
#     func numbers(_ req: Request, post: Post) async throws -> (Int, Bool) {
        let total = try await Post.live.count(on: req.db)
        let hasComments = try await Comment.where(\.postID == post.id).exists(on: req.db)
#         return (total, hasComments)
#     }
# }
```

`count` looks only at the conditions. It ignores `skip` and `limit`, so the query
for one page also gives you the total.

### Count for each value

A list of posts often shows how many comments each one has. Do not run one query
for each post. Count them all at once, grouped by post:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func commentCounts(_ req: Request, posts: [Post], post: Post) async throws -> Int {
        let counts = try await Comment.where(.in(\.postID, posts.map(\.id)))
            .count(groupedBy: \.postID, on: req.db)
        let comments = counts[post.id, default: 0]
#         return comments
#     }
# }
```

The answer is a dictionary, here from a post's id to its number of comments. A
post without comments is not in it, so read it with `default: 0`.

A post can have several tags. To count the posts of each tag, group by the
elements of the array:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func tagCounts(_ req: Request) async throws -> [ObjectID: Int] {
        let counts = try await Post.live.count(groupedByElementOf: \.tagIDs, on: req.db)
#         return counts
#     }
# }
```

### Count for each day or month

Group by a date with `per: .day` or `per: .month`, for example to draw a chart:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func months(_ req: Request, yearAgo: Date) async throws {
        let months = try await Post.live.where(\.publishedAt >= yearAgo)
            .count(groupedBy: \.publishedAt, per: .month, on: req.db)
            .filled(from: yearAgo, through: .now)
        for month in months {
            req.logger.info("\(month.key): \(month.count)")
        }
#     }
# }
```

```text
2026-10: 4
2026-11: 0
2026-12: 7
```

The oldest month comes first. MongoDB returns only months that have a post, and
`filled` adds the others with a count of 0.

> **Note:** days and months begin at midnight UTC, not in your or the visitor's
> time zone. A post published late in the evening in New York counts for the
> next day.

### Count different values

`countDistinct` counts each value once. This is the number of people who have
published something:

```swift app/controllers/PostsController.swift
#
# extension PostsController {
#     func writers(_ req: Request) async throws -> Int {
        let writers = try await Post.live.countDistinct(\.authorID, on: req.db)
#         return writers
#     }
# }
```

Posts without a writer do not count. There is no query for a sum or an average.
Read the numbers with `pluck` and add them up in Swift.

## Search the text

A search box needs more than `.contains`: visitors type several words, and the
words can be in the title or in the body. MongoDB does this with a text index,
a list of the words in each document. Declare which fields it covers:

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
    static var indexes: [Index<Post>] {
        [.text(\.title, \.subtitle, \.body)]
    }
#
#     var id: ObjectID
#     var title: String
#     var subtitle: String?
#     var body: String
#     var status: Status = .draft
#     var featured = false
#     var publishedAt: Date?
#     var authorID: ObjectID?
#     var tagIDs: [ObjectID] = []
#     var createdAt: Date
#     var updatedAt: Date
}
```

A collection can have one text index, so list every field you want to search.
Check that `Post.self` is in `app.cumulus.models` in `app/config/configure.swift`,
then create the index:

```bash
cumulus db prepare
```

Now `text` narrows any query to the posts that match:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# struct PostsController: Controller {
#     func search(_ req: Request) async throws -> [Post] {
        var query = Post.live.sort(\.publishedAt, .descending)
        if let words = req.query[String.self, at: "q"] {
            query = query.text(words)
        }
        let posts = try await query.limit(20).all(on: req.db)
#         return posts
#     }
# }
```

- **Every word must be in the post,** in any of the fields and in any order.
  Upper and lower case do not matter.
- **Your sort still applies.** These results are newest first. Cumulus cannot
  sort them by how well they match.
- **It finds words, not parts of words.** "swift" finds "Swift" and "swifts",
  but not "SwiftUI". The index expects English, and a very common word such as
  "the" finds nothing on its own.
- **An empty search finds nothing.** Leave `text` out to show every post, as the
  `if` above does when there is no `q`.

> **Warning:** the search throws an error if the model declares no text index, or
> if the index is declared but you have not run `cumulus db prepare`. The visitor
> gets an error page.

## Go through many documents

`all` holds every document in memory. For a task that visits a whole collection,
such as an export, use `each`. It loads 1,000 at a time and gives you one after
the other:

```swift app/models/Post+Export.swift
import CumulusData

extension Post {
    static func wordCount(on db: Database) async throws -> Int {
        var words = 0
        for try await post in Post.live.each(on: db) {
            words += post.body.split(whereSeparator: \.isWhitespace).count
        }
        return words
    }
}
```

`batches(of: 500, on: db)` gives you arrays of 500 instead, for work that you do
in groups. Both go in the order of the ids and ignore the query's sort. A post
that is added or changed during the loop may or may not be included, but none
comes twice.

> **Warning:** do not use `each` or `batches` on a query with `skip` or `limit`.
> It compiles, but the loop throws an error before it reads anything.

> **Coming from Rails:** these are `find_each` and `in_batches`.

## See what a query asks

When a query finds something you did not expect, print it. You see what MongoDB
is asked, and the query does not run:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Foundation
# import Vapor
#
# struct PostsController: Controller {
#     func explain() {
        print(Post.where(\.featured == true).sort(\.createdAt, .descending).limit(5))
#     }
# }
```

```text
Query<Post>(filter: ["featured": true], sort: ["createdAt": -1], skip: none, limit: 5)
```

In `sort`, `-1` means largest first and `1` means smallest first.

> **Warning:** a query can only use stored fields. A computed property, or a
> field inside an optional embedded value, compiles, but the query throws an
> error when it runs, and the visitor gets a 500. [Models
> basics](models-basics.md#work-out-a-value) has an example.

## What's next

- [Writes](writes.md) changes or deletes the documents that a query matches.
- [Models basics](models-basics.md) explains how to choose the fields that your
  queries use, and when to keep data in one document.
- [Getting Started](getting-started.md) uses queries in a whole app, with pages,
  forms and tests.
- MongoDB's own manual explains
  [query performance](https://www.mongodb.com/docs/manual/tutorial/optimize-query-performance-with-indexes-and-projections/)
  and how an index makes a query on a large collection fast.
