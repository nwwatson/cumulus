# Trial page

This page exists to prove the toolchain. It is not a guide, and it goes away
when the first real one lands.

## A model

The gate compiles this block as `Post.swift`:

```swift Post.swift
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

```swift PostsController.swift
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

## A template

A template goes through the same build plugin an app uses:

```html views/posts/show.html
@template(post: Post)
<article>
  <h1>{ post.title }</h1>
  @if post.featured {
    <p class="badge">Featured</p>
  }
</article>
```

A block with no Swift or template code names no file, and nothing compiles it:

```bash
cumulus new blog
```
