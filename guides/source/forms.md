# Forms

This guide shows how to let visitors send something to your app: how to write a
form, read what they typed, and show the form again when something is wrong.

After reading this guide, you will know:

- how to write a form that your app accepts
- how to choose which fields a visitor may set
- how to show mistakes without losing what was typed
- which HTML to write for text, numbers, dates, choices and lists
- how to test that a form keeps every value

## Before you start

You need a Cumulus app with a page or two. [Getting
Started](getting-started.md) builds one, and its generator, `cumulus g
scaffold`, writes forms like the ones in this guide. [The template
language](the-template-language.md) explains the `@` lines and the braces. The
examples use this `Post`:

```swift app/models/Post.swift
import CumulusData
import Foundation

@Model("posts")
struct Post: Equatable {
    enum Status: String, Codable, Sendable, CaseIterable {
        case draft, published
    }

    var id: ObjectID
    var title: String
    var subtitle: String?
    var body: String
    var status: Status = .draft
    var featured = false
    var readingMinutes = 1
    var publishedAt: Date?
    var categoryID: ObjectID?
    var tagIDs: [ObjectID] = []
    var createdAt: Date
    var updatedAt: Date

    static var validations: [ValidationRule<Post>] { [.presence(\.title), .presence(\.body)] }
}
#
# extension Post {
#     init() {
#         let now = Date()
#         self.init(id: ObjectID(), title: "", body: "", createdAt: now, updatedAt: now)
#     }
# }
```

The last lines are its rules. [Validations and
callbacks](validations-and-callbacks.md) explains them.

```swift app/models/Category.swift
# import CumulusData
#
# @Model("categories")
# struct Category: Equatable {
#     var id: ObjectID
#     var name: String
# }
#
# @Model("tags")
# struct Tag: Equatable {
#     var id: ObjectID
#     var name: String
# }
```

## Write a form

Cumulus has no special tags for forms. You write HTML, and put values in it:

```html app/views/posts/new.html
@template(post: Post, errors: [String])
<h1>New post</h1>
<form id="post_form" action={ Routes.posts.path() } method="post">
  { context.csrfTokenField }
  <FormErrors messages={ errors } />
  <PostFields post={ post } />
  <button>Create post</button>
</form>
```

- `action` is the address that receives the form. `Routes.posts.path()` is
  `/posts`, where `Resources` runs the `create` action.
- `context.csrfTokenField` writes a hidden field with a secret token. Put it in
  every form that has `method="post"`.
- `FormErrors` and `PostFields` are [components](layouts-and-components.md),
  files in `app/views/components`. The page for editing a post uses the same
  two.

The fields are in `app/views/components/post_fields.html`. Start with two:

```html app/views/components/post_fields.html
@template(post: Post)
<label for="title">Title</label>
<input id="title" type="text" name="title" value={ post.title }>
<label for="body">Body</label>
<textarea id="body" name="body">
{ post.body }</textarea>
```

`name` is the field's name when the form is sent. `value` is what the box
contains at first. A `<textarea>` has its value between the tags. Start it on a
new line, as above: a browser drops the first line break, and would otherwise
drop one that belongs to the text.

```html app/views/posts/edit.html
# @template(post: Post, errors: [String])
# <form id="post_form" action={ Routes.posts.path(post.id) } method="post">
#   <FormErrors messages={ errors } />
#   <PostFields post={ post } />
# </form>
```

```html app/views/components/form_errors.html
# @template(messages: [String])
# @for message in messages { <li>{ message }</li> }
```

```swift app/controllers/PostsController.swift
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> String { "" }
#     func new(_ req: Request) async throws -> String { "" }
#     func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.posts.path()) }
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
#     func edit(_ req: Request, id: ObjectID) async throws -> String { "" }
#     func update(_ req: Request, id: ObjectID) async throws -> FormOutcome { .redirect(to: Routes.posts.path()) }
#     func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome { .redirect(to: Routes.posts.path()) }
# }
```

### Protect the form

Another site could contain a form that sends something to yours in the name of a
visitor who is signed in. This is called cross-site request forgery, or CSRF.
The token prevents it, because the other site does not know it. Cumulus refuses
any `POST` without the right token, with status 422 and a page that says the
form has expired.

The token comes from the filter `StartFormToken`. Put every page with a form
inside its group:

```swift app/config/routes.swift
# import CumulusCore
# import Vapor
#
enum Routes: RouteDefinition {
    static var body: some RouteContent {
        Group(before: StartFormToken()) { posts }
    }
}
```

```swift app/config/posts_routes.swift
# import CumulusCore
#
# extension Routes {
#     static let posts = Resources(
#         index: PostsController.index,
#         new: PostsController.new,
#         create: PostsController.create,
#         show: PostsController.show,
#         edit: PostsController.edit,
#         update: PostsController.update,
#         destroy: PostsController.destroy)
# }
```

