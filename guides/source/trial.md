# Trial page

This page proves the guides toolchain. It is not a guide, and it goes away
when the first real one lands.

After reading this guide, you will know:

- how a model, an action and a template look on the page
- how a box looks
- how code that is meant to fail looks

## Before you start

There is nothing to read first.

## A model

The gate compiles this block as `app/models/Post.swift`:

```swift app/models/Post.swift
# import CumulusData
#
@Model("posts")
struct Post {
    var id: ObjectID
    var title: String
    var slug: String
    var featured: Bool = false

    static var indexes: [Index<Post>] { [Index(\.slug, unique: true)] }
    static var validations: [ValidationRule<Post>] { [.presence(\.title)] }
}
```

## An action

`find` throws when nothing matches, and the reader gets a 404:

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
    func show(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable {
        let post = try await Post.find(\.slug, slug, on: req.db)
        return render(PostsShow(post: post))
    }
# }
```

> **Coming from Rails:** this is `Post.find_by!(slug: slug)`. The field is a
> key path, not a symbol, so the compiler checks its name.

A misspelled field does not compile:

```swift app/controllers/PostsController.swift fails: value of type 'Post' has no member 'slugg'
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func show(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable {
        let post = try await Post.find(\.slugg, slug, on: req.db)
#         return render(PostsShow(post: post))
#     }
# }
```

## A template

A template goes through the same build plugin an app uses:

```html app/views/posts/show.html
@template(post: Post)
<article>
  <h1>{ post.title }</h1>
  @if post.featured {
    <p class="badge">Featured</p>
  }
</article>
```

A template's mistakes are found in the same way:

```html app/views/posts/show.html fails: value of type 'Post' has no member 'titel'
# @template(post: Post)
<h1>{ post.titel }</h1>
```

## What's next

A block with no Swift or template code names no file, and nothing compiles it:

```bash
cumulus new blog
```