It needs `try app.cumulus.secrets.configure()` in `app/config/configure.swift`,
because the token is kept in a signed cookie.

> **Coming from Rails:** there is no `form_with` and no form builder. Outside
> the group, `csrfTokenField` writes nothing, and the form is then refused.

## Read the form

Say which fields a visitor may set, in a struct called `Draft`. Give it a method
that copies them to the post. Both go in `app/models/Post+Draft.swift`:

```swift app/models/Post+Draft.swift
extension Post {
    struct Draft: Decodable, Sendable {
        var title: String
        var body: String
    }

    mutating func apply(_ draft: Draft) {
        title = draft.title
        body = draft.body
    }
}
```

The action reads the form with `req.form`:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> String { "" }
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
#
#     func new(_ req: Request) async throws -> some AsyncResponseEncodable {
#         render(PostsNew(post: Post(), errors: []))
#     }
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
#
#     func edit(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
#         render(PostsEdit(post: try await Post.find(\.id, id, on: req.db), errors: []))
#     }
#
#     func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         var post = try await Post.find(\.id, id, on: req.db)
#         post.apply(try req.form(Post.Draft.self))
#         do {
#             try await post.save(on: req.db)
#         } catch let failed as ValidationFailed<Post> {
#             return .invalid(render(PostsEdit(post: post, errors: failed.errors.fullMessages)))
#         }
#         return .redirect(to: Routes.posts.path(post.id), notice: "Post was successfully updated.")
#     }
#
#     func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         try await Post.find(\.id, id, on: req.db).delete(on: req.db)
#         return .redirect(to: Routes.posts.path(), notice: "Post was successfully destroyed.")
#     }
# }
```

A visitor can send any field, not only the ones in your form. Those that are not
in the `Draft` are ignored. So nobody can set a post's `authorID` or a user's
role by adding it to the form.

> **Warning:** do not read a form into the model itself, with
> `req.form(Post.self)`. That lets a visitor set every field.

> **Coming from Rails:** `Draft` takes the place of
> `params.require(:post).permit(:title, :body)`. Names are flat: the field is
> `title`, not `post[title]`.

### Answer the form

An action that receives a form returns a `FormOutcome`, one of two answers:

- `.redirect` sends the visitor to another page when it worked. Reloading that
  page does not send the form again. The next page can show the `notice`.
- `.invalid` shows the form again with status 422, which says that something in
  it was wrong.

A page by itself does not compile here, because the scripts that Cumulus
includes expect one of these answers to a form.

Show the notice where the visitor arrives, in the page or in a layout:

```html app/views/components/flash.html
@if let notice = context.flash.notice { <p>{ notice }</p> }
@if let alert = context.flash.alert { <p>{ alert }</p> }
```

## Show what is wrong

In the action above, `post` keeps what the visitor typed, even when it was not
saved. The form shows those values again, with the messages above them.
`FormErrors` is a component in `app/views/components/form_errors.html`:

```html app/views/components/form_errors.html again
@template(messages: [String])
@if !messages.isEmpty {
  <ul>
    @for message in messages { <li>{ message }</li> }
  </ul>
}
```

The scaffold writes this file, so your app may have it already. [Validations and
callbacks](validations-and-callbacks.md#show-what-is-wrong) shows how to put a
message beside its own field.

## Edit and delete

The page for editing sends the form to the address of one post:

```html app/views/posts/edit.html again
@template(post: Post, errors: [String])
<h1>Edit post</h1>
<form id="post_form" action={ Routes.posts.path(post.id) } method="post">
  { context.csrfTokenField }
  <input type="hidden" name="_method" value="patch">
  <FormErrors messages={ errors } />
  <PostFields post={ post } />
  <button>Save post</button>
</form>
```

An HTML form can only send `GET` and `POST`. The hidden `_method` field tells
Cumulus which action you mean: `patch` runs `update`, and `delete` runs
`destroy`.

Deleting changes something, so it is a form too, and not a link:

```html app/views/components/delete_post.html
@template(post: Post)
<form id="delete_post_form" action={ Routes.posts.path(post.id) } method="post">
  { context.csrfTokenField }
  <input type="hidden" name="_method" value="delete">
  <button>Delete post</button>
</form>
```

`update` starts with the stored post, applies the `Draft` and saves it:

```swift app/controllers/PostsController.swift again
# import CumulusCore
# import CumulusData
# import Vapor
#
# struct PostsController: Controller {
#     func index(_ req: Request) async throws -> String { "" }
#     func show(_ req: Request, id: ObjectID) async throws -> String { "" }
#
#     func new(_ req: Request) async throws -> some AsyncResponseEncodable {
#         render(PostsNew(post: Post(), errors: []))
#     }
#
#     func create(_ req: Request) async throws -> FormOutcome {
#         var post = Post()
#         post.apply(try req.form(Post.Draft.self))
#         do {
#             try await post.create(on: req.db)
#         } catch let failed as ValidationFailed<Post> {
#             return .invalid(render(PostsNew(post: post, errors: failed.errors.fullMessages)))
#         }
#         return .redirect(to: Routes.posts.path(post.id), notice: "Post was successfully created.")
#     }
#
    func edit(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
        let post = try await Post.find(\.id, id, on: req.db)
        return render(PostsEdit(post: post, errors: []))
    }

    func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
        var post = try await Post.find(\.id, id, on: req.db)
        post.apply(try req.form(Post.Draft.self))
        do {
            try await post.save(on: req.db)
        } catch let failed as ValidationFailed<Post> {
            return .invalid(render(PostsEdit(post: post, errors: failed.errors.fullMessages)))
        }
        return .redirect(to: Routes.posts.path(post.id), notice: "Post was successfully updated.")
    }
#
#     func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
#         try await Post.find(\.id, id, on: req.db).delete(on: req.db)
#         return .redirect(to: Routes.posts.path(), notice: "Post was successfully destroyed.")
#     }
# }
```

## Choose a field for each type

Each field has two sides: the HTML and the type in the `Draft`. As an example,
this struct has one of each kind:

```swift app/models/Post+EveryKindDraft.swift
import CumulusData
import Foundation

extension Post {
    struct EveryKindDraft: Decodable, Sendable {
        var title: String
        var subtitle: String?
        var body: String
        var status: Status
        var featured: Bool
        var readingMinutes: Int
        var publishedAt: Date?
        var categoryID: ObjectID?
        var tagIDs: [ObjectID]
    }
}
```

The HTML for each kind is a component below. To use one, add its tag to
`post_fields.html`, such as `<NumberField post={ post } />`. Then add the
property to `Draft`, and a line to `apply` that copies it.

An empty box gives `nil` for an optional field, and an empty text for a
`String`. Use `subtitle: String?` if you want "no subtitle" and "an empty
subtitle" to be the same.

### A number

```html app/views/components/number_field.html
@template(post: Post)
<label for="readingMinutes">Minutes to read</label>
<input id="readingMinutes" type="number" step="1" name="readingMinutes"
       value={ post.readingMinutes } required>
```

`required` stops the browser from sending the form while the box is empty. An
`Int` cannot be empty, so Cumulus answers a form without a number with an error,
status 400, and what the visitor typed is lost. The same goes for a `Double` and
a `Date` that are not optional.

### A date

A `datetime-local` box has a date and a time, and a `date` box has only a day:

```html app/views/components/date_field.html
@template(post: Post)
<label for="publishedAt">Publish at (UTC)</label>
<input id="publishedAt" type="datetime-local" step="1" name="publishedAt"
       value={ post.publishedAt?.datetimeLocal }>
```

`datetimeLocal` writes a `Date` the way the box needs it. `step="1"` keeps the
seconds, which the browser otherwise leaves out. For a `date` box, write
`value={ post.publishedAt?.dateValue }`.

> **Note:** the browser sends no time zone, and Cumulus reads the time as UTC.
> Say so in the label, or visitors will type their own time.

### Yes or no

```html app/views/components/checkbox_field.html
@template(post: Post)
<label>
  <input type="checkbox" name="featured" value="1" @if post.featured { checked }>
  Show on the front page
</label>
```

A browser sends nothing for a box that is not checked, and Cumulus reads that as
`false`.

### One of a list

For an enum, make an option of each case. The enum needs `CaseIterable`, which
gives it `allCases`:

```html app/views/components/status_field.html
@template(post: Post)
<label for="status">Status</label>
<select id="status" name="status">
  @for status in Post.Status.allCases {
    <option value={ status.rawValue } @if status == post.status { selected }>{ status.rawValue }</option>
  }
</select>
```

A value that is not a case of the enum gets an error with status 400. No visitor
can send one by using the form.

For another document, load the choices in the action and pass them to the page.
An option with an empty value stands for `nil`:

```html app/views/components/category_field.html
@template(post: Post, categories: [Category])
<label for="categoryID">Category</label>
<select id="categoryID" name="categoryID">
  <option value="">No category</option>
  @for category in categories {
    <option value={ category.id.hexString } @if category.id == post.categoryID { selected }>
      { category.name }
    </option>
  }
</select>
```

`hexString` is an id written as text.

> **Warning:** a list must contain the value that is stored now. If it does not,
> the browser selects the first option, and saving the form changes the post
> without anyone noticing.

Cumulus does not check that an id leads to a document. If that matters, look it
up in the action before you save.

### Several of a list

Give each box the same name, with `[]` at the end:

```html app/views/components/tags_field.html
@template(post: Post, tags: [Tag])
@for tag in tags {
  <label>
    <input type="checkbox" name="tagIDs[]" value={ tag.id.hexString }
           @if post.tagIDs.contains(tag.id) { checked }>
    { tag.name }
  </label>
}
```

The `Draft` reads them into the array `tagIDs`. It is empty when no box is
checked.

### A file

A form with `<input type="file">` needs `enctype="multipart/form-data"`, a route
that accepts uploads, and a field of the type `UploadedFile` in the `Draft`.
[Attachments](attachments.md) shows all three, and how to store the file.

## Send every field

A `Draft` is applied as a whole. If a field is in the `Draft` but not in the
form, Cumulus cannot tell that from a box the visitor left empty:

- An optional field becomes `nil`.
- A `Bool` becomes `false`.
- An array becomes empty.
- Any other field gives an error with status 400.

> **Warning:** a misspelled `name` has the same effect as a missing field. If
> the form says `subtitel`, every save deletes the subtitle. The compiler cannot
> see this, so [test every form](#test-a-form).

A small form that changes one thing gets a small `Draft` of its own:

```swift app/models/Post+StatusDraft.swift
extension Post {
    struct StatusDraft: Decodable, Sendable {
        var status: Status
    }
}
```

Read it with `req.form(Post.StatusDraft.self)` in an action of its own, and set
only `post.status` there.

## Search with a form

A search changes nothing, so its form uses `get`. It needs no token, and what
was typed becomes part of the address, which a visitor can bookmark:

```html app/views/posts/search.html
@template(query: String, posts: [Post])
<form action={ Routes.search.path() } method="get">
  <label for="q">Search</label>
  <input id="q" type="search" name="q" value={ query }>
  <button>Search</button>
</form>
@for post in posts {
  <p><a href={ Routes.posts.path(post.id) }>{ post.title }</a></p>
}
```

`req.form` reads only a form that was sent with `post`. For this one, use
`req.query`, which comes from Vapor, the web server that Cumulus is built on:

```swift app/controllers/SearchController.swift
import CumulusCore
import CumulusData
import Vapor

struct SearchController: Controller {
    func show(_ req: Request) async throws -> some AsyncResponseEncodable {
        let query = req.query[String.self, at: "q"] ?? ""
        let matches = Post.where(.contains(\.title, query, caseSensitive: false)).limit(20)
        let posts = query.isEmpty ? [] : try await matches.all(on: req.db)
        return render(PostsSearch(query: query, posts: posts))
    }
}
```

```swift app/config/search_routes.swift
import CumulusCore

extension Routes {
    static let search = Get("search", SearchController.show)
}
```

Add `search` to the `body` in `app/config/routes.swift`. [Queries](queries.md)
shows better ways to search a large number of posts.

## Test a form

`RenderedForm`, from the module `CumulusTesting`, reads a page the way a browser
does. Fill in a post, make the page, and read the form back. If nothing is lost,
the names are right:

```swift Tests/AppTests/PostFormTests.swift
# import CumulusData
# import CumulusTesting
# import CumulusView
# import Foundation
# import Testing
#
# struct PostFormTests {
    @Test("the edit form keeps every field")
    func editFormKeepsEveryField() throws {
        var post = Post()
        post.title = "Hello"
        post.body = "First line\nSecond line"

        let html = PostsEdit(post: post, errors: [])
            .renderedHTML(context: RenderContext(csrfToken: "test"))
        let form = try RenderedForm(html, id: "post_form")
        let draft = try form.decode(Post.Draft.self)

        #expect(form.unsetFields(of: draft).isEmpty)
        #expect(form["authenticity_token"] == "test")
        #expect(form["_method"] == "patch")

        var saved = post
        saved.apply(draft)
        #expect(saved == post)
    }
# }
```

- `RenderedForm` finds the form by its `id`, so give every form one.
- `decode` reads it with the same rules as `req.form`.
- `unsetFields` names the fields that came back as `nil` or `false`, which is
  how a misspelled name shows up. For this to work, the post needs a value in
  every field and a check in every box. When you add a field to the form, give
  it a value here too.
- The last lines check that saving an unchanged form changes nothing.

In a list, choose a value that is not the first option. The browser sends the
first one when none is selected, so the test would not notice a missing
`selected`.

`cumulus g scaffold` writes this test for each form it makes. Put your own in
`Tests/AppTests`, with the same `import` lines at the top.

## What's next

- [Validations and callbacks](validations-and-callbacks.md) has the rules that
  decide whether a form is accepted.
- [Writes](writes.md) explains what `create` and `save` do, and how two people
  can edit the same post.
- [Rich text](rich-text.md) shows how to accept text with formatting, such as
  headings and links.
